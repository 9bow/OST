import Foundation
@testable import OSTCore
import Testing

private let twoSeconds = [Float](repeating: 0, count: 32_000)

private func window(_ start: Int, _ speaker: Int, _ source: AudioSource = .systemAudio) -> SpeakerWindow {
    var result = SpeakerWindow(source: source, chunk: PCMChunk(samples: twoSeconds, startTime: .seconds(start)))
    result.add(speaker: speaker, from: 0, to: 2.08)
    return result
}

private func sentence(_ start: Int, _ end: Int, _ source: AudioSource = .systemAudio) -> TranscriptSegment {
    TranscriptSegment(startTime: .seconds(start), endTime: .seconds(end), language: .english,
                      sourceText: "Hello", isFinal: true, audioSource: source)
}

@Test func speakerPreferencesAreOptInAndIndependent() throws {
    let legacy = try JSONDecoder().decode(PreferencesSnapshot.self, from: Data(#"{"quietAudioBoost":"both"}"#.utf8))
    #expect(legacy.speakerDiarization == .off)
    for mode in AudioInputSelection.allCases {
        var settings = legacy
        settings.speakerDiarization = mode
        let restored = try JSONDecoder().decode(PreferencesSnapshot.self, from: JSONEncoder().encode(settings))
        #expect(restored.speakerDiarization == mode)
        #expect(restored.quietAudioBoost == .both)
        #expect(restored.microphoneMode == .off)
        #expect(mode.applies(to: .systemAudio) == (mode == .systemAudioOnly || mode == .both))
        #expect(mode.applies(to: .microphone) == (mode == .microphoneOnly || mode == .both))
    }
}

@Test func paddedFramesCannotDriftAndHistoryStaysBoundedForEightHours() {
    var timeline = SpeakerTimeline()
    for i in 0..<14_400 {
        let next = window(i * 2, i % 4)
        timeline.append(next)
        guard timeline.windows.count <= SpeakerTimeline.windowLimit,
              next.turns.first?.range == Duration.seconds(i * 2)..<Duration.seconds(i * 2 + 2),
              timeline.speaker(for: sentence(i * 2, i * 2 + 2)) == i % 4 + 1 else {
            Issue.record("Clock or retention failure at window \(i)")
            return
        }
    }
    #expect(timeline.windows.count == SpeakerTimeline.windowLimit)
    #expect(timeline.windows.last?.end == .seconds(28_800))
    #expect(timeline.speaker(for: sentence(0, 1)) == nil)
}

@Test func captureFramesKeepTimeAcrossDropsAndFinalPadding() throws {
    var buffer = SpeakerAudioBuffer()
    let frame = [Float](repeating: 1, count: 320)
    let origin = Duration.seconds(28_800)
    #expect(buffer.append(PCMChunk(samples: frame)) == nil)
    var next: PCMChunk?
    for i in 0..<100 {
        next = buffer.append(PCMChunk(samples: frame, startTime: origin + .milliseconds(i * 20)))
    }
    let complete = try #require(next)
    #expect(complete.startTime == origin)
    #expect(complete.samples.count == 32_000)
    #expect(buffer.flush() == nil)
    let tail = PCMChunk(samples: Array(frame.prefix(16)), startTime: origin + .seconds(2))
    #expect(buffer.append(tail) == nil)
    let remainder = buffer.flush()
    let flushed = try #require(remainder)
    #expect(flushed == tail)
    var partial = SpeakerWindow(source: .microphone, chunk: flushed)
    partial.add(speaker: 1, from: 0, to: 2.08)
    partial.add(speaker: 2, from: 0.08, to: 0.24)
    #expect(partial.turns.count == 1)
    #expect(partial.turns.first?.range.upperBound == tail.startTime + .milliseconds(1))
    #expect(buffer.flush() == nil)
}

@Test func labelsArriveInEitherOrderWithoutRetranslatingOrMixingInputs() async throws {
    let store = SegmentStore()
    let mic = sentence(0, 2, .microphone)
    let system = sentence(0, 2)
    #expect(await store.applySpeakers(window(0, 3, .microphone)) == nil)
    _ = await store.merge(.segment(mic))
    _ = await store.merge(.segment(system))
    _ = await store.applyTranslation(segmentID: system.id, text: "Translated", isFinal: true)
    var preview = sentence(2, 3)
    preview.isFinal = false
    _ = await store.merge(.segment(preview))
    let result = try #require(await store.applySpeakers(window(0, 0)))
    #expect(result.map(\.id) == [mic.id, system.id, preview.id])
    #expect(result.map(\.speakerNumber) == [4, 1, nil])
    #expect(result[1].translatedText == "Translated")
    #expect(result[1].sourceText == "Hello")
    var corrected = system
    corrected.sourceText = "Hello!"
    let revised = await store.merge(.segment(corrected))
    #expect(revised[1].speakerNumber == 1)
    #expect(revised[1].translatedText == nil)
    await store.clear()
    let fresh = await store.merge(.segment(system))
    #expect(fresh.first?.speakerNumber == nil)
}

@Test func waitForCompleteCoverageAndDeclineCompetingSpeakers() {
    var timeline = SpeakerTimeline()
    timeline.append(window(0, 1))
    #expect(timeline.speaker(for: sentence(1, 3)) == nil)
    timeline.append(window(2, 1))
    #expect(timeline.speaker(for: sentence(1, 3)) == 2)
    timeline.append(window(4, 2))
    #expect(timeline.speaker(for: sentence(3, 5)) == nil)
    timeline.append(window(8, 2))
    #expect(timeline.speaker(for: sentence(5, 9)) == nil)
    #expect(timeline.speaker(for: sentence(6, 7)) == nil)
    var overlap = window(10, 0)
    overlap.add(speaker: 2, from: 0.1, to: 1.8)
    timeline.append(overlap)
    #expect(timeline.speaker(for: sentence(10, 12)) == nil)
    var silence = SpeakerWindow(source: .systemAudio, chunk: PCMChunk(samples: twoSeconds, startTime: .seconds(12)))
    silence.add(speaker: 0, from: 0, to: 0.16)
    silence.add(speaker: 4, from: 0, to: 2)
    timeline.append(silence)
    #expect(timeline.speaker(for: sentence(12, 14)) == nil)
}

@Test func speakerChangesBreakSoftGroupsAndKeepTranslationOnCorrectRow() {
    var a = sentence(0, 2)
    a.speakerNumber = 1
    a.translatedText = "First"
    var b = sentence(2, 4)
    b.translatedText = "Second"
    #expect(DisplaySegmentGrouper.group([a, b]).count == 2)
    b.speakerNumber = 2
    #expect(DisplaySegmentGrouper.group([a, b]) == [a, b])
    b.speakerNumber = 1
    let joined = DisplaySegmentGrouper.group([a, b])
    #expect(joined.count == 1)
    #expect(joined.first?.speakerNumber == 1)
    #expect(joined.first?.translatedText == "First Second")
}

@Test func appleCumulativeSentencesUseTheirOwnAudioRangesAtEndpoint() throws {
    var raw = sentence(0, 4)
    raw.sourceText = "Hello.  Welcome back."
    raw.isFinal = false
    var segmenter = ProgressiveSentenceSegmenter()
    let pieces = segmenter.events(for: raw, timings: [
        SpeechTextTiming(characters: 0..<5, audio: .zero..<Duration.seconds(1)),
        SpeechTextTiming(characters: 8..<15, audio: .seconds(2)..<Duration.seconds(3)),
        SpeechTextTiming(characters: 16..<20, audio: .seconds(3)..<Duration.milliseconds(3700))
    ]).compactMap(\.segment)
    try #require(pieces.count == 2)
    #expect(pieces[0].endTime == .seconds(1))
    #expect(pieces[1].startTime == .seconds(2))
    let endpoint = segmenter.finalize(at: .seconds(5))
    let last = try #require(endpoint)
    #expect(last.endTime == .milliseconds(3700))
    var timeline = SpeakerTimeline()
    timeline.append(window(0, 0))
    timeline.append(window(2, 1))
    #expect(timeline.speaker(for: pieces[0]) == 1)
    #expect(timeline.speaker(for: last) == 2)
}

@Test(arguments: [180, 640, 6_380, 30_020, 8_191_700])
func fractionalCaptureBoundariesWorkInBothArrivalOrders(startMS: Int) async {
    // The capture clock comes from emitted samples. ASR converts its end independently.
    let start = Duration.seconds(Double(startMS) / 1_000)
    let end = Duration.seconds(Double(startMS + 2_000) / 1_000)
    var w = SpeakerWindow(source: .systemAudio, chunk: PCMChunk(samples: twoSeconds, startTime: start))
    w.add(speaker: 0, from: 0, to: 2.08)
    let caption = TranscriptSegment(startTime: start, endTime: end, language: .english,
                                    sourceText: "Hello", isFinal: true)
    for labelFirst in [true, false] {
        let store = SegmentStore()
        if labelFirst { _ = await store.applySpeakers(w) }
        _ = await store.merge(.segment(caption))
        if !labelFirst { _ = await store.applySpeakers(w) }
        #expect(await store.visibleSegments().first?.speakerNumber == 1)
    }
    var timeline = SpeakerTimeline()
    timeline.append(w)
    var incomplete = caption
    incomplete.endTime = end + .nanoseconds(62_500) // One real 16 kHz sample is still missing.
    #expect(timeline.speaker(for: incomplete) == nil)
}

@Test func lateCorrectionKeepsOnlyTheSameAudioAfterSpeakerHistoryEviction() async {
    let store = SegmentStore()
    var caption = sentence(0, 2)
    _ = await store.merge(.segment(caption))
    for i in 0...SpeakerTimeline.windowLimit {
        _ = await store.applySpeakers(window(i * 2, i % 4))
    }
    #expect(await store.visibleSegments().first?.speakerNumber == 1)
    caption.sourceText += "!"
    #expect(await store.merge(.segment(caption)).first?.speakerNumber == 1)
    caption.endTime = .seconds(5)
    #expect(await store.merge(.segment(caption)).first?.speakerNumber == nil)
}

@Test(arguments: [true, false])
func identicalRepliesFromDifferentSpeakersSurviveOverlappingASRBoundaries(labelsFirst: Bool) async {
    let store = SegmentStore()
    if labelsFirst {
        _ = await store.applySpeakers(window(0, 0))
        _ = await store.applySpeakers(window(2, 1))
    }
    var first = sentence(0, 2)
    first.endTime = .milliseconds(2_080)
    _ = await store.merge(.segment(first))
    let second = sentence(2, 4)
    _ = await store.merge(.segment(second))
    if !labelsFirst {
        _ = await store.applySpeakers(window(0, 0))
        _ = await store.applySpeakers(window(2, 1))
    }
    let result = await store.visibleSegments()
    #expect(result.map(\.id) == [first.id, second.id])
    #expect(result.map(\.speakerNumber) == [1, 2])
}

@Test func missingTailCannotInheritAnEarlierSpeakerWhenASRLags() async {
    let store = SegmentStore()
    // No audio from 2 to 4 seconds reached the model. The late text ends in that gap.
    _ = await store.applySpeakers(window(0, 0))
    _ = await store.applySpeakers(window(4, 1))
    #expect(await store.merge(.segment(sentence(1, 3))).first?.speakerNumber == nil)
    #expect(await store.merge(.segment(sentence(4, 5))).last?.speakerNumber == 2)
}

@Test func correctedAppleSentenceUsesRevisedWordTimesAndKeepsIdentity() async throws {
    let store = SegmentStore()
    _ = await store.applySpeakers(window(0, 0))
    _ = await store.applySpeakers(window(2, 1))
    var raw = sentence(0, 4)
    raw.sourceText = "Hi. Next."
    raw.isFinal = false
    var segmenter = ProgressiveSentenceSegmenter()
    let initial = segmenter.events(for: raw, timings: [
        SpeechTextTiming(characters: 0..<2, audio: .zero..<Duration.seconds(1)),
        SpeechTextTiming(characters: 4..<8, audio: .seconds(3)..<Duration.seconds(4))
    ])
    let original = try #require(initial.first?.segment)
    #expect(original.isFinal)
    #expect(await store.merge(.segment(original)).first?.speakerNumber == 1)
    raw.isFinal = true
    raw.sourceText = "Hello. Next."
    let correction = segmenter.events(for: raw, timings: [
        SpeechTextTiming(characters: 0..<5, audio: .seconds(2)..<Duration.seconds(3)),
        SpeechTextTiming(characters: 7..<11, audio: .seconds(3)..<Duration.seconds(4))
    ])
    let revised = try #require(correction.first?.segment)
    #expect(revised.id == original.id)
    #expect(revised.startTime == .seconds(2))
    #expect(revised.endTime == .seconds(3))
    let rows = await store.merge(.segment(revised))
    #expect(rows.count == 1)
    #expect(rows.first?.speakerNumber == 2)
}

@Test(arguments: [(999, 2), (1_000, 1), (1_001, 1)])
func identicalPhrasesRespectTheCorrectionThreshold(overlap: Int, count: Int) async {
    let store = SegmentStore()
    let first = sentence(0, 2)
    _ = await store.merge(.segment(first))
    let next = TranscriptSegment(startTime: .milliseconds(2_000 - overlap), endTime: .seconds(6),
                                 language: .english, sourceText: first.sourceText, isFinal: true)
    #expect(await store.merge(.segment(next)).count == count)
}
