@preconcurrency import AVFoundation
import OSTCore
@testable import OSTPlatform
import Testing

@Test(arguments: QuietAudioBoost.allCases, AudioSource.allCases)
func quietAudioBoostReachesEndpointDetectionOnlyForSelectedInputs(mode: QuietAudioBoost, source: AudioSource) async throws {
    let selected = mode == .both || (source == .microphone ? mode == .microphoneOnly : mode == .systemAudioOnly)
    var audio = PCMChunkStream(boostQuietAudio: mode.applies(to: source))
    let quiet: [Float] = (0..<320).map { $0.isMultiple(of: 2) ? 0.002 : -0.002 }
    audio.append(Array(quiet.prefix(120)))
    audio.append(Array(quiet.dropFirst(120)))
    audio.append([Float](repeating: 0, count: 320))
    audio.finish()

    var iterator = audio.stream.makeAsyncIterator()
    let first = await iterator.next()
    let second = await iterator.next()
    let speech = try #require(first)
    let silence = try #require(second)
    #expect(speech.startTime == .zero)
    #expect(silence.startTime == .milliseconds(20))
    #expect(silence.samples.allSatisfy { $0 == 0 })
    if selected {
        #expect(speech.samples == quiet.map { $0 * 6 })
    } else {
        #expect(speech.samples == quiet)
    }
    var detector = EndpointDetector(silenceDuration: 0.02)
    #expect(detector.observe(speech.samples) == (selected ? .speechStarted : .idle))
    #expect(detector.observe(silence.samples) == (selected ? .endpoint : .idle))
}

@Test func quietAudioBoostPreservesNormalAudioAndRecoversAfterLoudFrames() async throws {
    var audio = PCMChunkStream(boostQuietAudio: true)
    let noise = [Float](repeating: 0.0001, count: 320)
    let normal = [Float](repeating: 0.08, count: 320)
    let quiet = [Float](repeating: 0.003, count: 320)
    audio.append(noise + quiet + normal + quiet)
    audio.append([Float](repeating: 0, count: 320 * 50))
    audio.append(Array(quiet.prefix(17)))
    audio.finish()
    var frames: [PCMChunk] = []
    for await chunk in audio.stream { frames.append(chunk) }
    try #require(frames.count == 55)
    #expect(frames[0].samples == noise)
    #expect(frames[1].samples.allSatisfy { abs($0 - 0.015) < 0.000001 })
    #expect(frames[2].samples == normal)
    #expect(frames[3].samples == quiet)
    let tail = try #require(frames.last)
    #expect(tail.samples.count == 17)
    #expect(tail.samples.allSatisfy { abs($0 - 0.015) < 0.000001 })
}

@Test func convertedStreamKeepsShortBurstsAndFlushesTheLastPartialFrame() async {
    var audio = PCMChunkStream()
    let samples = (0..<16_117).map(Float.init)
    for start in stride(from: 0, to: samples.count, by: 173) {
        audio.append(Array(samples[start...].prefix(173)))
    }
    audio.finish()

    var received: [Float] = []
    for await chunk in audio.stream {
        #expect(chunk.startTime == .seconds(Double(received.count) / chunk.sampleRate))
        #expect(chunk.samples.count == min(320, samples.count - received.count))
        received += chunk.samples
    }
    #expect(received == samples)
}

@Test func overloadedAudioStreamKeepsOnlyTheLastTwoSecondsWithOriginalTimestamps() async {
    var audio = PCMChunkStream()
    audio.append([Float](repeating: 0, count: 48_000))
    audio.finish()
    var iterator = audio.stream.makeAsyncIterator()
    let first = await iterator.next()
    #expect(first?.startTime == .seconds(1))
    var total = first?.samples.count ?? 0
    while let chunk = await iterator.next() { total += chunk.samples.count }
    #expect(total == 32_000)
}

@Test func ringBufferIsBoundedAndWraps() {
    let ring = AudioSampleRingBuffer(capacity: 5)
    let first: [Float] = [1, 2, 3, 4]
    _ = first.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: $0.count) }
    #expect(ring.read(maxCount: 3) == [1, 2, 3])
    let second: [Float] = [5, 6, 7, 8, 9]
    _ = second.withUnsafeBufferPointer { ring.write($0.baseAddress!, count: $0.count) }
    #expect(ring.read(maxCount: 8) == [4, 5, 6, 7, 8])
    #expect(ring.droppedSampleCount == 1)
}

@Test func converterProducesMono16kPCM() throws {
    let description = AudioStreamBasicDescription(
        mSampleRate: 48_000,
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
        mBytesPerPacket: 4,
        mFramesPerPacket: 1,
        mBytesPerFrame: 4,
        mChannelsPerFrame: 1,
        mBitsPerChannel: 32,
        mReserved: 0
    )
    let converter = try PCMConverter(inputStreamDescription: description)
    let input = [Float](repeating: 0.25, count: 4_800)
    let outputs = try (0..<10).map { _ in try converter.convert(input) }

    #expect(outputs.allSatisfy { !$0.isEmpty })
    #expect(abs(outputs.reduce(0) { $0 + $1.count } - 16_000) < 512)
}

@Test func converterContinuesAcrossAudioChunks() throws {
    let description = AudioStreamBasicDescription(
        mSampleRate: 48_000,
        mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
        mBytesPerPacket: 4,
        mFramesPerPacket: 1,
        mBytesPerFrame: 4,
        mChannelsPerFrame: 1,
        mBitsPerChannel: 32,
        mReserved: 0
    )
    let converter = try PCMConverter(inputStreamDescription: description)
    let input = [Float](repeating: 0.25, count: 4_800)

    let first = try converter.convert(input)
    let second = try converter.convert(input)

    #expect(!first.isEmpty)
    #expect(abs(second.count - 1_600) < 128)
}

@Test(arguments: [16_000.0, 44_100, 48_000, 96_000])
func converterHandlesSmallerChunksAfterBufferGrowth(sampleRate: Double) throws {
    let format = try #require(AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false
    ))
    let converter = try PCMConverter(inputStreamDescription: format.streamDescription.pointee)
    let first = try converter.convert([Float](repeating: 0.25, count: 4_096))
    let firstSnapshot = first.map(\.bitPattern)
    let small = try converter.convert([Float](repeating: 0, count: 480))
    let expectedFrames = Int((480 * PCMConverter.outputSampleRate / sampleRate).rounded())

    #expect(!first.isEmpty)
    #expect(abs(small.count - expectedFrames) <= 1)
    #expect(first.map(\.bitPattern) == firstSnapshot)
    #expect(try converter.convert([]).isEmpty)
}
