import CoreMedia
import Foundation
import OSTCore
import Speech
@testable import OSTPlatform
import Testing

@Test func appleSpeechSupportsOnlyTheFourProductLanguages() {
    #expect(AppleSpeechProvider.supportedLanguages == [
        .english,
        .chineseSimplified,
        .chineseTraditional,
        .japanese,
        .korean,
    ])
}

@Test func timedSpeakerFramesAreExactlyContiguousForEightHours() {
    // Exercise the same Double -> Duration conversion as PCMChunkStream.
    for frame in 0..<1_440_000 {
        let sample = frame * 320
        let time = AppleSpeechProvider.inputTime(.seconds(Double(sample) / 16_000))
        guard time.timescale == 16_000, time.value == Int64(sample) else {
            Issue.record("Wrong sample position at frame \(frame)")
            return
        }
    }
}

@Test func appleSpeechAudioReadFailureIsClassifiedSeparately() {
    let source = NSError(
        domain: SFSpeechErrorDomain,
        code: SFSpeechError.Code.audioReadFailed.rawValue
    )
    let mapped = AppleSpeechProvider.mapAnalysisError(source)

    guard let providerError = mapped as? AppleSpeechProviderError else {
        Issue.record("Expected an AppleSpeechProviderError")
        return
    }
    guard case .audioReadFailed = providerError else {
        Issue.record("Expected audioReadFailed")
        return
    }
}

@Test(arguments: [(999, false), (1_000, true), (1_001, true)])
func appleSpeechCorrectionsRequireHalfTheShorterRange(overlapMilliseconds: Int, matches: Bool) {
    var tracker = AppleSpeechResultIdentityTracker()
    let earlier = Duration.zero ..< .seconds(2)
    let later = Duration.milliseconds(2_000 - overlapMilliseconds) ..< .seconds(6)
    for (preview, final) in [(earlier, later), (later, earlier)] {
        let first = tracker.segmentID(for: preview, final: false)
        let last = tracker.segmentID(for: final, final: true)
        #expect((first == last) == matches)
    }
}

@Test(arguments: [false, true])
func shiftedAppleSpeechFinalReplacesThePreviewOrEndpoint(atEndpoint: Bool) async throws {
    var tracker = AppleSpeechResultIdentityTracker()
    var segmenter = ProgressiveSentenceSegmenter()
    let store = SegmentStore()
    let preview = TranscriptSegment(
        id: tracker.segmentID(for: .seconds(1) ..< .seconds(3), final: false),
        startTime: .seconds(1), endTime: .seconds(3), language: .english,
        sourceText: "Please check the time", isFinal: false
    )
    let first = try #require(segmenter.observe(preview).first)
    await store.merge(.segment(first))
    _ = await store.applyTranslation(segmentID: first.id, text: "Preview", isFinal: false)
    if atEndpoint {
        let endpoint = segmenter.finalize(at: .seconds(3))
        await store.merge(.segment(try #require(endpoint)))
    }

    let final = TranscriptSegment(
        id: tracker.segmentID(for: .milliseconds(1_500) ..< .seconds(3), final: true),
        startTime: .milliseconds(1_500), endTime: .seconds(3), language: .english,
        sourceText: preview.sourceText + (atEndpoint ? "." : ""), isFinal: true
    )
    let events = segmenter.events(for: final)
    for event in events { await store.merge(event) }
    let visible = await store.applyTranslation(segmentID: first.id, text: "Stale", isFinal: false)
    #expect(visible.map(\.sourceText) == [final.sourceText])
    #expect(visible.map(\.id) == [first.id])
    #expect(visible.first?.isFinal == true)
    #expect(visible.first?.translatedText == (atEndpoint ? nil : "Preview"))
    #expect(events.compactMap(\.segment).map(\.id) == [first.id])

    let repeated = TranscriptSegment(
        id: tracker.segmentID(for: .seconds(3) ..< .seconds(5), final: true),
        startTime: .seconds(3), endTime: .seconds(5), language: .english,
        sourceText: final.sourceText, isFinal: true
    )
    for event in segmenter.events(for: repeated) { await store.merge(event) }
    let history = await store.visibleSegments()
    #expect(history.map(\.sourceText) == [final.sourceText, final.sourceText])
    #expect(Set(history.map(\.id)).count == 2)
}

@Test func appleSpeechFinalResultDoesNotRepeatAnEndpointCommittedSentence() {
    var tracker = AppleSpeechResultIdentityTracker()
    var segmenter = ProgressiveSentenceSegmenter()
    let text = "To do a single patch well requires many small decisions."
    let provisionalID = tracker.segmentID(for: .seconds(1) ..< .seconds(3), final: false)

    _ = segmenter.observe(TranscriptSegment(
        id: provisionalID,
        startTime: .seconds(1),
        endTime: .seconds(3),
        language: .english,
        sourceText: text,
        isFinal: false
    ))
    let endpoint = segmenter.finalize(at: .seconds(3))
    let correctedFinalID = tracker.segmentID(for: .milliseconds(1_180) ..< .seconds(3), final: true)
    let finalOutput = segmenter.observe(TranscriptSegment(
        id: correctedFinalID,
        startTime: .milliseconds(1_180),
        endTime: .seconds(3),
        language: .english,
        sourceText: text,
        isFinal: true
    ))

    #expect(endpoint?.sourceText == text)
    #expect(correctedFinalID == provisionalID)
    #expect(finalOutput.isEmpty)
}

@Test func appleSpeechResultAfterFinalizationGetsANewIdentity() {
    var tracker = AppleSpeechResultIdentityTracker()
    let first = tracker.segmentID(for: .seconds(1) ..< .seconds(2), final: false)
    let final = tracker.segmentID(for: .milliseconds(1_150) ..< .seconds(2), final: true)
    let intentionalRepeat = tracker.segmentID(for: .milliseconds(1_150) ..< .seconds(2), final: false)

    #expect(final == first)
    #expect(intentionalRepeat != first)
}

@Test func shiftedAppleSpeechRetractionDoesNotCommitTheOldPreview() throws {
    var tracker = AppleSpeechResultIdentityTracker()
    var segmenter = ProgressiveSentenceSegmenter()
    let preview = TranscriptSegment(
        id: tracker.segmentID(for: .seconds(1) ..< .seconds(3), final: false),
        startTime: .seconds(1), endTime: .seconds(3), language: .english,
        sourceText: "Tentative words", isFinal: false
    )
    let first = try #require(segmenter.observe(preview).first)
    let retraction = TranscriptSegment(
        id: tracker.segmentID(for: .zero ..< .seconds(3), final: true),
        startTime: .zero, endTime: .seconds(3), language: .english, sourceText: "", isFinal: true
    )
    let events = segmenter.events(for: retraction)
    #expect(events == [.discardPreview(first.id)])
    #expect(segmenter.finalize(at: .seconds(4)) == nil)
}

@Test(arguments: [(200, 200), (2_000, 1_990)])
func adjacentAppleSpeechPhrasesHaveSeparateIdentities(firstEnd: Int, nextStart: Int) {
    var tracker = AppleSpeechResultIdentityTracker()
    let first = tracker.segmentID(for: .zero ..< .milliseconds(firstEnd), final: false)
    let next = tracker.segmentID(for: .milliseconds(nextStart) ..< .seconds(4), final: true)
    #expect(first != next)
}

@Test func longCumulativeAppleSpeechStreamDoesNotDuplicateEndpointCommittedSentences() async {
    var tracker = AppleSpeechResultIdentityTracker()
    var segmenter = ProgressiveSentenceSegmenter()
    let store = SegmentStore()
    var rawID: UUID?
    var cumulativeText = ""
    var expectedSentences: [String] = []

    for index in 0..<100 {
        let usesEndpoint = index.isMultiple(of: 4) || index == 99
        let sentence = usesEndpoint
            ? "Endpoint sentence \(index)"
            : "Punctuated sentence \(index)."
        cumulativeText += (cumulativeText.isEmpty ? "" : " ") + sentence
        expectedSentences.append(sentence)
        let endTime = Duration.seconds(index + 2)
        let id = tracker.segmentID(for: .seconds(1) ..< endTime, final: false)
        if rawID == nil { rawID = id }
        #expect(id == rawID)
        let outputs = segmenter.observe(TranscriptSegment(
            id: id,
            startTime: .seconds(1),
            endTime: endTime,
            language: .english,
            sourceText: cumulativeText,
            isFinal: false
        ))
        for output in outputs {
            _ = await store.merge(.segment(output), limit: 200)
        }
        if usesEndpoint {
            let endpoint = segmenter.finalize(at: endTime)
            #expect(endpoint != nil)
            if let endpoint {
                _ = await store.merge(.segment(endpoint), limit: 200)
            }
        }
    }

    let correctedFinalID = tracker.segmentID(for: .milliseconds(1_180) ..< .seconds(102), final: true)
    let lateFinalOutputs = segmenter.observe(TranscriptSegment(
        id: correctedFinalID,
        startTime: .milliseconds(1_180),
        endTime: .seconds(102),
        language: .english,
        sourceText: cumulativeText,
        isFinal: true
    ))
    for output in lateFinalOutputs {
        _ = await store.merge(.segment(output), limit: 200)
    }

    let visible = await store.visibleSegments(limit: 200)
    #expect(correctedFinalID == rawID)
    #expect(lateFinalOutputs.isEmpty)
    #expect(visible.count == expectedSentences.count)
    #expect(visible.map(\.sourceText) == expectedSentences)
    #expect(Set(visible.map(\.id)).count == expectedSentences.count)
    #expect(visible.allSatisfy { $0.isFinal })
}

@Test func missingFinalsDoNotRetainOldAppleSpeechIdentities() {
    var tracker = AppleSpeechResultIdentityTracker()
    let first = tracker.segmentID(for: .zero ..< .seconds(1), final: false)
    var last = first
    for start in 1...1_000 {
        last = tracker.segmentID(for: .seconds(start) ..< .seconds(start + 1), final: false)
    }
    #expect(tracker.segmentID(for: .milliseconds(1_000_100) ..< .seconds(1_001), final: true) == last)
    #expect(tracker.segmentID(for: .zero ..< .seconds(1), final: true) != first)
}
