import Foundation

/// Called on the provider's audio path. Enqueue only, never wait for inference.
public typealias SpeakerAudioSink = @Sendable (PCMChunk) -> Void

/// Capture emits 20 ms frames. Combine contiguous frames separately per input.
public struct SpeakerAudioBuffer: Sendable {
    public static let windowSamples = 32_000
    private var start = Duration.zero
    private var samples: [Float] = []

    public init() {}

    public mutating func append(_ chunk: PCMChunk) -> PCMChunk? {
        guard chunk.sampleRate == 16_000, !chunk.samples.isEmpty,
              chunk.samples.count <= Self.windowSamples else { return nil }
        let expected = start + .seconds(Double(samples.count) / 16_000)
        if chunk.startTime < expected - .microseconds(1) || chunk.startTime > expected + .microseconds(1)
            || samples.count + chunk.samples.count > Self.windowSamples {
            // A dropped frame must not compress the timeline across the gap.
            samples.removeAll(keepingCapacity: true)
        }
        if samples.isEmpty { start = chunk.startTime }
        samples.append(contentsOf: chunk.samples)
        return samples.count == Self.windowSamples ? flush() : nil
    }

    public mutating func flush() -> PCMChunk? {
        guard !samples.isEmpty else { return nil }
        defer { samples = [] }
        return PCMChunk(samples: samples, startTime: start)
    }
}

/// One model call. Times in the model output are relative to this PCM window.
public struct SpeakerWindow: Sendable {
    public let source: AudioSource
    let start: Duration
    let end: Duration
    private(set) var turns: [(speaker: Int, range: Range<Duration>)] = []

    public init(source: AudioSource, chunk: PCMChunk) {
        self.source = source
        start = chunk.startTime
        end = start + .seconds(Double(chunk.samples.count) / chunk.sampleRate)
    }

    // Converting sample offsets separately and adding a duration can differ by
    // a few floating-point ticks. One microsecond is well below one 16 kHz sample.
    func covers(through time: Duration) -> Bool {
        time <= end + .microseconds(1)
    }

    public mutating func add(speaker: Int, from: Float, to: Float) {
        guard (0..<4).contains(speaker), from.isFinite, to.isFinite else { return }
        // Sortformer emits 80 ms frames and can include a padded final frame.
        let lower = start + .milliseconds(Double(max(0, from) * 1000).rounded())
        let upper = min(end, start + .milliseconds(Double(to * 1000).rounded()))
        guard lower < upper else { return }
        turns.append((speaker + 1, lower..<upper))
    }
}

struct SpeakerTimeline {
    // Longer than the 15 s utterance limit, with room for transcription delay.
    static let windowLimit = 16
    private(set) var windows: [SpeakerWindow] = []

    mutating func append(_ window: SpeakerWindow) {
        if windows.count == Self.windowLimit { windows.removeFirst() }
        windows.append(window)
    }

    func speaker(for segment: TranscriptSegment) -> Int? {
        guard segment.isFinal, let end = segment.endTime, segment.startTime < end,
              !windows.isEmpty else { return nil }
        var cursor = segment.startTime
        var durations = [Int: Duration]()
        for window in windows where window.end > cursor && window.start < end {
            guard window.start <= cursor + .microseconds(1) else { return nil }
            for turn in window.turns {
                let overlap = min(end, turn.range.upperBound) - max(cursor, turn.range.lowerBound)
                if overlap > .zero { durations[turn.speaker, default: .zero] += overlap }
            }
            cursor = window.end
        }
        // The next received window may start after this segment ends. The
        // preceding audio cannot identify a speaker in that missing interval.
        guard cursor + .microseconds(1) >= end else { return nil }
        // Ignore trailing silence, but abstain on very short or competing voices.
        guard let best = durations.max(by: { $0.value < $1.value }),
              best.value + .microseconds(1) >= .milliseconds(240),
              best.value * 4 >= durations.values.reduce(.zero, +) * 3 else { return nil }
        return best.key
    }
}
