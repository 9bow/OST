import OSTCore

/// Frame converted mono PCM independently of the hardware callback size.
struct PCMChunkStream {
    private static let frameSize = 320 // 20 ms at 16 kHz
    private let output = AsyncStream<PCMChunk>.makeStream(bufferingPolicy: .bufferingNewest(100))
    private var partial: [Float] = []
    private var emittedSamples: Int64 = 0
    private let boostQuietAudio: Bool
    private var recentLevel: Float = 0

    init(boostQuietAudio: Bool = false) {
        self.boostQuietAudio = boostQuietAudio
    }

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
        if boostQuietAudio { boostQuietFrame() }
        let start = Duration.seconds(Double(emittedSamples) / PCMConverter.outputSampleRate)
        output.continuation.yield(PCMChunk(samples: partial, startTime: start))
        emittedSamples += Int64(partial.count)
        partial = []
    }

    private mutating func boostQuietFrame() {
        let power = partial.reduce(Float.zero) { $0 + $1 * $1 }
        let rms = (power / Float(partial.count)).squareRoot()
        // Follow louder speech immediately and let its level decay over several
        // 20 ms frames so quiet syllables aren't boosted between louder ones.
        recentLevel = max(rms, recentLevel * 0.92)
        guard recentLevel >= 0.001, recentLevel < 0.015 else { return }
        let gain = min(6, 0.015 / recentLevel)
        for index in partial.indices {
            partial[index] *= gain
        }
    }
}
