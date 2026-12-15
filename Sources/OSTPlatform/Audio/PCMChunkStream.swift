import OSTCore

/// Frame converted mono PCM independently of the hardware callback size.
struct PCMChunkStream {
    private static let frameSize = 320 // 20 ms at 16 kHz
    private let output = AsyncStream<PCMChunk>.makeStream(bufferingPolicy: .bufferingNewest(100))
    private var partial: [Float] = []
    private var emittedSamples: Int64 = 0

    var stream: AsyncStream<PCMChunk> { output.stream }

    mutating func append(_ samples: [Float]) {
        var remaining = samples[...]
        while !remaining.isEmpty {
            let count = min(Self.frameSize - partial.count, remaining.count)
            partial.append(contentsOf: remaining.prefix(count))
            remaining = remaining.dropFirst(count)
            if partial.count == Self.frameSize { emit() }
        }
    }

    mutating func finish() {
        if !partial.isEmpty { emit() }
        output.continuation.finish()
    }

    private mutating func emit() {
        let start = Duration.seconds(Double(emittedSamples) / PCMConverter.outputSampleRate)
        output.continuation.yield(PCMChunk(samples: partial, startTime: start))
        emittedSamples += Int64(partial.count)
        partial = []
    }
}
