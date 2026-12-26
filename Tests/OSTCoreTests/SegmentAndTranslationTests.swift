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
    private(set) var preparations = 0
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

    func prepare(source: SupportedLanguage, target: SupportedLanguage) {
        preparations += 1
    }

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

@Test func repeatedSpeechAtAnExactSentenceBoundaryIsPreserved() async {
    let store = SegmentStore()
    let first = TranscriptSegment(
        startTime: .zero, endTime: .seconds(1), language: .english, sourceText: "Yes.", isFinal: true
    )
    var next = TranscriptSegment(
        startTime: .seconds(1), endTime: .seconds(2), language: .english, sourceText: "Yes.", isFinal: false
    )
    await store.merge(.segment(first))
    #expect(await store.merge(.segment(next)) == [first, next])
    next.isFinal = true
    #expect(await store.merge(.segment(next)) == [first, next])
}

@Test func interleavedMicrophoneSpeechDoesNotDefeatSystemDeduplication() async {
    let store = SegmentStore()
    let first = TranscriptSegment(
        startTime: .zero, endTime: .seconds(2), language: .english, sourceText: "Yes.", isFinal: true
    )
    let microphone = TranscriptSegment(
        startTime: .zero, endTime: .seconds(2), language: .english, sourceText: "Yes.",
        isFinal: true, audioSource: .microphone
    )
    var duplicate = TranscriptSegment(
        startTime: .seconds(1), endTime: .seconds(2), language: .english, sourceText: "Yes.", isFinal: false
    )
    await store.merge(.segment(first))
    await store.merge(.segment(microphone))
    #expect(await store.merge(.segment(duplicate)) == [first, microphone])
    duplicate.isFinal = true
    #expect(await store.merge(.segment(duplicate)) == [duplicate, microphone])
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

private func recognize(
    _ text: String,
    detected: String?,
    mode: SourceLanguageMode = .automatic,
    chinese: ChineseScriptPreference = .simplified
) -> [TranscriptEvent] {
    MLXTranscription.finalEvents(
        text: text, detectedLanguage: detected, prompt: MLXPromptDefaults.transcription,
        configuration: TranscriptionConfiguration(sourceMode: mode, chineseScriptPreference: chinese),
        segmentID: UUID(), startTime: .seconds(1), endTime: .seconds(6)
    )
}

@Test func automaticLanguageFollowsEachUtteranceImmediately() {
    let events = recognize("Let's start.", detected: "English")
        + recognize("开始吧。", detected: "Chinese")
        + recognize("Thank you.", detected: "en")
    #expect(events.compactMap { $0.segment?.language } == [.english, .chineseSimplified, .english])
    #expect(recognize("Bonjour", detected: "French") == [.unsupportedLanguage])
    #expect(recognize("", detected: nil) == [.silence])
}

@Test func mixedUtterancesPreserveLanguageOrderAndChinesePreference() {
    for tag in ["English", "Chinese", "Chinese, English"] {
        let segments = recognize("开始吧。Let's start now,谢谢大家！", detected: tag, chinese: .traditional)
            .compactMap(\.segment)
        #expect(segments.map(\.language) == [.chineseTraditional, .english, .chineseTraditional])
        #expect(segments.map(\.sourceText) == ["开始吧。", "Let's start now,", "谢谢大家！"])
        #expect(segments.allSatisfy { $0.isFinal && $0.startTime == .seconds(1) && $0.endTime == .seconds(6) })
        #expect(Set(segments.map(\.id)).count == 3)
    }
}

@Test func mixedLanguageTranslationKeepsRepeatedPhrasesAndPassesThroughKorean() async {
    let events = recognize("Hello! 你好。안녕하세요. Hello!", detected: "English")
    let provider = TestTranslationProvider(id: .appleTranslation, prefix: "ko:")
    let store = SegmentStore()
    let scheduler = TranslationScheduler()
    for event in events {
        await store.merge(event, limit: .max)
        await scheduler.submit(event, target: .korean, primary: provider)
    }
    await scheduler.finish()
    for await update in scheduler.updates {
        guard case .translated(let id, let text, let final, _) = update else {
            Issue.record("Translation failed")
            continue
        }
        _ = await store.applyTranslation(segmentID: id, text: text, isFinal: final, limit: .max)
    }
    let visible = await store.visibleSegments(limit: .max)
    #expect(visible.map(\.language) == [.english, .chineseSimplified, .korean, .english])
    #expect(visible.compactMap(\.translatedText) == ["ko:Hello!", "ko:你好。", "안녕하세요.", "ko:Hello!"])
    #expect(await provider.calls == 3)
}

@Test func fixedInputAndEmbeddedNamesStayTogether() {
    let mixed = "Hello world. 你好。"
    let fixed = recognize(mixed, detected: nil, mode: .fixed(.english))
    #expect(fixed.count == 1 && fixed.first?.segment?.sourceText == mixed)
    for (text, tag) in [("今天用 OST 做字幕。", "Chinese"), ("東京で会いましょう。", "Japanese"),
                        ("버전 0.3.7을 설치합니다.", "Korean"), ("The time is 10:15.", "English")] {
        let events = recognize(text, detected: tag)
        #expect(events.count == 1 && events.first?.segment?.sourceText == text)
    }
    let japanese = recognize("See you. 明日会いましょう。", detected: "English")
    #expect(japanese.compactMap { $0.segment?.language } == [.english, .japanese])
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
    #expect(await fallback.preparations == 1)
    let working = TestTranslationProvider(id: .qwen3Translation, prefix: "primary:")
    await scheduler.submit(.segment(segment), target: .korean, primary: working, fallback: fallback)
    #expect(await iterator.next() == .translated(
        segmentID: segment.id, text: "primary:hello", isFinal: true, provider: .qwen3Translation
    ))
    #expect(await fallback.preparations == 1)
    await scheduler.finish()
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

@Test func burstOfFinalsSurvivesASlowProviderAndImmediateStop() async {
    let hold = AsyncStream<Void>.makeStream()
    let gate = Task { for await _ in hold.stream {} }
    let provider = TestTranslationProvider(id: .appleTranslation, prefix: "translated:", gate: gate)
    let scheduler = TranslationScheduler()
    let segments = (0..<8).map { index in
        TranscriptSegment(startTime: .seconds(index), language: .english,
                          sourceText: "Sentence \(index)", isFinal: true)
    }
    for segment in segments {
        await scheduler.submit(.segment(segment), target: .korean, primary: provider)
    }
    hold.continuation.finish()
    await scheduler.finish()
    var translated: [UUID] = []
    for await update in scheduler.updates {
        if case .translated(let id, _, true, _) = update { translated.append(id) }
    }
    #expect(translated.count == segments.count)
    #expect(Set(translated) == Set(segments.map(\.id)))
}

@Test func continuousSpeechProducesPreviewsBeforeTheSpeakerPauses() async throws {
    let provider = TestTranslationProvider(id: .appleTranslation, prefix: "translated:")
    let scheduler = TranslationScheduler()
    var preview = TranscriptSegment(startTime: .zero, language: .english, sourceText: "First", isFinal: false)
    for _ in 0..<6 {
        preview.sourceText += " word"
        await scheduler.submit(.segment(preview), target: .korean, primary: provider)
        try await Task.sleep(for: .milliseconds(150))
    }
    #expect(await provider.calls >= 1)
    #expect(await provider.calls < 6)
    await scheduler.finish()
}

@Test func stalePreviewCannotOverwriteACorrectedFinal() async {
    let store = SegmentStore()
    var segment = TranscriptSegment(startTime: .zero, language: .english,
                                    sourceText: "Tomorrow", translatedText: "내일", isFinal: false)
    await store.merge(.segment(segment))
    let preview = segment
    segment.sourceText = "Today"
    segment.translatedText = nil
    segment.isFinal = true
    let corrected = await store.merge(.segment(segment))
    #expect(corrected.last?.translatedText == nil)
    let latest = await store.merge(.segment(preview))
    #expect(latest.last == segment)
    let delayed = await store.applyTranslation(segmentID: segment.id, text: "내일", isFinal: false)
    #expect(delayed.last?.translatedText == nil)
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
    #expect(SubtitleExport(history, mode: .sourceOnly)?.text == (9_000..<10_000).map { "Final \($0)\n" }.joined())
    #expect(SubtitleExport(history, mode: .translationOnly)?.text == "Latest\n")
    await store.clear()
    #expect(await store.visibleSegments(limit: .max).isEmpty)
}

@Test(arguments: [
    TranscriptEvent.segment(TranscriptSegment(startTime: .zero, language: .english,
                                               sourceText: "Final", isFinal: true)),
    .discardPreview(UUID())
])
func fullTranscriptQueueKeepsFinalsAndRetractionsUnlessCancelled(event: TranscriptEvent) async throws {
    let (stream, output) = AsyncThrowingStream<TranscriptEvent, Error>.makeStream(bufferingPolicy: .bufferingOldest(1))
    await output.emit(.silence)
    await output.emit(.overload)
    let producer = Task { await output.emit(event) }
    var iterator = stream.makeAsyncIterator()
    #expect(try await iterator.next() == .silence)
    await producer.value
    let cancelled = Task { await output.emit(event) }
    cancelled.cancel()
    await cancelled.value
    output.finish()
    #expect(try await iterator.next() == event)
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
    let id = UUID()
    for index in 0..<60 {
        let segment = TranscriptSegment(id: id, startTime: .zero, language: .english,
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

@Test(.timeLimit(.minutes(1))) func sustainedBacklogDeliversAllConfirmedTranslations() async {
    let provider = TestTranslationProvider(id: .appleTranslation, prefix: "", delay: .milliseconds(10))
    let scheduler = TranslationScheduler()
    let consumer = Task {
        var texts: [String] = []
        for await update in scheduler.updates {
            if case .translated(_, let text, true, _) = update { texts.append(text) }
        }
        return texts
    }
    for index in 0..<60 {
        let segment = TranscriptSegment(startTime: .seconds(index), language: .english,
                                        sourceText: String(index), isFinal: true)
        await scheduler.submit(.segment(segment), target: .korean, primary: provider)
    }
    await scheduler.finish()
    #expect(await consumer.value.sorted() == (0..<60).map(String.init).sorted())
}
