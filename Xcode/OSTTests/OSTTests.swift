import OSTCore
import OSTPlatform
@testable import OST
import CoreAudio
import Foundation
import SwiftUI
import XCTest

final class OSTTests: XCTestCase {
    func testMicrophoneCaptureWithCurrentHardware() async throws {
        guard ProcessInfo.processInfo.environment["OST_TEST_MICROPHONE"] == "1" else {
            throw XCTSkip("Set OST_TEST_MICROPHONE=1 to capture from the current microphone.")
        }
        let capture = MicrophoneCapture()
        do {
            var device = AudioObjectID(kAudioObjectUnknown)
            var size = UInt32(MemoryLayout<AudioObjectID>.size)
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultInputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            let status = AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device
            )
            XCTAssertEqual(status, noErr)
            guard status == noErr else { return }
            if device == kAudioObjectUnknown {
                do {
                    _ = try await capture.start()
                    XCTFail("Capture must report an unavailable microphone when no input device exists.")
                } catch MicrophoneCaptureError.inputUnavailable {}
                await capture.stop()
                return
            }
            let audio = try await capture.start()
            let chunks = try await withThrowingTaskGroup(of: [PCMChunk].self) { group in
                group.addTask {
                    var chunks: [PCMChunk] = []
                    for await chunk in audio where !chunk.samples.isEmpty {
                        chunks.append(chunk)
                        if chunks.count == 3 { return chunks }
                    }
                    throw MicrophoneCaptureError.captureFailed
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(8))
                    throw MicrophoneCaptureError.captureFailed
                }
                defer { group.cancelAll() }
                let result = try await group.next()
                return try XCTUnwrap(result)
            }
            XCTAssertEqual(chunks.count, 3)
            XCTAssertTrue(chunks.allSatisfy { $0.sampleRate == 16_000 && $0.samples.allSatisfy { $0.isFinite } })
            XCTAssertLessThan(chunks[0].startTime, chunks[1].startTime)
            XCTAssertLessThan(chunks[1].startTime, chunks[2].startTime)
            await capture.stop()
        } catch {
            await capture.stop()
            throw error
        }
    }

    @MainActor
    func testActivatedModelCanBeReleasedWhileMonitorsAreWaiting() async {
        var model: AppModel? = AppModel()
        weak var observed = model
        weak var history = model?.overlayState
        await model?.activate()
        model?.toggleOverlayVisibility()
        await Task.yield()
        model = nil
        for _ in 0..<20 where history != nil {
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNil(observed)
        XCTAssertNil(history)
    }

    func testBundledCatalogIsValid() throws {
        let catalog = try ModelCatalog.bundled()
        XCTAssertEqual(catalog.models.count, 5)
        XCTAssertNoThrow(try catalog.validate())
    }

    func testMLXMetalLibraryIsColocatedWithExecutable() throws {
        let executable = try XCTUnwrap(Bundle.main.executableURL)
        let metalLibrary = executable.deletingLastPathComponent().appending(path: "mlx.metallib")
        XCTAssertTrue(FileManager.default.fileExists(atPath: metalLibrary.path))
        XCTAssertEqual(
            try FileManager.default.destinationOfSymbolicLink(atPath: metalLibrary.path),
            "../Resources/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib"
        )
    }

    func testMainPrivacyDefaults() {
        let snapshot = PreferencesSnapshot()
        XCTAssertFalse(snapshot.overlayLocked)
        XCTAssertEqual(snapshot.backgroundOpacity, 0.65)
        XCTAssertEqual(snapshot.sourceFontSize, 20)
        XCTAssertEqual(snapshot.translationFontSize, 28)
        XCTAssertEqual(snapshot.appDisplayLanguage, .english)
        XCTAssertFalse(snapshot.sessionLoggingEnabled)
        XCTAssertNil(snapshot.sessionLogDirectoryBookmark)
        XCTAssertEqual(snapshot.microphoneMode, .off)
        XCTAssertEqual(snapshot.quietAudioBoost, .off)
        XCTAssertEqual(snapshot.speakerDiarization, .off)
    }

    @MainActor
    func testQuietAudioBoostPersistsWithoutEnablingMicrophoneCapture() {
        let suiteName = "OSTTests.quiet-audio.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = PreferencesStore(userDefaults: defaults)
        for mode in QuietAudioBoost.allCases + [.off] {
            preferences.quietAudioBoost = mode
            let restored = PreferencesStore(userDefaults: defaults)
            XCTAssertEqual(restored.quietAudioBoost, mode)
            XCTAssertEqual(restored.microphoneMode, .off)
        }
    }

    @MainActor
    func testSpeakerSelectionPersistsIndependentlyOfBoostAndCapture() {
        let suite = "OSTTests.speakers.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = PreferencesStore(userDefaults: defaults)
        preferences.quietAudioBoost = .systemAudioOnly
        for mode in AudioInputSelection.allCases + [.off] {
            preferences.speakerDiarization = mode
            let restored = PreferencesStore(userDefaults: defaults)
            XCTAssertEqual(restored.speakerDiarization, mode)
            XCTAssertEqual(restored.quietAudioBoost, .systemAudioOnly)
            XCTAssertEqual(restored.microphoneMode, .off)
        }
    }

    func testAudioOptionsAreLocalized() {
        let keys = [
            "Speaker diarization", "Speaker",
            "Sortformer labels up to four speakers per input. Numbers are independent. Restart capture after changes.",
            "Enable microphone input separately to label its speakers.",
            "Install Sortformer in Models and restart capture.",
            "Speaker labels unavailable. Transcription continues.",
            "Low memory. Speaker labels paused until restart.",
            "Quiet audio boost", "Apply to", "Off", "Microphone only", "System audio only", "Both",
            "Boosts quiet sounds for transcription only. Background noise may also increase. Restart capture after changes."
        ]
        for language in AppDisplayLanguage.allCases where language != .english {
            for key in keys {
                XCTAssertNotEqual(AppCopy.text(key, language: language), key)
            }
        }
    }

    @MainActor
    func testMicrophoneModeAndColorPersist() {
        let suiteName = "OSTTests.microphone.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = PreferencesStore(userDefaults: defaults)
        let color = RGBAColor(red: 0.1, green: 0.8, blue: 0.4, alpha: 0.8)
        for mode in MicrophoneMode.allCases {
            preferences.microphoneMode = mode
            preferences.microphoneColor = color
            let restored = PreferencesStore(userDefaults: defaults)
            XCTAssertEqual(restored.microphoneMode, mode)
            XCTAssertEqual(restored.microphoneColor, color)
        }
    }

    @MainActor
    func testMicrophoneTranscriptionOnlySkipsTranslationUntilNextSession() async {
        let suiteName = "OSTTests.microphone-routing.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = PreferencesStore(userDefaults: defaults)
        preferences.targetLanguage = .english
        let scheduler = TranslationScheduler()
        let model = AppModel(preferences: preferences, translationScheduler: scheduler)
        defer { model.toggleOverlayVisibility() }
        var updates = scheduler.updates.makeAsyncIterator()

        model.overlayState.microphoneMode = .transcription
        preferences.microphoneMode = .transcriptionAndTranslation
        let microphone = TranscriptSegment(
            startTime: .zero, language: .english, sourceText: "My speech", isFinal: true,
            audioSource: .microphone
        )
        let system = TranscriptSegment(
            startTime: .zero, language: .english, sourceText: "System speech", isFinal: true
        )
        await model.handleTranscript(.segment(microphone))
        await model.handleTranscript(.segment(system))
        let systemUpdate = await updates.next()
        XCTAssertEqual(systemUpdate, .translated(
            segmentID: system.id, text: system.sourceText, isFinal: true, provider: nil
        ))
        XCTAssertEqual(model.overlayState.segments.count, 2)

        model.overlayState.microphoneMode = .transcriptionAndTranslation
        await model.handleTranscript(.segment(microphone))
        let microphoneUpdate = await updates.next()
        XCTAssertEqual(microphoneUpdate, .translated(
            segmentID: microphone.id, text: microphone.sourceText, isFinal: true, provider: nil
        ))
    }

    @MainActor
    func testOverlayKeepsSessionHistoryBeyondTheConfiguredLineCount() async {
        let suiteName = "OSTTests.overlay-history.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = PreferencesStore(userDefaults: defaults)
        preferences.overlayLineCount = 2
        preferences.targetLanguage = .english
        let model = AppModel(preferences: preferences)

        for index in 0..<20 {
            await model.handleTranscript(.segment(TranscriptSegment(
                startTime: .seconds(index), language: .english,
                sourceText: "Sentence \(index).", translatedText: "Translation \(index).", isFinal: true
            )))
        }
        XCTAssertEqual(model.overlayState.segments.count, 20)
        XCTAssertEqual(model.overlayState.segments.first?.sourceText, "Sentence 0.")
        XCTAssertEqual(model.overlayState.segments.first?.translatedText, "Translation 0.")
    }

    @MainActor
    func testLateLabelsSeparateRowsWithoutReplacingTranslationOrPreview() {
        let state = OverlayState()
        let first = TranscriptSegment(startTime: .zero, language: .english, sourceText: "Hello",
                                      translatedText: "First", isFinal: true)
        let second = TranscriptSegment(startTime: .seconds(1), language: .english, sourceText: "Hi",
                                       translatedText: "Second", isFinal: true)
        let preview = TranscriptSegment(startTime: .seconds(2), language: .english, sourceText: "Next", isFinal: false)
        state.segments = [first, second, preview]
        XCTAssertEqual(state.groupedSegments.count, 2)
        state.segments[1].speakerNumber = 2
        state.segments[0].speakerNumber = 1
        XCTAssertEqual(state.groupedSegments.map(\.id), [first.id, second.id, preview.id])
        XCTAssertEqual(state.groupedSegments.map(\.translatedText), ["First", "Second", nil])
        XCTAssertEqual(state.groupedSegments.map(\.speakerNumber), [1, 2, nil])
    }

    @MainActor
    func testOverlayGroupingTracksPreviewAndConfirmedTranslationChanges() {
        let state = OverlayState()
        let first = TranscriptSegment(startTime: .zero, language: .english, sourceText: "First", isFinal: true)
        let second = TranscriptSegment(startTime: .seconds(1), language: .english, sourceText: "sentence.", isFinal: true)
        var preview = TranscriptSegment(startTime: .seconds(2), language: .english, sourceText: "Next", isFinal: false)
        state.segments = [first, second, preview]
        XCTAssertEqual(state.groupedSegments.map(\.sourceText), ["First sentence.", "Next"])

        preview.sourceText = "Next sentence"
        state.segments[2] = preview
        XCTAssertEqual(state.groupedSegments, DisplaySegmentGrouper.group(state.segments))

        state.segments[1].translatedText = "번역"
        XCTAssertEqual(state.groupedSegments.first?.translatedText, "번역")

        state.segments.removeFirst()
        XCTAssertEqual(state.groupedSegments, DisplaySegmentGrouper.group(state.segments))

        state.clear()
        XCTAssertTrue(state.groupedSegments.isEmpty)
    }

    @MainActor
    func testOverlayGroupingMatchesFullHistoryAfterEditsAndEviction() {
        let state = OverlayState()
        for index in 0..<24 {
            state.segments.append(TranscriptSegment(
                startTime: .seconds(index), language: .english,
                sourceText: index.isMultiple(of: 3) ? "End." : "More", isFinal: true
            ))
            XCTAssertEqual(state.groupedSegments, DisplaySegmentGrouper.group(state.segments))
            state.segments[index].translatedText = "Translation \(index)"
            XCTAssertEqual(state.groupedSegments, DisplaySegmentGrouper.group(state.segments))
        }
        state.segments[21].sourceText = "Continued"
        XCTAssertEqual(state.groupedSegments, DisplaySegmentGrouper.group(state.segments))
        state.segments[2].sourceText = "Earlier correction."
        XCTAssertEqual(state.groupedSegments, DisplaySegmentGrouper.group(state.segments))
        state.segments.removeFirst()
        XCTAssertEqual(state.groupedSegments, DisplaySegmentGrouper.group(state.segments))
    }

    @MainActor
    func testScrollingHistoryPausesAndResumesFollowingNewResults() async throws {
        func segment(_ index: Int) -> TranscriptSegment {
            TranscriptSegment(
                startTime: .seconds(index), language: .english,
                sourceText: "Source \(index).", translatedText: "Translation \(index).", isFinal: true
            )
        }
        let suiteName = "OSTTests.overlay-scroll.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = PreferencesStore(userDefaults: defaults)
        for kind in [OverlayPanelKind.source, .translation] {
            let state = OverlayState()
            state.segments = (0..<64).map(segment)
            let host = NSHostingView(rootView: OverlayContentView(kind: kind, state: state, preferences: preferences))
            let panel = SubtitlePanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 300),
                                      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            defer { panel.close() }
            panel.contentView = host
            panel.orderFront(nil)
            try await Task.sleep(for: .milliseconds(200))
            let hit = try XCTUnwrap(host.hitTest(NSPoint(x: host.bounds.midX, y: host.bounds.midY)))
            let scroll = try XCTUnwrap(hit.enclosingScrollView)
            let document = try XCTUnwrap(scroll.documentView)

            func scrollWheel(by delta: Int32) throws {
                let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                                  wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0))
                hit.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: event)))
            }
            XCTAssertEqual(scroll.documentVisibleRect.maxY, document.bounds.maxY, accuracy: 1)
            try scrollWheel(by: 400)
            try await Task.sleep(for: .milliseconds(200))
            let readingPosition = scroll.documentVisibleRect.minY
            XCTAssertLessThan(scroll.documentVisibleRect.maxY, document.bounds.maxY - 100)
            let correction = String(repeating: "A longer corrected sentence. ", count: 8)
            state.segments[63].sourceText = correction
            state.segments[63].translatedText = correction
            state.segments.append(segment(64))
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(scroll.documentVisibleRect.minY, readingPosition, accuracy: 1)

            try scrollWheel(by: -4000)
            try await Task.sleep(for: .milliseconds(200))
            state.segments.append(segment(65))
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(scroll.documentVisibleRect.maxY, document.bounds.maxY, accuracy: 1)

            // A one-point wheel adjustment still counts as being at the bottom.
            try scrollWheel(by: 1)
            try await Task.sleep(for: .milliseconds(100))
            state.segments.append(segment(66))
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(scroll.documentVisibleRect.maxY, document.bounds.maxY, accuracy: 1)

            // An earlier correction or late translation can reflow the history
            // while the last visible subtitle stays exactly the same.
            try scrollWheel(by: 1)
            try await Task.sleep(for: .milliseconds(100))
            let originalHeight = document.bounds.height
            state.segments[65].sourceText = correction
            state.segments[65].translatedText = correction
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertGreaterThan(document.bounds.height, originalHeight)
            XCTAssertEqual(scroll.documentVisibleRect.maxY, document.bounds.maxY, accuracy: 1)
        }
    }

    @MainActor
    func testRollingTranslationHistoryKeepsTheLatestRowsVisible() async throws {
        let state = OverlayState()
        state.isListening = true
        let suiteName = "OSTTests.rolling.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = PreferencesStore(userDefaults: defaults)
        preferences.translationColor = RGBAColor(red: 0, green: 1, blue: 0)
        preferences.previewColor = RGBAColor(red: 0, green: 0, blue: 1)
        let preview = TranscriptSegment(startTime: .seconds(2_000), language: .english,
                                        sourceText: "Live", translatedText: "Live preview", isFinal: false)
        let host = NSHostingView(rootView: OverlayContentView(kind: .translation, state: state, preferences: preferences))
        let panel = SubtitlePanel(contentRect: NSRect(x: 0, y: 0, width: 540, height: 188),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.contentView = host
        panel.orderFront(nil)
        func segment(_ index: Int) -> TranscriptSegment {
            let repeats = (index * 4 % 13) + 1
            return TranscriptSegment(startTime: .seconds(index), language: .english,
                                     sourceText: "Source \(index).",
                                     translatedText: "\(index). " + String(repeating: "the last words ", count: repeats),
                                     isFinal: true)
        }
        // The scroll offset can report the bottom even when no text was drawn.
        // Only the latest confirmed row is opaque green. The preview is blue.
        func hasLatestTranslation() throws -> Bool {
            host.displayIfNeeded()
            panel.displayIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 4) {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) {
                    if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                       color.greenComponent > 0.9, color.redComponent < 0.2, color.alphaComponent > 0.9 {
                        return true
                    }
                }
            }
            return false
        }
        for limit in [20, 1_000] {
            var history = (0..<limit).map(segment)
            state.segments = history + [preview]
            try await Task.sleep(for: .milliseconds(150))
            let point = NSPoint(x: host.bounds.midX, y: host.bounds.midY)
            let scroll = try XCTUnwrap(host.hitTest(point)?.enclosingScrollView)
            let document = try XCTUnwrap(scroll.documentView)
            for index in limit..<(limit + 45) {
                history.removeFirst()
                history.append(segment(index))
                state.segments = history + [preview]
                try await Task.sleep(for: .milliseconds(30))
                host.layoutSubtreeIfNeeded()
                XCTAssertGreaterThan(document.bounds.height, CGFloat(limit) * 30)
                XCTAssertEqual(scroll.documentVisibleRect.maxY, document.bounds.maxY, accuracy: 1)
                // Sample both the shortest and the longest wrapped rows.
                if index % 13 == 0 || index % 13 == 3 {
                    XCTAssertTrue(try hasLatestTranslation(), "Missing latest translation at \(index)")
                }
            }
        }
    }

    @MainActor
    func testMicrophoneHistoryAndSimultaneousPreviewsRenderInTheirOwnColor() async throws {
        let suiteName = "OSTTests.microphone-render.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = PreferencesStore(userDefaults: defaults)
        preferences.microphoneMode = .transcriptionAndTranslation
        preferences.microphoneColor = RGBAColor(red: 1, green: 0, blue: 1)
        preferences.sourceColor = .white
        preferences.translationColor = .white
        preferences.previewColor = .white
        let state = OverlayState()
        state.isListening = true
        state.segments = AudioSource.allCases.flatMap { source in
            [true, false].map { isFinal in
                TranscriptSegment(
                    startTime: .zero,
                    language: .english,
                    sourceText: "\(source.rawValue) \(isFinal ? "confirmed transcript" : "live transcript")",
                    translatedText: "\(source.rawValue) \(isFinal ? "confirmed translation" : "live translation")",
                    isFinal: isFinal,
                    audioSource: source
                )
            }
        }
        for kind in [OverlayPanelKind.combined, .source, .translation] {
            let host = NSHostingView(rootView: OverlayContentView(
                kind: kind, state: state, preferences: preferences, isSettingsPreview: true
            ).frame(width: 720, height: 500))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 720, height: 500),
                styleMask: .borderless, backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.contentView = host
            window.orderFront(nil)
            try await Task.sleep(for: .milliseconds(100))
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let image = NSImage(size: host.bounds.size)
            image.addRepresentation(bitmap)
            var coloredPixels = 0
            var systemPixels = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                          color.alphaComponent > 0.5 else { continue }
                    if color.redComponent > 0.5, color.greenComponent < 0.2, color.blueComponent > 0.5 {
                        coloredPixels += 1
                    }
                    if color.redComponent > 0.5, color.greenComponent > 0.5, color.blueComponent > 0.5 {
                        systemPixels += 1
                    }
                }
            }
            XCTAssertGreaterThan(coloredPixels, 100)
            XCTAssertGreaterThan(systemPixels, 100)
            let attachment = XCTAttachment(image: image)
            attachment.name = "Microphone \(kind)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    @MainActor
    func testFirstLaunchOverlayIsUnlockedAndSavedChoicePersists() {
        let suiteName = "OSTTests.first-launch-overlay.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let firstLaunch = PreferencesStore(userDefaults: defaults)
        XCTAssertFalse(firstLaunch.overlayLocked)
        firstLaunch.overlayLocked = true

        let restored = PreferencesStore(userDefaults: defaults)
        XCTAssertTrue(restored.overlayLocked)
    }

    @MainActor
    func testSubtitleDisplayModePersists() {
        let suiteName = "OSTTests.subtitle-display.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = PreferencesStore(userDefaults: defaults)
        XCTAssertEqual(preferences.subtitleDisplayMode, .both)

        for mode in SubtitleDisplayMode.allCases {
            preferences.subtitleDisplayMode = mode
            XCTAssertEqual(PreferencesStore(userDefaults: defaults).subtitleDisplayMode, mode)
        }
    }

    @MainActor
    func testTranscriptionVocabularyPersistsAcrossProviderChangesAndCanBeCleared() {
        let suiteName = "OSTTests.vocabulary.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = PreferencesStore(userDefaults: defaults)
        XCTAssertEqual(preferences.transcriptionVocabulary, "")
        preferences.transcriptionVocabulary = "PyTorch\n파이토치\n"
        preferences.selectTranscriptionProvider(.qwen3ASR)
        preferences.selectTranscriptionProvider(.appleSpeech)

        let restored = PreferencesStore(userDefaults: defaults)
        XCTAssertEqual(restored.transcriptionVocabulary, "PyTorch\n파이토치\n")
        restored.transcriptionVocabulary = String(repeating: "가", count: 4_001)
        XCTAssertEqual(PreferencesStore(userDefaults: defaults).transcriptionVocabulary.count, 4_000)
        restored.transcriptionVocabulary = ""
        XCTAssertEqual(PreferencesStore(userDefaults: defaults).transcriptionVocabulary, "")
    }

    @MainActor
    func testSubtitleDisplayModeUpdatesVisiblePanels() {
        let suiteName = "OSTTests.subtitle-panels.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = PreferencesStore(userDefaults: defaults)
        let existingWindows = Set(NSApp.windows.map(ObjectIdentifier.init))
        let coordinator = OverlayCoordinator(
            state: OverlayState(),
            preferences: preferences,
            translationPackCoordinator: TranslationPackCoordinator()
        )
        defer { coordinator.hide() }

        for layout in OverlayLayout.allCases {
            preferences.overlayLayout = layout
            for mode in SubtitleDisplayMode.allCases + [.both] {
                preferences.subtitleDisplayMode = mode
                coordinator.applyPreferences()
                let visibleTitles = Set(NSApp.windows.filter {
                    !existingWindows.contains(ObjectIdentifier($0)) && $0.isVisible
                }.map(\.title))
                var expected: Set<String> = []
                if layout == .combined {
                    expected.insert("OST Subtitles")
                } else {
                    if mode != .translationOnly { expected.insert("OST Transcript") }
                    if mode != .sourceOnly { expected.insert("OST Translation") }
                }
                XCTAssertEqual(visibleTitles, expected, "\(layout.rawValue), \(mode.rawValue)")
            }
        }
    }

    @MainActor
    func testSavedAutomaticInputIsRepairedWhenAppleSpeechIsSelected() throws {
        let suiteName = "OSTTests.apple-speech-input.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let snapshot = PreferencesSnapshot(
            sourceMode: .automatic,
            transcriptionProvider: .appleSpeech
        )
        defaults.set(try JSONEncoder().encode(snapshot), forKey: "OST.preferences.v1")

        let restored = PreferencesStore(userDefaults: defaults)

        guard case .fixed = restored.sourceMode else {
            return XCTFail("Apple Speech must not retain the unsupported automatic input mode")
        }
        XCTAssertEqual(restored.transcriptionProvider, .appleSpeech)

        restored.sourceMode = .automatic
        restored.selectTranscriptionProvider(.appleSpeech)
        guard case .fixed = restored.sourceMode else {
            return XCTFail("Selecting Apple Speech must repair automatic input immediately")
        }
    }

    func testAppleTranslationDisclosureIsLocalized() {
        let key = "When Apple Translation is used, macOS may send Apple non-content technical information such as the app identifier and selected language pair. Your audio, transcript, and translation text are not included."
        XCTAssertEqual(AppCopy.text(key, language: .english), key)
        XCTAssertNotEqual(AppCopy.text(key, language: .chinese), key)
        XCTAssertNotEqual(AppCopy.text(key, language: .japanese), key)
        XCTAssertNotEqual(AppCopy.text(key, language: .korean), key)
    }

    func testOverlayWindowPreviewCopyIsLocalized() {
        let keys = [
            "Overlay window preview",
            "Transcript window",
            "Translation window",
            "The current transcription preview appears here.",
            "This example follows the selected window arrangement, confirmed line count, alignment, text styles, background color, and opacity.",
        ]
        for key in keys {
            XCTAssertNotEqual(AppCopy.text(key, language: .chinese), key)
            XCTAssertNotEqual(AppCopy.text(key, language: .japanese), key)
            XCTAssertNotEqual(AppCopy.text(key, language: .korean), key)
        }
    }

    @MainActor
    func testOverlayWindowPreviewRendersCombinedAndSplitLayouts() {
        let suiteName = "OSTTests.overlay-preview.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = PreferencesStore(userDefaults: defaults)

        for layout in [OverlayLayout.combined, .split] {
            preferences.overlayLayout = layout
            preferences.overlayLineCount = layout == .combined ? 3 : 10
            for mode in SubtitleDisplayMode.allCases {
                preferences.subtitleDisplayMode = mode
                let renderer = ImageRenderer(content:
                    OverlaySettingsPreview(preferences: preferences)
                        .frame(width: 580)
                        .padding(16)
                )
                renderer.scale = 1
                XCTAssertNotNil(renderer.nsImage, "Could not render \(layout.rawValue), \(mode.rawValue) preview")
            }
        }
    }

    func testMemoryPressureStatusCopyIsLocalized() {
        let key = "Memory pressure — using Apple Translation"
        XCTAssertNotEqual(AppCopy.text(key, language: .chinese), key)
        XCTAssertNotEqual(AppCopy.text(key, language: .japanese), key)
        XCTAssertNotEqual(AppCopy.text(key, language: .korean), key)
    }

    func testAllLiteralAppCopyKeysAreLocalized() throws {
        let projectRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let sourceRoot = projectRoot.appendingPathComponent("Sources/OSTApp", isDirectory: true)
        let files = FileManager.default.enumerator(
            at: sourceRoot,
            includingPropertiesForKeys: nil
        )
        let pattern = try NSRegularExpression(
            pattern: #"\b(?:(?:t|text)\(|errorByModelID\[[^\]]+\]\s*=\s*)"((?:\\.|[^"\\])*)""#
        )
        var keys: Set<String> = []

        while let file = files?.nextObject() as? URL {
            guard file.pathExtension == "swift" else { continue }
            let source = try String(contentsOf: file, encoding: .utf8)
            let range = NSRange(source.startIndex..<source.endIndex, in: source)
            for match in pattern.matches(in: source, range: range) {
                guard let captureRange = Range(match.range(at: 1), in: source) else { continue }
                let escaped = String(source[captureRange])
                guard !escaped.contains(#"\("#) else { continue }
                let jsonString = "\"" + escaped + "\""
                keys.insert(try JSONDecoder().decode(String.self, from: Data(jsonString.utf8)))
            }
        }

        XCTAssertGreaterThan(keys.count, 100, "Localization source scan did not find the expected UI copy")
        for language in [AppDisplayLanguage.chinese, .japanese, .korean] {
            for key in keys.sorted() {
                XCTAssertNotEqual(
                    AppCopy.text(key, language: language),
                    key,
                    "Missing \(language.rawValue) translation for: \(key)"
                )
            }
        }
    }

    @MainActor
    func testSettingsRequestOpensVisibleWindow() async throws {
        let model = AppModel()
        model.openSettings(tab: .overlay)

        var settingsWindow: NSWindow?
        for _ in 0..<40 {
            settingsWindow = NSApp.windows.first {
                $0.identifier?.rawValue == "com_apple_SwiftUI_Settings_window"
            }
            if settingsWindow?.isVisible == true {
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }

        XCTAssertEqual(model.selectedSettingsTab, .overlay)
        XCTAssertNotNil(settingsWindow)
        XCTAssertTrue(settingsWindow?.isVisible == true)
        settingsWindow?.orderOut(nil)
    }

    @MainActor
    func testRepeatedTranslationPackRequestsKeepTheActiveConfiguration() async {
        let coordinator = TranslationPackCoordinator()
        let system = UUID()
        let microphone = UUID()
        var delivered: Set<UUID> = []
        coordinator.request(source: .english, target: .korean, segmentID: system) { delivered = $0 }
        let first = coordinator.configuration

        coordinator.request(source: .english, target: .korean, segmentID: microphone) { delivered = $0 }
        coordinator.request(source: .english, target: .korean, segmentID: system) { delivered = $0 }

        XCTAssertEqual(coordinator.configuration, first)
        await coordinator.prepare {}
        XCTAssertEqual(delivered, [system, microphone])
        XCTAssertNil(coordinator.configuration)
    }

    @MainActor
    func testMixedLanguagesPrepareEachPackOnceAndRetryInOrder() async {
        let coordinator = TranslationPackCoordinator()
        let first = UUID(), second = UUID(), third = UUID()
        var delivered: [Set<UUID>] = []
        coordinator.request(source: .english, target: .korean, segmentID: first) { delivered.append($0) }
        let english = coordinator.configuration
        await coordinator.prepare {
            coordinator.request(source: .chineseSimplified, target: .korean, segmentID: second) { delivered.append($0) }
            coordinator.request(source: .english, target: .korean, segmentID: third) { delivered.append($0) }
            XCTAssertEqual(coordinator.configuration, english)
        }
        XCTAssertEqual(delivered, [[first, third]])
        XCTAssertNotNil(coordinator.configuration)
        XCTAssertNotEqual(coordinator.configuration, english)
        await coordinator.prepare {}
        XCTAssertEqual(delivered, [[first, third], [second]])
        XCTAssertNil(coordinator.configuration)
    }

    @MainActor
    func testFailedPackDoesNotBlockNextLanguage() async {
        let coordinator = TranslationPackCoordinator()
        let second = UUID()
        var delivered = Set<UUID>()
        coordinator.request(source: .english, target: .korean, segmentID: UUID()) { _ in XCTFail() }
        coordinator.request(source: .chineseTraditional, target: .korean, segmentID: second) { delivered = $0 }
        await coordinator.prepare { throw CocoaError(.fileReadUnknown) }
        XCTAssertNotNil(coordinator.configuration)
        await coordinator.prepare {}
        XCTAssertEqual(delivered, [second])
        XCTAssertNil(coordinator.configuration)
    }

    @MainActor
    func testChangingTranslationPackDuringPreparationDiscardsOldRequests() async {
        let coordinator = TranslationPackCoordinator()
        let replacement = UUID()
        var delivered: Set<UUID> = []
        coordinator.request(source: .english, target: .korean, segmentID: UUID()) { _ in XCTFail() }
        await coordinator.prepare {
            coordinator.request(source: .english, target: .japanese, segmentID: replacement) { delivered = $0 }
        }
        XCTAssertTrue(delivered.isEmpty)
        await coordinator.prepare {}
        XCTAssertEqual(delivered, [replacement])
    }

    @MainActor
    func testCancelledTranslationPackDoesNotReplayPendingSegments() async {
        let coordinator = TranslationPackCoordinator()
        coordinator.request(source: .english, target: .korean, segmentID: UUID()) { _ in XCTFail() }
        coordinator.request(source: .chineseSimplified, target: .korean, segmentID: UUID()) { _ in XCTFail() }
        await coordinator.prepare { coordinator.cancel() }
        XCTAssertNil(coordinator.configuration)
    }

    @MainActor
    func testTranslationRetryUsesCurrentTextAndSkipsRetractedPreviews() async throws {
        let suite = "OSTTests.translation-retry.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = PreferencesStore(userDefaults: defaults)
        preferences.targetLanguage = .english
        let scheduler = TranslationScheduler()
        let model = AppModel(preferences: preferences, translationScheduler: scheduler)
        let current = TranscriptSegment(
            startTime: .zero, language: .english, sourceText: "Corrected.", isFinal: true
        )
        let retracted = UUID()
        model.overlayState.segments = [current]
        await model.retryTranslations([current.id], source: .english, target: .korean)
        await model.retryTranslations([current.id, retracted], source: .english, target: .english)
        await scheduler.finish()
        var results = [TranslationUpdate]()
        for await result in scheduler.updates { results.append(result) }
        XCTAssertEqual(results, [
            .translated(segmentID: current.id, text: current.sourceText, isFinal: true, provider: nil)
        ])
        XCTAssertEqual(model.overlayState.segments, [current])
    }
}
