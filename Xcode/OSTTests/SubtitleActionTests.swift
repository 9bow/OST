import OSTCore
@testable import OST
import SwiftUI
import XCTest

@MainActor
final class SubtitleActionTests: XCTestCase {
    private func makeModel(writer: SessionLogWriter = SessionLogWriter()) -> AppModel {
        let suite = "OSTTests.subtitle-actions.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let preferences = PreferencesStore(userDefaults: defaults)
        preferences.targetLanguage = .english
        preferences.appDisplayLanguage = .korean
        return AppModel(preferences: preferences, sessionLogWriter: writer)
    }

    func testMenuReflectsAvailableTracksAndClearAction() async throws {
        let model = makeModel()
        let menu = NSHostingMenu(rootView: MenuBarView(model: model))
        func checkMenu(clear: Bool, transcript: Bool, translation: Bool) throws {
            menu.update()
            XCTAssertNotNil(menu.item(withTitle: "오버레이 위치와 크기 초기화"))
            XCTAssertEqual(menu.item(withTitle: "자막 지우기...")?.isEnabled, clear, "Clear action")
            let save = try XCTUnwrap(menu.item(withTitle: "자막을 파일로 저장"))
            XCTAssertEqual(save.isEnabled, transcript || translation, "Save action with transcript=\(transcript)")
            if transcript || translation {
                let tracks = try XCTUnwrap(save.submenu)
                tracks.update()
                XCTAssertEqual(tracks.item(withTitle: "원문과 번역문...")?.isEnabled, true)
                XCTAssertEqual(tracks.item(withTitle: "원문만...")?.isEnabled, transcript)
                XCTAssertEqual(tracks.item(withTitle: "번역문만...")?.isEnabled, translation)
            }
        }

        try checkMenu(clear: false, transcript: false, translation: false)
        var speech = TranscriptSegment(startTime: .zero, language: .english, sourceText: "Hello", isFinal: false)
        await model.handleTranscript(.segment(speech))
        try checkMenu(clear: true, transcript: false, translation: false)
        speech.isFinal = true
        await model.handleTranscript(.segment(speech))
        try checkMenu(clear: true, transcript: true, translation: false)
        speech.translatedText = "안녕"
        await model.handleTranscript(.segment(speech))
        try checkMenu(clear: true, transcript: true, translation: true)
        model.overlayState.clearSubtitles()
        await Task.yield()
        try checkMenu(clear: false, transcript: false, translation: false)
    }

    func testResetFromMenuRestoresHiddenLockedSplitPanelsInPlace() throws {
        let defaults = UserDefaults.standard
        let keys = ["OSTSourceOverlay", "OSTTranslationOverlay", "OSTCombinedOverlay"].flatMap {
            ["NSWindow Frame \($0)", "\($0).sizing.v3"]
        }
        let original = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, original) { defaults.set(value, forKey: key) }
        }
        let model = makeModel()
        let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
        model.preferences.overlayLayout = .split
        let panels = NSApp.windows.compactMap { $0 as? SubtitlePanel }.filter {
            !existing.contains(ObjectIdentifier($0)) && $0.isVisible
        }
        defer {
            if model.overlayVisible { model.toggleOverlayVisibility() }
            for panel in panels { panel.setFrameAutosaveName("") }
        }
        XCTAssertEqual(panels.count, 2)
        for panel in panels {
            panel.setFrame(NSRect(x: 30, y: 100, width: 400, height: 300), display: false)
        }
        model.toggleOverlayLock()
        model.toggleOverlayVisibility()
        let menu = NSHostingMenu(rootView: MenuBarView(model: model))
        menu.update()
        let index = try XCTUnwrap(menu.items.firstIndex { $0.title == "오버레이 위치와 크기 초기화" })
        menu.performActionForItem(at: index)
        XCTAssertFalse(model.overlayVisible)
        XCTAssertTrue(panels.allSatisfy { !$0.isVisible })
        model.toggleOverlayVisibility()
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        for panel in panels {
            XCTAssertTrue(panel.isVisible)
            XCTAssertTrue(panel.ignoresMouseEvents)
            XCTAssertEqual(panel.frame.midX, screen.midX, accuracy: 1)
            XCTAssertEqual(panel.frame.width, min(720, screen.width * 0.9), accuracy: 1)
            XCTAssertEqual(panel.frame.height, panel.minSize.height, accuracy: 1)
            XCTAssertTrue(screen.contains(panel.frame))
        }
    }

    func testTranslationMenuPresentsSavePanelAndRecoversAfterCancellation() async throws {
        let model = makeModel()
        model.overlayState.segments = [TranscriptSegment(
            startTime: .zero, language: .english, sourceText: "Test", translatedText: "시험", isFinal: true
        )]
        let menu = NSHostingMenu(rootView: MenuBarView(model: model))
        menu.update()
        let tracks = try XCTUnwrap(menu.item(withTitle: "자막을 파일로 저장")?.submenu)
        tracks.update()
        let index = try XCTUnwrap(tracks.items.firstIndex { $0.title == "번역문만..." })
        tracks.performActionForItem(at: index)
        var presented: NSSavePanel?
        for _ in 0..<100 {
            presented = NSApp.windows.compactMap { $0 as? NSSavePanel }.first { $0.isVisible && $0.title == "번역문만" }
            if presented != nil { break }
            try await Task.sleep(for: .milliseconds(30))
        }
        let panel = try XCTUnwrap(presented)
        XCTAssertTrue(model.isSavingSubtitles)
        XCTAssertTrue(panel.nameFieldStringValue.hasSuffix("-subtitles.txt"))
        panel.cancel(nil)
        // SwiftUI rebuilds the submenu on the next update after cancellation.
        for _ in 0..<100 {
            menu.update()
            if !model.isSavingSubtitles, menu.item(withTitle: "자막을 파일로 저장")?.submenu != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(model.isSavingSubtitles)
        XCTAssertNotNil(menu.item(withTitle: "자막을 파일로 저장")?.submenu)
        XCTAssertTrue(model.subtitleAvailability.hasTranslation)
    }

    func testClearKeepsCaptureAndSuppressesLateCorrectionsUntilANewUtterance() async throws {
        let model = makeModel()
        let state = model.overlayState
        state.isListening = true
        state.microphoneMode = .transcription
        var first = TranscriptSegment(startTime: .zero, language: .english, sourceText: "First", isFinal: true)
        var live = TranscriptSegment(startTime: .zero, language: .english, sourceText: "Live",
                                     isFinal: false, audioSource: .microphone)
        await model.handleTranscript(.segment(first))
        await model.handleTranscript(.segment(live))
        state.clearSubtitles()
        XCTAssertTrue(state.isListening)
        XCTAssertEqual(state.microphoneMode, .transcription)
        XCTAssertNil(state.detectedLanguage)
        first.sourceText = "First."
        first.translatedText = "첫째"
        live.isFinal = true
        await model.handleTranscript(.segment(first))
        await model.handleTranscript(.segment(live))
        XCTAssertTrue(state.visibleSegments.isEmpty)
        XCTAssertTrue(state.groupedSegments.isEmpty)
        XCTAssertNil(state.detectedLanguage)
        XCTAssertEqual(state.segments, [first, live])
        try await model.saveSubtitles(.both) { XCTFail("Empty history must not prompt"); return nil }
        let next = TranscriptSegment(startTime: .seconds(1), language: .english, sourceText: "Next", isFinal: true)
        await model.handleTranscript(.segment(next))
        XCTAssertEqual(state.groupedSegments, [next])
        XCTAssertEqual(state.detectedLanguage, .english)
        state.clear()
        state.segments = [first]
        XCTAssertEqual(state.visibleSegments, [first])
    }

    func testCancellingStartupKeepsPreviousSubtitlesAvailableToSave() async {
        let model = makeModel()
        model.toggleOverlayVisibility()
        let previous = TranscriptSegment(startTime: .zero, language: .english, sourceText: "Previous",
                                         translatedText: "이전", isFinal: true)
        model.overlayState.segments = [previous]
        // Queue stop on the main actor before startup can request audio.
        let stop = Task { await model.stop() }
        await model.start()
        await stop.value
        XCTAssertEqual(model.captureState, .idle)
        XCTAssertEqual(model.overlayState.visibleSegments, [previous])
        XCTAssertTrue(model.subtitleAvailability.hasTranslation)
    }

    func testSessionFilesContinueAfterClearAndStopWhenDisabled() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = SessionLogWriter()
        let files = try await writer.start(directory: directory)
        let model = makeModel(writer: writer)
        model.toggleOverlayVisibility()
        model.preferences.sessionLoggingEnabled = true
        await model.activate()
        for index in 1...2 {
            await model.handleTranscript(.segment(TranscriptSegment(
                startTime: .seconds(index), language: .english, sourceText: "Line \(index)", isFinal: true
            )))
            if index == 1 { model.overlayState.clearSubtitles() }
        }
        let expected = "Line 1\nLine 2\n"
        for _ in 0..<100 {
            if try String(contentsOf: files.translation, encoding: .utf8) == expected { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        await model.setSessionLoggingEnabled(false)
        XCTAssertFalse(model.preferences.sessionLoggingEnabled)
        await model.handleTranscript(.segment(TranscriptSegment(
            startTime: .seconds(3), language: .english, sourceText: "Line 3", isFinal: true
        )))
        XCTAssertEqual(model.overlayState.visibleSegments.map(\.sourceText), ["Line 2", "Line 3"])
        for url in [files.transcript, files.translation] {
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), expected)
        }
    }

    func testSaveUsesSnapshotAtMenuSelectionAndRecoversFromCancelOrFailure() async throws {
        let model = makeModel()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "export.txt")
        let segment = TranscriptSegment(startTime: .zero, language: .english, sourceText: "Test",
                                        translatedText: "시험", isFinal: true)
        await model.handleTranscript(.segment(segment))
        try await model.saveSubtitles(.both) { nil }
        XCTAssertFalse(model.isSavingSubtitles)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        do {
            try await model.saveSubtitles(.both) { directory }
            XCTFail("Cannot replace a directory")
        } catch is CocoaError {}
        XCTAssertFalse(model.isSavingSubtitles)
        try await model.saveSubtitles(.translationOnly) {
            XCTAssertTrue(model.isSavingSubtitles)
            model.overlayState.clearSubtitles()
            return file
        }
        XCTAssertFalse(model.isSavingSubtitles)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "시험\n")
        XCTAssertFalse(model.preferences.sessionLoggingEnabled)
        XCTAssertNil(model.preferences.sessionLogDirectoryBookmark)
    }
}
