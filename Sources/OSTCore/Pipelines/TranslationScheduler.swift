import Foundation

public enum TranslationUpdate: Sendable, Equatable {
    case translated(segmentID: UUID, text: String, isFinal: Bool, provider: ProviderID?)
    case failed(segmentID: UUID, isFinal: Bool, reason: String)
}

public actor TranslationScheduler {
    private struct Job {
        let id = UUID()
        let request: TranslationRequest
        let primary: any TranslationProvider
        let fallback: (any TranslationProvider)?
        let readyAt: ContinuousClock.Instant
    }

    public nonisolated let updates: AsyncStream<TranslationUpdate>
    private let continuation: AsyncStream<TranslationUpdate>.Continuation
    private let concurrencyLimit = 3
    private let queueLimit = 12
    private let clock = ContinuousClock()
    private var pending: [Job] = []
    private var finished = false
    private var wakeUpTask: Task<Void, Never>?
    // A cancelled provider can still be working. Keep its slot until it returns.
    private var running: [UUID: Task<Void, Never>] = [:]

    public init() {
        let pair = AsyncStream<TranslationUpdate>.makeStream(bufferingPolicy: .bufferingOldest(32))
        updates = pair.stream
        continuation = pair.continuation
    }

    public func submit(
        _ event: TranscriptEvent,
        target: SupportedLanguage,
        primary: any TranslationProvider,
        fallback: (any TranslationProvider)? = nil
    ) async {
        guard let segment = event.segment, !finished, !Task.isCancelled else { return }
        let request = TranslationRequest(
            segmentID: segment.id, sourceLanguage: segment.language, targetLanguage: target,
            sourceText: segment.sourceText, isFinal: segment.isFinal
        )
        var readyAt = clock.now + (segment.isFinal ? .zero : .milliseconds(500))
        for index in pending.indices.reversed() where pending[index].request.segmentID == segment.id {
            let previous = pending[index]
            if !segment.isFinal {
                guard !previous.request.isFinal else { return }
                if previous.request.targetLanguage == target, previous.request.sourceLanguage == segment.language {
                    if previous.request == request { return }
                    // Let the in-flight preview finish. Coalesce new words at the original deadline.
                    if running[previous.id] != nil { continue }
                    readyAt = previous.readyAt
                }
            }
            cancel(at: index)
        }

        if segment.language == target {
            await emit(.translated(segmentID: segment.id, text: segment.sourceText,
                                   isFinal: segment.isFinal, provider: nil), isFinal: segment.isFinal)
            return
        }

        while pending.count >= queueLimit {
            if let preview = pending.firstIndex(where: { !$0.request.isFinal }) {
                cancel(at: preview)
            } else {
                // Slow the producer instead of evicting an unrelated confirmed sentence.
                guard segment.isFinal, let task = running.values.first else { return }
                await task.value
                guard !finished, !Task.isCancelled else { return }
            }
        }
        let job = Job(request: request, primary: primary, fallback: fallback, readyAt: readyAt)
        if segment.isFinal, let firstPreview = pending.firstIndex(where: { !$0.request.isFinal }) {
            pending.insert(job, at: firstPreview)
        } else {
            pending.append(job)
        }
        startPending()
    }

    private func cancel(at index: Int) {
        running[pending.remove(at: index).id]?.cancel()
    }

    public func cancelAll() {
        wakeUpTask?.cancel()
        wakeUpTask = nil
        pending.removeAll()
        for task in running.values { task.cancel() }
    }

    public func finish() async {
        finished = true
        for index in pending.indices.reversed() where !pending[index].request.isFinal {
            cancel(at: index)
        }
        startPending()
        while let task = running.values.first { await task.value }
        continuation.finish()
    }

    private func startPending() {
        wakeUpTask?.cancel()
        wakeUpTask = nil
        let now = clock.now
        var deadline: ContinuousClock.Instant?
        for job in pending where running.count < concurrencyLimit && running[job.id] == nil {
            if !job.request.isFinal, pending.contains(where: {
                $0.request.segmentID == job.request.segmentID && running[$0.id] != nil
            }) { continue }
            if job.readyAt > now {
                deadline = min(deadline ?? job.readyAt, job.readyAt)
                continue
            }
            running[job.id] = Task {
                await translate(job)
                running[job.id] = nil
                pending.removeAll { $0.id == job.id }
                startPending()
            }
        }

        // Debouncing a preview does not reserve a provider slot.
        if running.count < concurrencyLimit, let deadline {
            wakeUpTask = Task { [clock] in
                try? await clock.sleep(until: deadline)
                guard !Task.isCancelled else { return }
                startPending()
            }
        }
    }

    private func translate(_ job: Job) async {
        let request = job.request
        do {
            try Task.checkCancellation()
            let result: TranslationResult
            do {
                result = try await job.primary.translate(request)
            } catch {
                try Task.checkCancellation()
                guard !(error is CancellationError), let fallback = job.fallback else { throw error }
                try await fallback.prepare(source: request.sourceLanguage, target: request.targetLanguage)
                try Task.checkCancellation()
                result = try await fallback.translate(request)
            }
            await emit(.translated(segmentID: request.segmentID, text: result.translatedText,
                                   isFinal: request.isFinal, provider: result.provider), isFinal: request.isFinal)
        } catch is CancellationError {
            return
        } catch {
            await emit(.failed(segmentID: request.segmentID, isFinal: request.isFinal,
                               reason: "번역을 완료하지 못했습니다."), isFinal: request.isFinal)
        }
    }

    private func emit(_ update: TranslationUpdate, isFinal: Bool) async {
        while !Task.isCancelled {
            guard case .dropped = continuation.yield(update), isFinal else { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
