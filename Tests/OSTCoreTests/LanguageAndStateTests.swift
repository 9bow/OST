import CoreGraphics
import Foundation
import OSTCore
import Testing

private actor LimitedTranscriptionProvider: TranscriptionProvider {
    nonisolated let id = ProviderID.appleSpeech
    nonisolated let capabilities = TranscriptionCapabilities(
        supportedLanguages: [.english],
        supportsAutomaticLanguageDetection: false,
        supportsVolatileResults: true
    )

    func prepare(configuration: TranscriptionConfiguration) {}

    func transcribe(
        _ audio: AsyncStream<PCMChunk>, speakerAudio: SpeakerAudioSink?
    ) -> AsyncThrowingStream<TranscriptEvent, Error> {
        AsyncThrowingStream { $0.finish() }
    }

    func finish() {}
    func stop() {}
}

@Test func languageLocaleMapping() {
    #expect(SupportedLanguage.english.localeIdentifier == "en")
    #expect(SupportedLanguage.chineseSimplified.localeIdentifier == "zh-Hans")
    #expect(SupportedLanguage.chineseTraditional.localeIdentifier == "zh-Hant")
    #expect(SupportedLanguage.japanese.localeIdentifier == "ja")
    #expect(SupportedLanguage.korean.localeIdentifier == "ko")
}

@Test func productLanguagePickerGroupsChineseLocales() {
    #expect(SupportedLanguage.productPickerCases.count == 4)
    #expect(SupportedLanguage.productPickerCases.filter(\.isChinese).count == 1)
    #expect(SupportedLanguage.chineseSimplified.productDisplayName == "중국어")
    #expect(SupportedLanguage.chineseTraditional.applyingChinesePreference(.simplified)
        == .chineseSimplified)
    #expect(SupportedLanguage.chineseSimplified.applyingChinesePreference(.traditional)
        == .chineseTraditional)
}

@Test func silenceDetectorReportsOnceUntilSpeechResetsIt() {
    var detector = SilenceDetector(requiredSilentSamples: 8)
    let first = detector.observe([0, 0, 0, 0])
    let thresholdReached = detector.observe([0, 0, 0, 0])
    let repeated = detector.observe([0, 0, 0, 0])
    let speech = detector.observe([0.5])
    let afterReset = detector.observe([0, 0, 0, 0, 0, 0, 0, 0])
    #expect(first == false)
    #expect(thresholdReached)
    #expect(repeated == false)
    #expect(speech == false)
    #expect(afterReset)
}

@Test func captureStateTransitions() async throws {
    let machine = CaptureStateMachine()
    #expect(try await machine.transition(to: .requestingPermission) == .requestingPermission)
    #expect(try await machine.transition(to: .preparingModels) == .preparingModels)
    #expect(try await machine.transition(to: .running) == .running)
    #expect(try await machine.transition(to: .stopping) == .stopping)
    #expect(try await machine.transition(to: .idle) == .idle)
}

@Test func invalidCaptureTransitionIsRejected() async {
    let machine = CaptureStateMachine()
    await #expect(throws: CaptureTransitionError.self) {
        try await machine.transition(to: .running)
    }
}

@Test func sleepAndDeviceRecoveryOnlyRestartsPriorRunningCapture() async {
    let recovery = CaptureRecoveryCoordinator()
    #expect(await recovery.prepareForSleep(state: .idle) == false)
    #expect(await recovery.shouldRestartAfterWake(permissionAvailable: true, outputDeviceAvailable: true) == false)
    #expect(await recovery.prepareForSleep(state: .running))
    #expect(await recovery.shouldRestartAfterWake(permissionAvailable: true, outputDeviceAvailable: true))
    #expect(await recovery.shouldReconfigureForDeviceChange(state: .running))
    #expect(await recovery.shouldReconfigureForDeviceChange(state: .idle) == false)
}

@Test func memoryPressureRecoveryKeepsASRAndDropsMLXTranslationFirst() {
    #expect(MemoryPressureRecoveryPolicy.action(
        level: .warning,
        captureIsActive: true,
        mlxTranslationIsLoaded: true
    ) == .keepActiveModels)
    #expect(MemoryPressureRecoveryPolicy.action(
        level: .critical,
        captureIsActive: true,
        mlxTranslationIsLoaded: true
    ) == .fallbackMLXTranslation)
    #expect(MemoryPressureRecoveryPolicy.action(
        level: .critical,
        captureIsActive: true,
        mlxTranslationIsLoaded: false
    ) == .keepActiveModels)
    #expect(MemoryPressureRecoveryPolicy.action(
        level: .warning,
        captureIsActive: false,
        mlxTranslationIsLoaded: true
    ) == .releaseUnusedModels)
}

@Test func overlayFrameIsClampedToVisibleScreen() {
    let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let restored = OverlayFrameRestorer.restoredFrame(
        stored: CGRect(x: 3000, y: 2000, width: 2000, height: 20),
        visibleFrames: [visible],
        primaryVisibleFrame: visible
    )
    #expect(restored.width == 720)
    #expect(restored.height == 180)
    #expect(visible.contains(restored))

    let clamped = OverlayFrameRestorer.clamp(
        CGRect(x: -500, y: -500, width: 100, height: 50),
        to: visible
    )
    #expect(clamped.width == 320)
    #expect(clamped.height == 96)
    #expect(visible.contains(clamped))
}

@Test func overlayRestoresToTheScreenContainingMostOfTheWindow() {
    let left = CGRect(x: -1280, y: 0, width: 1280, height: 800)
    let right = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let stored = CGRect(x: -64, y: 50, width: 720, height: 210)
    for screens in [[left, right], [right, left]] {
        let frame = OverlayFrameRestorer.restoredFrame(
            stored: stored, visibleFrames: screens, primaryVisibleFrame: left
        )
        #expect(frame == CGRect(x: 0, y: 50, width: 720, height: 210))
    }
}

@Test func overlayResetKeepsATallWindowInsideASmallDisplay() {
    let screen = CGRect(x: -640, y: -50, width: 640, height: 400)
    let frame = OverlayFrameRestorer.restoredFrame(
        stored: nil, visibleFrames: [], primaryVisibleFrame: screen,
        defaultSize: CGSize(width: 720, height: 360)
    )
    #expect(screen.contains(frame))
    #expect(frame.midX == screen.midX)
    #expect(frame.height == 360)
}

@Test func preferenceRangesAreClamped() {
    let preferences = PreferencesSnapshot(
        sourceFontSize: 2,
        translationFontSize: 100,
        previewFontSize: 100,
        backgroundOpacity: 2,
        overlayLineCount: 20,
        endpointSilenceSeconds: 0.1
    )
    #expect(preferences.sourceFontSize == 12)
    #expect(preferences.translationFontSize == 72)
    #expect(preferences.previewFontSize == 72)
    #expect(preferences.backgroundOpacity == 1)
    #expect(preferences.overlayLineCount == 10)
    #expect(preferences.endpointSilenceSeconds == 0.4)

    let minimumLines = PreferencesSnapshot(overlayLineCount: 2)
    #expect(minimumLines.overlayLineCount == 2)
}

@Test func providerRegistryRejectsAutomaticAndUnsupportedLanguages() async throws {
    let registry = ProviderRegistry()
    await registry.register(LimitedTranscriptionProvider())
    await #expect(throws: ProviderRegistryError.self) {
        try await registry.transcriptionProvider(
            id: .appleSpeech,
            configuration: TranscriptionConfiguration(
                sourceMode: .automatic,
                chineseScriptPreference: .simplified
            )
        )
    }
    await #expect(throws: ProviderRegistryError.self) {
        try await registry.transcriptionProvider(
            id: .appleSpeech,
            configuration: TranscriptionConfiguration(
                sourceMode: .fixed(.japanese),
                chineseScriptPreference: .simplified
            )
        )
    }
}

@Test func combinedAndSplitLayoutSettingsRoundTrip() throws {
    for layout in OverlayLayout.allCases {
        let original = PreferencesSnapshot(
            mlxTranslationPrompt: "Translate {source_language} into {target_language}.",
            overlayLayout: layout,
            previewFontSize: 24,
            previewColor: RGBAColor(red: 0.4, green: 0.8, blue: 1),
            overlayLineCount: 10,
            endpointSilenceSeconds: 1.3,
            subtitleAlignment: .trailing
        )
        let decoded = try JSONDecoder().decode(
            PreferencesSnapshot.self,
            from: JSONEncoder().encode(original)
        )
        #expect(decoded.overlayLayout == layout)
        #expect(decoded.mlxTranslationPrompt == "Translate {source_language} into {target_language}.")
        #expect(decoded.previewFontSize == 24)
        #expect(decoded.previewColor == RGBAColor(red: 0.4, green: 0.8, blue: 1))
        #expect(decoded.overlayLineCount == 10)
        #expect(decoded.endpointSilenceSeconds == 1.3)
        #expect(decoded.subtitleAlignment == .trailing)
    }
}

@Test func olderPreferencesReceiveEndpointAndLineDefaults() throws {
    let decoded = try JSONDecoder().decode(
        PreferencesSnapshot.self,
        from: Data("{}".utf8)
    )
    #expect(decoded.overlayLineCount == 3)
    #expect(decoded.subtitleDisplayMode == .both)
    #expect(decoded.overlayLocked == true)
    #expect(decoded.endpointSilenceSeconds == 0.8)
    #expect(decoded.subtitleAlignment == .leading)
    #expect(decoded.previewFontSize == 28)
    #expect(decoded.previewColor == .white)
    #expect(decoded.mlxTranslationPrompt == MLXPromptDefaults.translation)
    #expect(decoded.appDisplayLanguage == .english)
    #expect(decoded.sessionLoggingEnabled == false)
    #expect(decoded.sessionLogDirectoryBookmark == nil)
    #expect(decoded.sessionLogDirectoryPath == nil)
}

@Test(arguments: OverlayLayout.allCases, SubtitleDisplayMode.allCases)
func subtitleDisplayModeRoundTrips(layout: OverlayLayout, mode: SubtitleDisplayMode) throws {
    let original = PreferencesSnapshot(overlayLayout: layout, subtitleDisplayMode: mode)
    let decoded = try JSONDecoder().decode(
        PreferencesSnapshot.self,
        from: JSONEncoder().encode(original)
    )
    #expect(decoded == original)
}

@Test func singleSubtitleAreaUsesOnlyItsOwnHeight() {
    let sourceOnly = OverlaySizing.combinedSize(
        lineCount: 3,
        sourceFontSize: 20,
        translationFontSize: 72,
        previewFontSize: 72,
        displayMode: .sourceOnly,
        maximumHeight: 900
    )
    let translationOnly = OverlaySizing.combinedSize(
        lineCount: 3,
        sourceFontSize: 72,
        translationFontSize: 28,
        previewFontSize: 40,
        displayMode: .translationOnly,
        maximumHeight: 900
    )
    #expect(sourceOnly.height == 168)
    #expect(translationOnly.height == 248)
}

@Test func appDisplayLanguageSupportsFourLocalesAndDefaultsToEnglish() {
    #expect(AppDisplayLanguage.allCases == [.english, .chinese, .japanese, .korean])
    #expect(PreferencesSnapshot().appDisplayLanguage == .english)
    #expect(AppDisplayLanguage.chinese.localeIdentifier == "zh-Hans")
}

@Test func sessionLoggingPreferencesRoundTrip() throws {
    let original = PreferencesSnapshot(
        appDisplayLanguage: .japanese,
        sessionLoggingEnabled: true,
        sessionLogDirectoryBookmark: Data([1, 2, 3]),
        sessionLogDirectoryPath: "/tmp/OST"
    )
    let decoded = try JSONDecoder().decode(
        PreferencesSnapshot.self,
        from: JSONEncoder().encode(original)
    )
    #expect(decoded.appDisplayLanguage == .japanese)
    #expect(decoded.sessionLoggingEnabled)
    #expect(decoded.sessionLogDirectoryBookmark == Data([1, 2, 3]))
    #expect(decoded.sessionLogDirectoryPath == "/tmp/OST")
}

@Test func sessionLogWriterCreatesSeparateStableFiles() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: directory) }
    let writer = SessionLogWriter()
    let startedAt = Date(timeIntervalSince1970: 1_783_775_840) // 2026-07-11 in UTC
    let urls = try await writer.start(directory: directory, startedAt: startedAt)

    #expect(urls.transcript.lastPathComponent.hasSuffix("-transcript.txt"))
    #expect(urls.translation.lastPathComponent.hasSuffix("-translation.txt"))

    let firstID = UUID()
    let secondID = UUID()
    try await writer.recordTranscript(id: firstID, text: "First sentence.")
    try await writer.recordTranscript(id: firstID, text: "First sentence corrected.")
    try await writer.recordTranscript(id: secondID, text: "Second sentence.")
    try await writer.recordTranslation(id: secondID, text: "두 번째 문장입니다.")
    try await writer.recordTranslation(id: firstID, text: "첫 번째 문장입니다.")
    await writer.finish()

    #expect(try String(contentsOf: urls.transcript, encoding: .utf8)
        == "First sentence corrected.\nSecond sentence.\n")
    #expect(try String(contentsOf: urls.translation, encoding: .utf8)
        == "첫 번째 문장입니다.\n두 번째 문장입니다.\n")
}

@Test func olderPreferencesReuseTranslationStyleForTheNewPreview() throws {
    let decoded = try JSONDecoder().decode(
        PreferencesSnapshot.self,
        from: Data(#"{"translationFontSize":34,"translationColor":{"red":0.2,"green":0.8,"blue":0.4,"alpha":1}}"#.utf8)
    )
    #expect(decoded.previewFontSize == 34)
    #expect(decoded.previewColor == RGBAColor(red: 0.2, green: 0.8, blue: 0.4))
}

@Test func mlxPromptTemplatesRenderTheSelectedLanguagePair() {
    let rendered = MLXPromptDefaults.renderTranslation(
        template: "Translate {source_language} into {target_language}.",
        source: .english,
        target: .korean
    )
    #expect(rendered == "Translate English into Korean.")
    #expect(MLXPromptDefaults.transcription.contains("Output only the transcript text"))
}

@Test func mlxTranslationRespectsChineseScriptWithoutChangingASRLanguageNames() {
    let rendered = MLXPromptDefaults.renderTranslation(
        template: "{source_language} to {target_language}",
        source: .chineseSimplified, target: .chineseTraditional
    )
    #expect(rendered == "Simplified Chinese to Traditional Chinese")
    #expect(SupportedLanguage.chineseTraditional.modelLanguageName == "Chinese")
    #expect(MLXModelOutputSanitizer.translation(
        "Traditional Chinese：謝謝", prompt: rendered, sourceText: "Thank you.", target: .chineseTraditional
    ) == "謝謝")
}

@Test func mlxTranslationOutputRemovesPromptEchoAndUsesTheLastLabeledResult() {
    let prompt = MLXPromptDefaults.renderTranslation(
        template: MLXPromptDefaults.translation,
        source: .english,
        target: .korean
    )
    let output = """
    translated text: Return only the translation. Do not explain, analyze, or include thinking.
    Korean: \"정말 기대할 만한 미래입니다.\"
    Ryan, return it.
    translated text: 감사합니다.
    """
    #expect(MLXModelOutputSanitizer.translation(
        output,
        prompt: prompt,
        sourceText: "Thank you.",
        target: .korean
    ) == "감사합니다.")
}

@Test func mlxTranscriptionOutputRemovesPromptAndTranscriptPrefix() {
    let output = """
    \(MLXPromptDefaults.transcription)
    Transcript: We need to go bigger.
    """
    #expect(MLXModelOutputSanitizer.transcription(
        output,
        prompt: MLXPromptDefaults.transcription,
        language: .english
    ) == "We need to go bigger.")
}

@Test func overlayPreferredHeightShrinksWithTheConfiguredLineCount() {
    let tenLines = OverlaySizing.combinedSize(
        lineCount: 10,
        sourceFontSize: 20,
        translationFontSize: 28,
        maximumHeight: 900
    )
    let threeLines = OverlaySizing.combinedSize(
        lineCount: 3,
        sourceFontSize: 20,
        translationFontSize: 28,
        maximumHeight: 900
    )
    #expect(tenLines.height > threeLines.height)
    #expect(threeLines.width == tenLines.width)
    #expect(threeLines.height == 375)
}

@Test func overlayHeightAddsTwoPreviewLinesBeyondConfirmedHistory() {
    let combined = OverlaySizing.combinedSize(
        lineCount: 5,
        sourceFontSize: 20,
        translationFontSize: 28,
        maximumHeight: 900
    )
    let source = OverlaySizing.sourceSize(
        lineCount: 5,
        fontSize: 20,
        maximumHeight: 900
    )
    #expect(combined.height == 515)
    #expect(source.height == 228)
}

@Test func translationPreviewFontSizeChangesOnlyItsReservedHeight() {
    let combined = OverlaySizing.combinedSize(
        lineCount: 5,
        sourceFontSize: 20,
        translationFontSize: 28,
        previewFontSize: 40,
        maximumHeight: 900
    )
    let translation = OverlaySizing.translationSize(
        lineCount: 5,
        fontSize: 28,
        previewFontSize: 40,
        maximumHeight: 900
    )
    #expect(combined.height == 545)
    #expect(translation.height == 328)
}

@Test func permissionAndLanguagePackFailuresRemainDistinct() {
    #expect(CaptureFailure.permissionDenied != .permissionRevoked)
    #expect(CaptureFailure.speechLanguagePackUnavailable(.korean)
        != .translationLanguagePackUnavailable)
}

@Test func quickSessionRestartPreservesBothRecordings() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let writer = SessionLogWriter()
    let time = Date()
    let first = try await writer.start(directory: directory, startedAt: time)
    try await writer.recordTranscript(id: UUID(), text: "First")
    await writer.finish()
    let second = try await writer.start(directory: directory, startedAt: time)
    try await writer.recordTranscript(id: UUID(), text: "Second")
    #expect(first != second)
    #expect(try String(contentsOf: first.transcript, encoding: .utf8) == "First\n")
    #expect(try String(contentsOf: second.transcript, encoding: .utf8) == "Second\n")
}

@Test func sessionFilesAppendNewLinesAndCorrectHistoricalUTF8Text() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let writer = SessionLogWriter()
    let urls = try await writer.start(directory: directory)
    let original = try FileHandle(forReadingFrom: urls.transcript)
    defer { try? original.close() }
    let ids = (0..<1_100).map { _ in UUID() }
    for (index, id) in ids.enumerated() {
        try await writer.recordTranscript(id: id, text: "문장 \(index)")
        if index.isMultiple(of: 2) { try await writer.recordTranslation(id: id, text: "Line \(index)") }
    }
    // An open reader still sees every append to the original file.
    let appended = try original.readToEnd()
    #expect(appended == Data((0..<1_100).map { "문장 \($0)\n" }.joined().utf8))
    try await writer.recordTranscript(id: ids[0], text: "修正", audioSource: .microphone)
    try await writer.recordTranslation(id: ids[1], text: "늦은 번역")
    try await writer.recordTranscript(id: ids[2], text: "A longer correction")
    await writer.finish()
    let transcript = try String(contentsOf: urls.transcript, encoding: .utf8).components(separatedBy: "\n")
    let translation = try String(contentsOf: urls.translation, encoding: .utf8).components(separatedBy: "\n")
    #expect(transcript.prefix(3) == ["[Microphone] 修正", "문장 1", "A longer correction"])
    #expect(transcript.suffix(2) == ["문장 1099", ""])
    #expect(transcript.count == 1_101)
    #expect(translation.prefix(3) == ["[Microphone] Line 0", "늦은 번역", "Line 2"])
    #expect(translation.suffix(2) == ["Line 1098", ""])
    #expect(translation.count == 552)
}

@Test(arguments: [false, true]) func interruptedStartupCanStopAndRestart(preparingModels: Bool) async throws {
    let machine = CaptureStateMachine()
    try await machine.transition(to: .requestingPermission)
    if preparingModels { try await machine.transition(to: .preparingModels) }
    try await machine.transition(to: .stopping)
    try await machine.transition(to: .idle)
    #expect(try await machine.transition(to: .requestingPermission) == .requestingPermission)
}
