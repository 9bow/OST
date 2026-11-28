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
    }

    public nonisolated let updates: AsyncStream<TranslationUpdate>
    private let continuation: AsyncStream<TranslationUpdate>.Continuation
    private let limit = 3
    private var pending: [Job] = []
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
        guard let segment = event.segment else { return }
        if let previous = pending.firstIndex(where: { $0.request.segmentID == segment.id }) {
            cancel(at: previous)
        }

        if segment.language == target {
            await emit(.translated(segmentID: segment.id, text: segment.sourceText,
                                   isFinal: segment.isFinal, provider: nil), isFinal: segment.isFinal)
            return
        }

        if pending.count == limit {
            cancel(at: pending.firstIndex { !$0.request.isFinal } ?? 0)
        }
        let request = TranslationRequest(
            segmentID: segment.id, sourceLanguage: segment.language, targetLanguage: target,
            sourceText: segment.sourceText, isFinal: segment.isFinal
        )
        pending.append(Job(request: request, primary: primary, fallback: fallback))
        startPending()
    }

    private func cancel(at index: Int) {
        running[pending.remove(at: index).id]?.cancel()
    }

    public func cancelAll() {
        pending.removeAll()
        for task in running.values { task.cancel() }
    }

    public func finish() async {
        cancelAll()
        continuation.finish()
        let tasks = Array(running.values)
        for task in tasks { await task.value }
    }

    private func startPending() {
        for job in pending where running.count < limit && running[job.id] == nil {
            running[job.id] = Task {
                await translate(job)
                running[job.id] = nil
                pending.removeAll { $0.id == job.id }
                startPending()
            }
        }
    }

    private func translate(_ job: Job) async {
        let request = job.request
        do {
            if !request.isFinal { try await Task.sleep(for: .milliseconds(500)) }
            try Task.checkCancellation()
            let result: TranslationResult
            do {
                result = try await job.primary.translate(request)
            } catch {
                try Task.checkCancellation()
                guard !(error is CancellationError), let fallback = job.fallback else { throw error }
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
