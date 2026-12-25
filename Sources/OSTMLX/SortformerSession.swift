import Foundation
import MLX
import MLXAudioVAD
import OSTCore

/// One serial worker owns the weights. The two inputs never share speaker state.
public final class SortformerSession: Sendable {
    private typealias Input = (source: AudioSource, chunk: PCMChunk)
    private let input: AsyncStream<Input>.Continuation
    private let worker: Task<Void, Never>
    private let selection: AudioInputSelection

    public init(
        directory: URL,
        selection: AudioInputSelection,
        onWindow: @escaping @Sendable (SpeakerWindow) async -> Void,
        onFailure: @escaping @Sendable () async -> Void
    ) {
        self.selection = selection
        // At most four seconds of both inputs. Transcription never waits for MLX.
        let (stream, continuation) = AsyncStream<Input>.makeStream(bufferingPolicy: .bufferingNewest(400))
        input = continuation
        worker = Task.detached(priority: .utility) {
            // MLX's free buffer cache is process-wide. Bound it while the single
            // capture session is active, respecting any smaller existing limit.
            let previousLimit = Memory.cacheLimit
            Memory.cacheLimit = min(previousLimit, 96 * 1024 * 1024)
            defer {
                continuation.finish()
                Memory.cacheLimit = previousLimit
                Memory.clearCache()
            }
            do {
                try Task.checkCancellation()
                let model = try SortformerModel.fromModelDirectory(directory)
                var buffers: [AudioSource: SpeakerAudioBuffer] = [:]
                var states: [AudioSource: StreamingState] = [:]

                func process(_ chunk: PCMChunk, source: AudioSource) async throws {
                    try Task.checkCancellation()
                    var state = states[source] ?? model.initStreamingState()
                    // Only the output timestamp offset uses this counter. Restart it
                    // per call to avoid accumulating padded frames and Float error.
                    state.framesProcessed = 0
                    var samples = chunk.samples
                    if samples.count < SpeakerAudioBuffer.windowSamples {
                        samples += repeatElement(0, count: SpeakerAudioBuffer.windowSamples - samples.count)
                    }
                    let (output, next) = try await model.feed(
                        chunk: MLXArray(samples), state: state, spkcacheMax: 188, fifoMax: 188
                    )
                    try Task.checkCancellation()
                    // Materialize compressed state so lazy graphs cannot retain prior windows.
                    eval(next.spkcache, next.spkcachePreds, next.fifo, next.fifoPreds, next.meanSilEmb, next.nSilFrames)
                    states[source] = next
                    var window = SpeakerWindow(source: source, chunk: chunk)
                    for turn in output.segments {
                        window.add(speaker: turn.speaker, from: turn.start, to: turn.end)
                    }
                    await onWindow(window)
                }

                for await (source, chunk) in stream {
                    try Task.checkCancellation()
                    if let window = buffers[source, default: SpeakerAudioBuffer()].append(chunk) {
                        try await process(window, source: source)
                    }
                }
                for source in AudioSource.allCases {
                    if let tail = buffers[source]?.flush() { try await process(tail, source: source) }
                }
            } catch {
                if !Task.isCancelled { await onFailure() }
            }
        }
    }

    public func sink(for source: AudioSource) -> SpeakerAudioSink? {
        guard selection.applies(to: source) else { return nil }
        return { [input] chunk in input.yield((source, chunk)) }
    }

    public func finish() async {
        input.finish()
        await worker.value
    }

    public func cancel() {
        worker.cancel()
        input.finish()
    }

    deinit { cancel() }
}
