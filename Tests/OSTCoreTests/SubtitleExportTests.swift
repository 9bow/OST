import Foundation
import OSTCore
import Testing

@Test func subtitleExportKeepsPairsInOrderAndSkipsLiveText() throws {
    var first = TranscriptSegment(startTime: .zero, language: .english, sourceText: " Hello ",
                                  translatedText: "안녕", isFinal: true, audioSource: .microphone)
    first.speakerNumber = 2
    let segments = [
        first,
        TranscriptSegment(startTime: .seconds(1), language: .english, sourceText: "Pending", isFinal: true),
        TranscriptSegment(startTime: .seconds(2), language: .korean, sourceText: "반복",
                          translatedText: "반복", isFinal: true),
        TranscriptSegment(startTime: .seconds(3), language: .english, sourceText: "Live",
                          translatedText: "미리보기", isFinal: false)
    ]
    #expect(SubtitleExport(segments, mode: .both)?.text ==
        "[Microphone] [Speaker 2] Hello\n안녕\n\nPending\n\n반복\n")
    #expect(SubtitleExport(segments, mode: .sourceOnly)?.text ==
        "[Microphone] [Speaker 2] Hello\nPending\n반복\n")
    #expect(SubtitleExport(segments, mode: .translationOnly)?.text ==
        "[Microphone] [Speaker 2] 안녕\n반복\n")
}

@Test func subtitleExportRequiresNonemptyConfirmedTextInTheSelectedTrack() {
    let blank = TranscriptSegment(startTime: .zero, language: .english, sourceText: " \n",
                                  translatedText: "\t", isFinal: true)
    let live = TranscriptSegment(startTime: .zero, language: .english, sourceText: "Live", isFinal: false)
    for mode in SubtitleDisplayMode.allCases {
        #expect(SubtitleExport([], mode: mode) == nil)
        #expect(SubtitleExport([blank, live], mode: mode) == nil)
    }
}

@Test func exportWaitsForFinalTranslationEvenIfItsPreviewIsStillDisplayed() async throws {
    let store = SegmentStore()
    var speech = TranscriptSegment(startTime: .zero, language: .english, sourceText: "Some", isFinal: false)
    await store.merge(.segment(speech))
    _ = await store.applyTranslation(segmentID: speech.id, text: "일부", isFinal: false)
    speech.sourceText = "Something"
    await store.merge(.segment(speech))
    speech.isFinal = true
    let waiting = await store.merge(.segment(speech))
    #expect(SubtitleExport(waiting, mode: .translationOnly) == nil)
    let snapshot = try #require(SubtitleExport(waiting, mode: .both))
    let final = await store.applyTranslation(segmentID: speech.id, text: "무언가", isFinal: true)
    #expect(SubtitleExport(final, mode: .translationOnly)?.text == "무언가\n")
    #expect(snapshot.text == "Something\n")
}

@Test func savingSubtitlesDoesNotReplaceActiveSessionFiles() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let writer = SessionLogWriter()
    let urls = try await writer.start(directory: directory)
    let segment = TranscriptSegment(startTime: .zero, language: .english, sourceText: "Hi",
                                    translatedText: "안녕하세요", isFinal: true)
    let snapshot = try #require(SubtitleExport([segment], mode: .both))
    try await writer.recordTranscript(id: segment.id, text: segment.sourceText)
    for url in [urls.transcript, urls.translation] {
        await #expect(throws: CocoaError.self) { try await writer.saveSnapshot(snapshot.text, to: url) }
    }
    let destination = directory.appending(path: "subtitles.txt")
    try await writer.saveSnapshot(snapshot.text, to: destination)
    try await writer.recordTranslation(id: segment.id, text: "안녕하세요")
    await writer.finish()
    #expect(try String(contentsOf: urls.transcript, encoding: .utf8) == "Hi\n")
    #expect(try String(contentsOf: urls.translation, encoding: .utf8) == "안녕하세요\n")
    #expect(try String(contentsOf: destination, encoding: .utf8) == "Hi\n안녕하세요\n")
    await #expect(throws: CocoaError.self) { try await writer.saveSnapshot(snapshot.text, to: directory) }
}
