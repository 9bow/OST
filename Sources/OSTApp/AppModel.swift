import AppKit
import Combine
import Foundation
import OSTCore
import OSTMLX
import OSTPlatform

@MainActor
final class AppModel: ObservableObject {
    let preferences: PreferencesStore
    let overlayState: OverlayState
    let modelDownloader: ModelDownloaderClient
    let translationPackCoordinator: TranslationPackCoordinator
    let modelCatalog: ModelCatalog

    @Published private(set) var captureState: CaptureState = .idle
    @Published private(set) var overlayVisible = true
    @Published private(set) var subtitleAvailability = SubtitleAvailability([])
    @Published private(set) var isSavingSubtitles = false
    @Published private(set) var appleSpeechSupportedLanguages: Set<SupportedLanguage> = []
    @Published var selectedSettingsTab: SettingsTab = .general
    @Published private(set) var sessionLoggingError: String?

    private let registry = ProviderRegistry()
    private let stateMachine = CaptureStateMachine()
    private let recovery = CaptureRecoveryCoordinator()
    private let segmentStore = SegmentStore()
    private var translationScheduler: TranslationScheduler
    private let audioCapture = CoreAudioTapCapture()
    private let microphoneCapture = MicrophoneCapture()
    private let appleSpeech = AppleSpeechProvider()
    private let appleTranslation = AppleTranslationProvider()
    private let qwenASR = Qwen3ASRAdapter()
    private let qwenTranslation = Qwen3TranslationAdapter()
    private let powerMonitor = PowerStateMonitor()
    private let overlayCoordinator: OverlayCoordinator
    private let sessionLogWriter: SessionLogWriter

    private var startup: Task<Void, Error>?
    private var endingSession = false
    private var sessionID = UUID()
    private var diarization: SortformerSession?
    @Published private(set) var speakerNotice: String?
    private var transcriptionTask: Task<Void, Never>?
    private var microphoneTranscriptionTask: Task<Void, Never>?
    private var translationUpdatesTask: Task<Void, Never>?
    private var powerTask: Task<Void, Never>?
    private var captureEventsTask: Task<Void, Never>?
    private var microphoneFailuresTask: Task<Void, Never>?
    private var terminationObserver: NSObjectProtocol?
    private var activeTranscriptionProvider: (any TranscriptionProvider)?
    private var microphoneTranscriptionProvider: (any TranscriptionProvider)?
    private var mlxTranslationReady = false
    private enum TranslationFallback { case unavailable, loadFailed, memoryPressure }
    private var translationFallback: TranslationFallback?
    private var activated = false
    private var cancellables: Set<AnyCancellable> = []
    private var activeSessionLogDirectory: URL?

    init(
        preferences: PreferencesStore = PreferencesStore(),
        translationScheduler: TranslationScheduler = TranslationScheduler(),
        sessionLogWriter: SessionLogWriter = SessionLogWriter()
    ) {
        let overlayState = OverlayState()
        let translationPackCoordinator = TranslationPackCoordinator()
        self.preferences = preferences
        self.translationScheduler = translationScheduler
        self.sessionLogWriter = sessionLogWriter
        self.overlayState = overlayState
        modelDownloader = ModelDownloaderClient()
        self.translationPackCoordinator = translationPackCoordinator
        modelCatalog = try! ModelCatalog.bundled()
        overlayCoordinator = OverlayCoordinator(
            state: overlayState,
            preferences: preferences,
            translationPackCoordinator: translationPackCoordinator
        )
        translationPackCoordinator.onFailure = { [weak overlayState, weak preferences] in
            let language = preferences?.appDisplayLanguage ?? .english
            overlayState?.statusText = AppCopy.text("Translation pack setup failed — showing transcript", language: language)
        }
        preferences.onChange = { [weak self] _ in
            self?.overlayCoordinator.applyPreferences()
        }
        preferences.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        // Subtitle windows already observe the history. Only forward menu changes.
        overlayState.$visibleSegments.map(SubtitleAvailability.init).removeDuplicates()
            .assign(to: &$subtitleAvailability)
        overlayState.$statusText.removeDuplicates().dropFirst().sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        overlayState.$detectedLanguage.removeDuplicates().dropFirst().sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        modelDownloader.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        translationPackCoordinator.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
    }

    isolated deinit {
        diarization?.cancel()
        transcriptionTask?.cancel()
        microphoneTranscriptionTask?.cancel()
        translationUpdatesTask?.cancel()
        powerTask?.cancel()
        captureEventsTask?.cancel()
        microphoneFailuresTask?.cancel()
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
        activeSessionLogDirectory?.stopAccessingSecurityScopedResource()
        if let activeTranscriptionProvider { Task { await activeTranscriptionProvider.stop() } }
        if let microphoneTranscriptionProvider { Task { await microphoneTranscriptionProvider.stop() } }
    }

    func activate() async {
        guard !activated else { return }
        activated = true
        await registry.register(appleSpeech)
        await registry.register(appleTranslation)
        await registry.register(qwenASR)
        await registry.register(qwenTranslation)
        appleSpeechSupportedLanguages = await AppleSpeechProvider.runtimeSupportedLanguages()
        overlayCoordinator.applyPreferences()
        startTranslationUpdates()
        startPowerMonitoring()
        startCaptureEventMonitoring()
        startMicrophoneFailureMonitoring()
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.stop() }
        }
    }

    func start() async {
        guard startup == nil, !endingSession, !captureIsActive else { return }
        sessionID = UUID()
        let task = Task { try await startCapture() }
        startup = task
        defer { startup = nil }
        do {
            try await task.value
        } catch {
            guard !endingSession, !task.isCancelled else { return }
            let failure = Self.captureFailure(from: error)
            if failure == .automaticModelMissing { showModelSettings() }
            await fail(failure)
        }
    }

    private func startCapture() async throws {
        if case .failed = captureState {
            try await transition(to: .idle)
        }
        translationFallback = nil

        try await transition(to: .requestingPermission)
        try Task.checkCancellation()
        let microphoneMode = preferences.microphoneMode
        let boost = preferences.quietAudioBoost
        let speakers = preferences.speakerDiarization
        let microphoneAudio = microphoneMode.isEnabled
            ? try await microphoneCapture.start(boostQuietAudio: boost.applies(to: .microphone)) : nil
        try Task.checkCancellation()
        let audio = try await audioCapture.start(boostQuietAudio: boost.applies(to: .systemAudio))

        let transcriptionConfiguration = try transcriptionConfiguration()
        let provider = try await registry.transcriptionProvider(
            id: preferences.transcriptionProvider,
            configuration: transcriptionConfiguration
        )
        try Task.checkCancellation()
        try await transition(to: .preparingModels)
        activeTranscriptionProvider = provider
        try await provider.prepare(configuration: transcriptionConfiguration)
        try Task.checkCancellation()
        if microphoneAudio != nil {
            let microphoneProvider: any TranscriptionProvider = await provider.id == .appleSpeech
                ? AppleSpeechProvider() : Qwen3ASRAdapter()
            microphoneTranscriptionProvider = microphoneProvider
            try await microphoneProvider.prepare(configuration: transcriptionConfiguration)
        }
        try Task.checkCancellation()
        try await prepareSelectedMLXTranslationIfNeeded()
        try Task.checkCancellation()
        await startSessionLoggingIfNeeded()
        await segmentStore.clear()
        try Task.checkCancellation()
        try await transition(to: .running)
        // The previous session stays available to save if startup fails or is cancelled.
        overlayState.clear()
        overlayState.microphoneMode = microphoneMode
        overlayState.isListening = true
        overlayState.statusText = captureStatusText
        overlayCoordinator.applyPreferences()

        startDiarization(speakers, microphoneEnabled: microphoneAudio != nil)
        transcriptionTask = consumeTranscripts(provider: provider, audio: audio, source: .systemAudio)
        if let microphoneAudio, let microphoneTranscriptionProvider {
            microphoneTranscriptionTask = consumeTranscripts(
                provider: microphoneTranscriptionProvider,
                audio: microphoneAudio,
                source: .microphone
            )
        }
    }

    func stop() async {
        guard !endingSession, startup != nil || captureIsActive else { return }
        endingSession = true
        defer { endingSession = false }
        startup?.cancel()
        _ = await startup?.result
        do {
            try await transition(to: .stopping)
        } catch {
            captureState = .stopping
        }
        await audioCapture.stop()
        await microphoneCapture.stop()
        await activeTranscriptionProvider?.finish()
        await microphoneTranscriptionProvider?.finish()
        await transcriptionTask?.value
        await microphoneTranscriptionTask?.value
        await diarization?.finish()
        diarization = nil
        speakerNotice = nil
        transcriptionTask = nil
        microphoneTranscriptionTask = nil
        activeTranscriptionProvider = nil
        microphoneTranscriptionProvider = nil
        await finishTranslations()
        overlayState.microphoneMode = nil
        overlayCoordinator.applyPreferences()
        await stopSessionLogging()
        mlxTranslationReady = false
        translationFallback = nil
        overlayState.isListening = false
        do {
            try await transition(to: .idle)
        } catch {
            captureState = .idle
        }
        overlayState.statusText = t("Stopped")
    }

    func restartCapture() async {
        if captureState == .running { await stop() }
        await start()
    }

    func toggleOverlayVisibility() {
        overlayCoordinator.toggleVisibility()
        overlayVisible = overlayCoordinator.isVisible
    }

    func toggleOverlayLock() {
        preferences.overlayLocked.toggle()
    }

    func resetOverlayFrames() {
        overlayCoordinator.resetFrames()
    }

    func saveSubtitles(_ mode: SubtitleDisplayMode, chooseDestination: () async -> URL?) async throws {
        guard !isSavingSubtitles, let snapshot = SubtitleExport(overlayState.visibleSegments, mode: mode) else { return }
        isSavingSubtitles = true
        defer { isSavingSubtitles = false }
        guard let url = await chooseDestination() else { return }
        try await sessionLogWriter.saveSnapshot(snapshot.text, to: url)
    }

    func openAudioPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func openMicrophonePrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }

    func setSessionLoggingEnabled(_ enabled: Bool) async {
        if enabled, preferences.sessionLogDirectoryBookmark == nil {
            chooseSessionLogDirectory()
            return
        }
        preferences.sessionLoggingEnabled = enabled
        if !enabled {
            sessionLoggingError = nil
            await stopSessionLogging()
        }
    }

    func chooseSessionLogDirectory() {
        let panel = NSOpenPanel()
        panel.title = t("Choose a folder for session files")
        panel.prompt = t("Choose")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let bookmark = try url.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            preferences.sessionLogDirectoryBookmark = bookmark
            preferences.sessionLogDirectoryPath = url.path
            preferences.sessionLoggingEnabled = true
            sessionLoggingError = nil
        } catch {
            sessionLoggingError = "The selected folder could not be saved."
        }
    }

    func revealSessionLogDirectory() {
        guard let path = preferences.sessionLogDirectoryPath else { return }
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: path)
    }

    func revealModel(_ descriptor: ModelDescriptor) {
        guard let directory = installedDirectory(for: descriptor) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([directory])
    }

    func openSettings(tab: SettingsTab? = nil) {
        if let tab { selectedSettingsTab = tab }
        NotificationCenter.default.post(name: .ostOpenSettings, object: nil)
    }

    private func showModelSettings() {
        openSettings(tab: .models)
    }

    private func startDiarization(_ selection: AudioInputSelection, microphoneEnabled: Bool) {
        speakerNotice = nil
        guard selection.applies(to: .systemAudio) || (microphoneEnabled && selection.applies(to: .microphone)) else {
            return
        }
        guard let model = modelCatalog.models.first(where: { $0.adapter == .sortformer }),
              let directory = installedDirectory(for: model) else {
            speakerNotice = "Install Sortformer in Models and restart capture."
            return
        }
        let session = sessionID
        diarization = SortformerSession(
            directory: directory, selection: selection,
            onWindow: { [weak self] window in
                await self?.applySpeakers(window, session: session)
            },
            onFailure: { [weak self] in
                await self?.diarizationFailed(session: session)
            }
        )
    }

    private func applySpeakers(_ window: SpeakerWindow, session: UUID) async {
        guard sessionID == session, diarization != nil, !Task.isCancelled else { return }
        if let segments = await segmentStore.applySpeakers(window), sessionID == session, !Task.isCancelled {
            overlayState.segments = segments
        }
    }

    private func diarizationFailed(session: UUID) {
        guard sessionID == session, diarization != nil else { return }
        diarization = nil
        speakerNotice = "Speaker labels unavailable. Transcription continues."
    }

    private func consumeTranscripts(
        provider: any TranscriptionProvider,
        audio: AsyncStream<PCMChunk>,
        source: AudioSource
    ) -> Task<Void, Never> {
        let speakerAudio = diarization?.sink(for: source)
        return Task { [weak self] in
            do {
                let events = await provider.transcribe(audio, speakerAudio: speakerAudio)
                for try await event in events {
                    guard !Task.isCancelled, let self else { break }
                    if case .segment(var segment) = event {
                        segment.audioSource = source
                        await self.handleTranscript(.segment(segment))
                    } else {
                        await self.handleTranscript(event)
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await self?.fail(Self.captureFailure(from: error))
            }
        }
    }

    func handleTranscript(_ event: TranscriptEvent) async {
        let session = sessionID
        switch event {
        case .discardPreview:
            let segments = await segmentStore.merge(event, limit: .max)
            guard sessionID == session, !Task.isCancelled else { return }
            overlayState.segments = segments
            return
        case .unsupportedLanguage:
            overlayState.statusText = t("Unsupported language")
            return
        case .silence:
            overlayState.statusText = t("Silence")
            return
        case .overload:
            overlayState.statusText = t("Processing delay")
            return
        case .segment(let segment):
            let segments = await segmentStore.merge(event, limit: .max)
            guard sessionID == session, !Task.isCancelled else { return }
            guard segment.isFinal || segments.suffix(AudioSource.allCases.count).contains(where: {
                !$0.isFinal && $0.id == segment.id
            }) else { return }
            overlayState.segments = segments
            if overlayState.detectedLanguage != segment.language,
               overlayState.visibleSegments.contains(where: { $0.id == segment.id }) {
                overlayState.detectedLanguage = segment.language
            }
            if overlayState.statusText != captureStatusText {
                overlayState.statusText = captureStatusText
            }
        }
        guard let segment = event.segment else { return }
        if segment.isFinal, preferences.sessionLoggingEnabled {
            do {
                try await sessionLogWriter.recordTranscript(
                    id: segment.id, text: segment.sourceText, audioSource: segment.audioSource
                )
            } catch {
                await sessionLogWriteFailed()
            }
        }
        guard sessionID == session, !Task.isCancelled else { return }
        guard (overlayState.microphoneMode ?? .off).translates(segment.audioSource) else { return }
        await translate(segment, session: session)
    }

    private func translate(_ segment: TranscriptSegment, session: UUID) async {
        let event = TranscriptEvent.segment(segment)
        if segment.language == preferences.targetLanguage {
            await translationScheduler.submit(
                event,
                target: preferences.targetLanguage,
                primary: appleTranslation
            )
            return
        }

        let target = preferences.targetLanguage
        do {
            let providers = try await translationProviders(source: segment.language, target: target)
            guard sessionID == session, !Task.isCancelled, target == preferences.targetLanguage else { return }
            await translationScheduler.submit(
                event,
                target: target,
                primary: providers.primary,
                fallback: providers.fallback
            )
        } catch let error as AppleTranslationProviderError {
            guard sessionID == session, !Task.isCancelled, target == preferences.targetLanguage else { return }
            if case .languagePackNotInstalled(let source, let target) = error {
                overlayState.statusText = t("Preparing translation language pack")
                translationPackCoordinator.request(source: source, target: target, segmentID: segment.id) { [weak self] ids in
                    guard let self, self.sessionID == session else { return }
                    await self.retryTranslations(ids, source: source, target: target)
                }
                translationPackCoordinator.retainPendingSegments(in: overlayState.segments)
            } else {
                overlayState.statusText = t("Unsupported translation language pair")
            }
        } catch {
            overlayState.statusText = t("Translation provider setup failed")
        }
    }

    func retryTranslations(_ ids: Set<UUID>, source: SupportedLanguage, target: SupportedLanguage) async {
        let session = sessionID
        // Resolve IDs against current text so a corrected or discarded preview is never replayed.
        for id in overlayState.segments.map(\.id) where ids.contains(id) {
            guard sessionID == session, preferences.targetLanguage == target, !Task.isCancelled else { return }
            guard let segment = overlayState.segments.first(where: { $0.id == id }),
                  segment.language == source else { continue }
            await translate(segment, session: session)
        }
    }

    private func translationProviders(
        source: SupportedLanguage,
        target: SupportedLanguage
    ) async throws -> (primary: any TranslationProvider, fallback: (any TranslationProvider)?) {
        if mlxTranslationReady {
            await qwenTranslation.setPromptTemplate(preferences.mlxTranslationPrompt)
            let primary = try await registry.translationProvider(
                id: .qwen3Translation,
                source: source,
                target: target
            )
            try await primary.prepare(source: source, target: target)
            return (primary, appleTranslation)
        }

        let primary = try await registry.translationProvider(
            id: .appleTranslation,
            source: source,
            target: target
        )
        try await primary.prepare(source: source, target: target)
        return (primary, nil)
    }

    private func prepareSelectedMLXTranslationIfNeeded() async throws {
        mlxTranslationReady = false
        guard preferences.translationProvider == .qwen3Translation else { return }
        guard let descriptor = modelCatalog.models.first(where: {
            $0.id == preferences.selectedTranslationModelID && $0.task == .translation
        }), let directory = installedDirectory(for: descriptor) else {
            translationFallback = .unavailable
            return
        }
        do {
            try await qwenTranslation.loadModel(at: directory)
            mlxTranslationReady = true
        } catch {
            translationFallback = .loadFailed
        }
    }

    private func transcriptionConfiguration() throws -> TranscriptionConfiguration {
        if preferences.transcriptionProvider == .appleSpeech {
            guard case .fixed = preferences.sourceMode else {
                throw ProviderRegistryError.automaticDetectionUnsupported(.appleSpeech)
            }
            return TranscriptionConfiguration(
                sourceMode: preferences.sourceMode,
                chineseScriptPreference: preferences.chineseScriptPreference,
                endpointSilenceSeconds: preferences.endpointSilenceSeconds
            )
        }

        guard let descriptor = modelCatalog.models.first(where: {
            $0.id == preferences.selectedASRModelID && $0.task == .transcription
        }), let directory = installedDirectory(for: descriptor) else {
            throw CaptureFailure.automaticModelMissing
        }
        return TranscriptionConfiguration(
            sourceMode: preferences.sourceMode,
            chineseScriptPreference: preferences.chineseScriptPreference,
            modelDirectory: directory,
            endpointSilenceSeconds: preferences.endpointSilenceSeconds,
            vocabulary: TranscriptionVocabulary.terms(from: preferences.transcriptionVocabulary)
        )
    }

    func installedDirectory(for descriptor: ModelDescriptor) -> URL? {
        guard let container = ModelStoreLayout.containerURL() else { return nil }
        return ModelStoreLayout.installedDirectory(for: descriptor, in: container)
    }

    private func startTranslationUpdates() {
        translationUpdatesTask = Task { [weak self, events = translationScheduler.updates] in
            for await update in events {
                guard let self else { return }
                guard !Task.isCancelled else { return }
                switch update {
                case .translated(let segmentID, let text, let isFinal, _):
                    self.overlayState.segments = await self.segmentStore.applyTranslation(
                        segmentID: segmentID,
                        text: text,
                        isFinal: isFinal,
                        limit: .max
                    )
                    if self.overlayState.statusText != self.captureStatusText {
                        self.overlayState.statusText = self.captureStatusText
                    }
                    if isFinal, self.preferences.sessionLoggingEnabled {
                        do {
                            try await self.sessionLogWriter.recordTranslation(id: segmentID, text: text)
                        } catch {
                            await self.sessionLogWriteFailed()
                        }
                    }
                case .failed:
                    self.overlayState.statusText = self.t("Translation failed — showing transcript")
                }
            }
        }
    }

    private func startPowerMonitoring() {
        powerTask = Task { [weak self, events = powerMonitor.events] in
            for await event in events {
                guard let self else { return }
                switch event {
                case .willSleep:
                    if await recovery.prepareForSleep(state: captureState) {
                        overlayState.isListening = false
                        await audioCapture.suspendForSleep()
                        await microphoneCapture.suspendForSleep()
                    }
                case .didWake:
                    if await recovery.shouldRestartAfterWake(
                        permissionAvailable: true,
                        outputDeviceAvailable: true
                    ) {
                        do {
                            try await audioCapture.resumeAfterWake()
                            try await microphoneCapture.resumeAfterWake()
                            overlayState.isListening = true
                        } catch {
                            await fail(Self.captureFailure(from: error))
                        }
                    }
                case .memoryPressure(let level):
                    await handleMemoryPressure(level)
                }
            }
        }
    }

    private func startCaptureEventMonitoring() {
        captureEventsTask = Task { [weak self, events = audioCapture.events] in
            for await event in events {
                guard let self else { return }
                guard captureState == .running else { continue }
                switch event {
                case .running: overlayState.statusText = captureStatusText
                case .reconfiguring: overlayState.statusText = t("Reconfiguring audio output")
                case .failed(let error):
                    if case .permissionDenied = error {
                        await fail(.permissionRevoked)
                    } else {
                        await fail(Self.captureFailure(from: error))
                    }
                case .stopped: break
                }
            }
        }
    }

    private func finishTranslations() async {
        sessionID = UUID()
        translationPackCoordinator.cancel()
        await translationScheduler.finish()
        await translationUpdatesTask?.value
        await appleTranslation.cancelAll()
        await qwenTranslation.unload()
        translationScheduler = TranslationScheduler()
        if activated { startTranslationUpdates() }
    }

    private func transition(to state: CaptureState) async throws {
        captureState = try await stateMachine.transition(to: state)
    }

    private func startMicrophoneFailureMonitoring() {
        microphoneFailuresTask = Task { [weak self, events = microphoneCapture.failures] in
            for await error in events {
                guard let self else { return }
                guard captureIsActive else { continue }
                await fail(Self.captureFailure(from: error))
            }
        }
    }

    private func fail(_ failure: CaptureFailure) async {
        guard !endingSession else { return }
        if case .failed = captureState { return }
        endingSession = true
        defer { endingSession = false }
        startup?.cancel()
        _ = await startup?.result
        sessionID = UUID()
        do {
            captureState = try await stateMachine.transition(to: .failed(failure))
        } catch {
            captureState = .failed(failure)
        }
        diarization?.cancel()
        await diarization?.finish()
        diarization = nil
        speakerNotice = nil
        transcriptionTask?.cancel()
        transcriptionTask = nil
        microphoneTranscriptionTask?.cancel()
        microphoneTranscriptionTask = nil
        await translationScheduler.cancelAll()
        await appleTranslation.cancelAll()
        await qwenTranslation.cancelAll()
        await activeTranscriptionProvider?.stop()
        activeTranscriptionProvider = nil
        await microphoneTranscriptionProvider?.stop()
        microphoneTranscriptionProvider = nil
        await finishTranslations()
        await audioCapture.stop()
        await microphoneCapture.stop()
        overlayState.microphoneMode = nil
        overlayCoordinator.applyPreferences()
        await stopSessionLogging()
        mlxTranslationReady = false
        translationFallback = nil
        overlayState.isListening = false
        overlayState.statusText = AppCopy.captureFailure(failure, language: preferences.appDisplayLanguage)
    }

    private func handleMemoryPressure(_ level: MemoryPressureLevel) async {
        guard !endingSession else { return }
        if let diarization {
            diarization.cancel()
            speakerNotice = "Low memory. Speaker labels paused until restart."
            await diarization.finish()
            if self.diarization === diarization { self.diarization = nil }
        }
        let action = MemoryPressureRecoveryPolicy.action(
            level: level,
            captureIsActive: captureIsActive,
            mlxTranslationIsLoaded: mlxTranslationReady
        )
        switch action {
        case .keepActiveModels:
            break
        case .releaseUnusedModels:
            await qwenASR.stop()
            await qwenTranslation.unload()
            mlxTranslationReady = false
        case .fallbackMLXTranslation:
            await qwenTranslation.cancelAll()
            await qwenTranslation.unload()
            mlxTranslationReady = false
            translationFallback = .memoryPressure
            overlayState.statusText = captureStatusText
        }
    }

    private func startSessionLoggingIfNeeded() async {
        sessionLoggingError = nil
        guard preferences.sessionLoggingEnabled,
              let bookmark = preferences.sessionLogDirectoryBookmark else { return }
        var stale = false
        do {
            let directory = try URL(
                resolvingBookmarkData: bookmark,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            )
            guard directory.startAccessingSecurityScopedResource() else {
                throw CocoaError(.fileReadNoPermission)
            }
            activeSessionLogDirectory = directory
            if stale {
                preferences.sessionLogDirectoryBookmark = try directory.bookmarkData(
                    options: .withSecurityScope,
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
            }
            try await sessionLogWriter.start(directory: directory)
        } catch {
            activeSessionLogDirectory?.stopAccessingSecurityScopedResource()
            activeSessionLogDirectory = nil
            sessionLoggingError = "Session files could not be created in the selected folder."
        }
    }

    private func sessionLogWriteFailed() async {
        sessionLoggingError = "Session file recording stopped because a write failed."
        await stopSessionLogging()
    }

    private func stopSessionLogging() async {
        await sessionLogWriter.finish()
        activeSessionLogDirectory?.stopAccessingSecurityScopedResource()
        activeSessionLogDirectory = nil
    }

    private func t(_ english: String) -> String {
        AppCopy.text(english, language: preferences.appDisplayLanguage)
    }

    private var captureIsActive: Bool {
        switch captureState {
        case .requestingPermission, .preparingModels, .running, .stopping: true
        case .idle, .failed: false
        }
    }

    private var captureStatusText: String {
        switch translationFallback {
        case .unavailable: t("MLX translation model unavailable — using Apple Translation")
        case .loadFailed: t("MLX translation model failed to load — using Apple Translation")
        case .memoryPressure: t("Memory pressure — using Apple Translation")
        case nil: t("Capturing")
        }
    }

    private static func captureFailure(from error: Error) -> CaptureFailure {
        if let failure = error as? CaptureFailure { return failure }
        if let microphoneError = error as? MicrophoneCaptureError {
            switch microphoneError {
            case .permissionDenied: return .microphonePermissionDenied
            case .inputUnavailable: return .microphoneUnavailable
            case .captureFailed: return .microphoneCaptureFailed
            }
        }
        if let audioError = error as? CoreAudioTapError {
            switch audioError {
            case .permissionDenied: return .permissionDenied
            case .outputDeviceUnavailable: return .outputDeviceUnavailable
            default: return .audioSystem(audioError.localizedDescription)
            }
        }
        if let registryError = error as? ProviderRegistryError {
            switch registryError {
            case .automaticDetectionUnsupported: return .automaticModelMissing
            case .languageUnsupported(_, let language): return .unsupportedLanguage(language)
            default: return .modelLoadFailed
            }
        }
        if let speechError = error as? AppleSpeechProviderError {
            switch speechError {
            case .automaticModeUnsupported: return .automaticModelMissing
            case .localeUnsupported(let language): return .unsupportedLanguage(language)
            case .assetUnavailable(let language): return .speechLanguagePackUnavailable(language)
            case .incompatibleAudioFormat: return .audioSystem("The transcription audio format is incompatible.")
            case .audioReadFailed: return .audioSystem("Apple Speech could not read the audio stream.")
            case .notPrepared: return .modelLoadFailed
            }
        }
        if let mlxError = error as? Qwen3ASRAdapterError {
            switch mlxError {
            case .unsupportedLanguage: return .unsupportedDetectedLanguage
            case .modelDirectoryMissing, .modelNotPrepared: return .modelLoadFailed
            }
        }
        return .modelLoadFailed
    }
}
