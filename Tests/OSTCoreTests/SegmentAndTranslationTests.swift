import Foundation
import OSTCore
import Testing

private actor TestTranslationProvider: TranslationProvider {
    nonisolated let id: ProviderID
    nonisolated let capabilities = TranslationCapabilities(
        supportedLanguages: Set(SupportedLanguage.allCases),
        isExperimental: false
    )

    private let prefix: String
    private let shouldFail: Bool
    private let delay: Duration
    private let gate: Task<Void, Never>?
    private(set) var calls = 0
    private(set) var sourceTexts: [String] = []

    init(
        id: ProviderID,
        prefix: String,
        shouldFail: Bool = false,
        delay: Duration = .zero,
        gate: Task<Void, Never>? = nil
    ) {
        self.id = id
        self.prefix = prefix
        self.shouldFail = shouldFail
        self.delay = delay
        self.gate = gate
    }

    func prepare(source: SupportedLanguage, target: SupportedLanguage) {}

    func translate(_ request: TranslationRequest) async throws -> TranslationResult {
        calls += 1
        sourceTexts.append(request.sourceText)
        await gate?.value
        if delay > .zero {
            try? await Task.sleep(for: delay)
        }
        if shouldFail { throw CaptureFailure.modelLoadFailed }
        return TranslationResult(
            segmentID: request.segmentID,
            translatedText: prefix + request.sourceText,
            provider: id
        )
    }

    func cancelAll() {}
}

@Test func volatileSegmentIsReplacedAndFinalIsCommitted() async {
    let store = SegmentStore()
    let id = UUID()
    let first = TranscriptSegment(
        id: id,
        startTime: .zero,
        language: .english,
        sourceText: "hel",
        isFinal: false
    )
    let second = TranscriptSegment(
        id: id,
        startTime: .zero,
        language: .english,
        sourceText: "hello",
        isFinal: false
    )
    let final = TranscriptSegment(
        id: id,
        startTime: .zero,
        endTime: .seconds(1),
        language: .english,
        sourceText: "hello",
        isFinal: true
    )
    _ = await store.merge(.segment(first))
    let volatile = await store.merge(.segment(second))
    #expect(volatile.count == 1)
    #expect(volatile[0].sourceText == "hello")
    #expect(volatile[0].isFinal == false)
    let committed = await store.merge(.segment(final))
    #expect(committed.count == 1)
    #expect(committed[0].isFinal)
}

@Test func newerVolatileSourceKeepsThePreviousPreviewTranslation() async {
    let store = SegmentStore()
    let id = UUID()
    var translated = TranscriptSegment(
        id: id,
        startTime: .zero,
        language: .english,
        sourceText: "The current",
        isFinal: false
    )
    translated.translatedText = "현재"
    let newerSource = TranscriptSegment(
        id: id,
        startTime: .zero,
        language: .english,
        sourceText: "The current sentence",
        isFinal: false
    )

    _ = await store.merge(.segment(translated))
    let visible = await store.merge(.segment(newerSource))
    #expect(visible.last?.sourceText == "The current sentence")
    #expect(visible.last?.translatedText == "현재")
}

@Test func visibleSegmentsKeepTheNewestFinalsAndCurrentVolatile() async {
    let store = SegmentStore()
    for index in 0..<5 {
        _ = await store.merge(.segment(TranscriptSegment(
            startTime: .seconds(index),
            language: .english,
            sourceText: "final-\(index)",
            isFinal: true
        )))
    }
    _ = await store.merge(.segment(TranscriptSegment(
        startTime: .seconds(5),
        language: .english,
        sourceText: "current",
        isFinal: false
    )))

    let visible = await store.visibleSegments(limit: 4)
    #expect(visible.map(\.sourceText) == ["final-2", "final-3", "final-4", "current"])
}

@Test func visibleSegmentsHonorsANonpositiveLimit() async {
    let store = SegmentStore()
    _ = await store.merge(.segment(TranscriptSegment(
        startTime: .zero,
        language: .english,
        sourceText: "current",
        isFinal: false
    )))

    #expect(await store.visibleSegments(limit: 0).isEmpty)
    #expect(await store.visibleSegments(limit: -1).isEmpty)
}

@Test func identicalFinalSegmentsAreDeduplicated() async {
    let store = SegmentStore()
    let first = TranscriptSegment(
        startTime: .zero,
        endTime: .seconds(2),
        language: .english,
        sourceText: "Repeat this sentence.",
        isFinal: true
    )
    var duplicate = TranscriptSegment(
        startTime: .seconds(1),
        language: .english,
        sourceText: "  Repeat   this sentence.  ",
        isFinal: true
    )
    duplicate.translatedText = "반복"

    _ = await store.merge(.segment(first))
    let visible = await store.merge(.segment(duplicate))
    #expect(visible.count == 1)
    #expect(visible[0].id == duplicate.id)
    #expect(visible[0].translatedText == "반복")
}

@Test func intentionalRepeatedSentenceAtALaterTimeIsPreserved() async {
    let store = SegmentStore()
    let first = TranscriptSegment(
        startTime: .zero,
        endTime: .seconds(1),
        language: .english,
        sourceText: "Please confirm.",
        isFinal: true
    )
    let repeatedLater = TranscriptSegment(
        startTime: .seconds(3),
        endTime: .seconds(4),
        language: .english,
        sourceText: "Please confirm.",
        isFinal: true
    )

    _ = await store.merge(.segment(first))
    let visible = await store.merge(.segment(repeatedLater))
    #expect(visible.map(\.id) == [first.id, repeatedLater.id])
}

@Test func volatileCopyOfTheLatestFinalIsSuppressed() async {
    let store = SegmentStore()
    let final = TranscriptSegment(
        startTime: .zero,
        endTime: .seconds(1),
        language: .english,
        sourceText: "Stable sentence.",
        isFinal: true
    )
    let repeatedVolatile = TranscriptSegment(
        startTime: .milliseconds(500),
        language: .english,
        sourceText: "Stable sentence.",
        isFinal: false
    )
    _ = await store.merge(.segment(final))
    let visible = await store.merge(.segment(repeatedVolatile))
    #expect(visible.count == 1)
    #expect(visible[0].id == final.id)
}

@Test func olderVolatileResultCannotReplaceTheCurrentSentence() async {
    let store = SegmentStore()
    let current = TranscriptSegment(
        startTime: .seconds(2),
        language: .english,
        sourceText: "current",
        isFinal: false
    )
    let lateOlder = TranscriptSegment(
        startTime: .seconds(1),
        language: .english,
        sourceText: "old",
        isFinal: false
    )
    _ = await store.merge(.segment(current))
    let visible = await store.merge(.segment(lateOlder))
    #expect(visible.last?.id == current.id)
    #expect(visible.last?.sourceText == "current")
}

@Test func automaticLanguageRequiresTwoMatchingUtterancesToSwitch() async {
    let stabilizer = AutomaticLanguageStabilizer()
    #expect(await stabilizer.observe(.english) == .english)
    #expect(await stabilizer.observe(.japanese) == .english)
    #expect(await stabilizer.observe(.japanese) == .japanese)
}

@Test func sameLanguageSkipsTranslationProvider() async {
    let provider = TestTranslationProvider(id: .appleTranslation, prefix: "translated:")
    let scheduler = TranslationScheduler()
    var iterator = scheduler.updates.makeAsyncIterator()
    let segment = TranscriptSegment(
        startTime: .zero,
        language: .korean,
        sourceText: "안녕",
        isFinal: true
    )
    await scheduler.submit(.segment(segment), target: .korean, primary: provider)
    let update = await iterator.next()
    #expect(update == .translated(
        segmentID: segment.id,
        text: "안녕",
        isFinal: true,
        provider: nil
    ))
    #expect(await provider.calls == 0)
}

@Test func translationFallsBackWithoutStoppingTranscriptFlow() async {
    let primary = TestTranslationProvider(id: .qwen3Translation, prefix: "", shouldFail: true)
    let fallback = TestTranslationProvider(id: .appleTranslation, prefix: "fallback:")
    let scheduler = TranslationScheduler()
    var iterator = scheduler.updates.makeAsyncIterator()
    let segment = TranscriptSegment(
        startTime: .zero,
        language: .english,
        sourceText: "hello",
        isFinal: true
    )
    await scheduler.submit(
        .segment(segment),
        target: .korean,
        primary: primary,
        fallback: fallback
    )
    let update = await iterator.next()
    #expect(update == .translated(
        segmentID: segment.id,
        text: "fallback:hello",
        isFinal: true,
        provider: .appleTranslation
    ))
}

@Test func allTwelveProductTranslationDirectionsFlowThroughProvider() async {
    let provider = TestTranslationProvider(id: .appleTranslation, prefix: "translated:")
    let scheduler = TranslationScheduler()
    var iterator = scheduler.updates.makeAsyncIterator()
    var directionCount = 0

    for source in SupportedLanguage.productPickerCases {
        for target in SupportedLanguage.productPickerCases where source != target {
            directionCount += 1
            let segment = TranscriptSegment(
                startTime: .zero,
                language: source,
                sourceText: "\(source.rawValue)-to-\(target.rawValue)",
                isFinal: true
            )
            await scheduler.submit(.segment(segment), target: target, primary: provider)
            let update = await iterator.next()
            #expect(update == .translated(
                segmentID: segment.id,
                text: "translated:\(segment.sourceText)",
                isFinal: true,
                provider: .appleTranslation
            ))
        }
    }

    #expect(directionCount == 12)
    #expect(await provider.calls == 12)
}

@Test(.timeLimit(.minutes(1))) func volatileSourceStartsPreviewTranslationAfterDebounce() async {
    let provider = TestTranslationProvider(
        id: .appleTranslation,
        prefix: "translated:",
        delay: .zero
    )
    let scheduler = TranslationScheduler()
    var updates = scheduler.updates.makeAsyncIterator()
    let start = ContinuousClock.now
    await scheduler.submit(
        .segment(TranscriptSegment(
            startTime: .zero,
            language: .english,
            sourceText: "still changing",
            isFinal: false
        )),
        target: .korean,
        primary: provider
    )
    #expect(await updates.next() != nil)
    #expect(start.duration(to: .now) >= .milliseconds(500))
    #expect(await provider.calls == 1)
}

@Test(.timeLimit(.minutes(1))) func volatileTranslationDebounceUsesTheLatestSource() async {
    let provider = TestTranslationProvider(id: .appleTranslation, prefix: "translated:")
    let scheduler = TranslationScheduler()
    var updates = scheduler.updates.makeAsyncIterator()
    let id = UUID()
    await scheduler.submit(
        .segment(TranscriptSegment(
            id: id,
            startTime: .zero,
            language: .english,
            sourceText: "older partial",
            isFinal: false
        )),
        target: .korean,
        primary: provider
    )
    try? await Task.sleep(for: .milliseconds(100))
    await scheduler.submit(
        .segment(TranscriptSegment(
            id: id,
            startTime: .zero,
            language: .english,
            sourceText: "newer partial",
            isFinal: false
        )),
        target: .korean,
        primary: provider
    )
    #expect(await updates.next() != nil)
    #expect(await provider.sourceTexts == ["newer partial"])
}

@Test(.timeLimit(.minutes(1))) func previewDoesNotDisplaceConfirmedTranslations() async {
    let hold = AsyncStream<Void>.makeStream()
    let gate = Task { for await _ in hold.stream {} }
    let provider = TestTranslationProvider(id: .appleTranslation, prefix: "translated:", gate: gate)
    let scheduler = TranslationScheduler()
    var updates = scheduler.updates.makeAsyncIterator()
    let confirmed = (0..<3).map { index in
        TranscriptSegment(startTime: .seconds(index), language: .english,
                          sourceText: "Confirmed \(index)", isFinal: true)
    }
    for segment in confirmed {
        await scheduler.submit(.segment(segment), target: .korean, primary: provider)
    }
    await scheduler.submit(.segment(TranscriptSegment(
        startTime: .seconds(3), language: .english, sourceText: "Preview", isFinal: false
    )), target: .korean, primary: provider)
    hold.continuation.finish()

    var translated = Set<UUID>()
    for _ in confirmed {
        if case .translated(let id, _, true, _) = await updates.next() { translated.insert(id) }
    }
    #expect(translated == Set(confirmed.map(\.id)))
    await scheduler.finish()
}

@Test func correctedFinalTranslationCancelsTheOlderFinalRequest() async {
    let provider = TestTranslationProvider(
        id: .appleTranslation,
        prefix: "translated:",
        delay: .milliseconds(100)
    )
    let scheduler = TranslationScheduler()
    var iterator = scheduler.updates.makeAsyncIterator()
    let id = UUID()
    await scheduler.submit(
        .segment(TranscriptSegment(
            id: id,
            startTime: .zero,
            language: .english,
            sourceText: "old final",
            isFinal: true
        )),
        target: .korean,
        primary: provider
    )
    try? await Task.sleep(for: .milliseconds(10))
    await scheduler.submit(
        .segment(TranscriptSegment(
            id: id,
            startTime: .zero,
            language: .english,
            sourceText: "corrected final",
            isFinal: true
        )),
        target: .korean,
        primary: provider
    )

    let update = await iterator.next()
    #expect(update == .translated(
        segmentID: id,
        text: "translated:corrected final",
        isFinal: true,
        provider: .appleTranslation
    ))
    #expect(await provider.calls == 2)
}

@Test func longCaptureRetainsRecentFinalsAndBothLiveInputs() async {
    let store = SegmentStore()
    var lastID = UUID()
    for index in 0..<10_000 {
        let segment = TranscriptSegment(startTime: .seconds(index), language: .english,
                                        sourceText: "Final \(index)", isFinal: true)
        lastID = segment.id
        await store.merge(.segment(segment))
    }
    for source in AudioSource.allCases {
        await store.merge(.segment(TranscriptSegment(startTime: .seconds(10_000), language: .english,
            sourceText: "Preview", isFinal: false, audioSource: source)))
    }
    let history = await store.applyTranslation(segmentID: lastID, text: "Latest", limit: .max)
    #expect(history.count == 1_002)
    #expect(history.first?.sourceText == "Final 9000")
    #expect(history.suffix(2).allSatisfy { !$0.isFinal })
    #expect(history.last(where: \.isFinal)?.translatedText == "Latest")
    await store.clear()
    #expect(await store.visibleSegments(limit: .max).isEmpty)
}

@Test func fullTranscriptQueueKeepsFinalsAndCanCancelABlockedProducer() async throws {
    let (stream, output) = AsyncThrowingStream<TranscriptEvent, Error>.makeStream(bufferingPolicy: .bufferingOldest(1))
    let final = TranscriptEvent.segment(TranscriptSegment(startTime: .zero, language: .english,
                                                          sourceText: "Final", isFinal: true))
    await output.emit(.silence)
    await output.emit(.overload)
    let producer = Task { await output.emit(final) }
    var iterator = stream.makeAsyncIterator()
    #expect(try await iterator.next() == .silence)
    await producer.value
    let cancelled = Task { await output.emit(final) }
    cancelled.cancel()
    await cancelled.value
    output.finish()
    #expect(try await iterator.next() == final)
    #expect(try await iterator.next() == nil)
}

private actor SlowTranslationProvider: TranslationProvider {
    let id = ProviderID.appleTranslation
    let capabilities = TranslationCapabilities(supportedLanguages: [.korean, .english], isExperimental: false)
    private var active = 0
    private(set) var peak = 0
    private(set) var lastText: String?

    func prepare(source: SupportedLanguage, target: SupportedLanguage) {}
    func cancelAll() {}

    func translate(_ request: TranslationRequest) async throws -> TranslationResult {
        active += 1
        defer { active -= 1 }
        peak = max(peak, active)
        lastText = request.sourceText
        // Simulate an external provider that finishes after cancellation.
        await Task.detached { try? await Task.sleep(for: .milliseconds(60)) }.value
        return TranslationResult(segmentID: request.segmentID, translatedText: request.sourceText, provider: id)
    }
}

@Test func slowCancelledTranslationsStillCountTowardConcurrencyLimit() async throws {
    let provider = SlowTranslationProvider()
    let scheduler = TranslationScheduler()
    for index in 0..<60 {
        let segment = TranscriptSegment(startTime: .seconds(index), language: .english,
                                        sourceText: String(index), isFinal: true)
        await scheduler.submit(.segment(segment), target: .korean, primary: provider)
        try await Task.sleep(for: .milliseconds(1))
    }
    for _ in 0..<200 {
        if await provider.lastText == "59" { break }
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(await provider.lastText == "59")
    #expect(await provider.peak == 3)
    await scheduler.finish()
}
