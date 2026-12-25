import AVFoundation
import MLX
@testable import OSTCore
import OSTMLX
import XCTest

final class SortformerTests: XCTestCase {
    func testMissingModelFailsWithoutBlockingOrLeakingCacheLimit() async {
        let limit = Memory.cacheLimit
        let failure = expectation(description: "Loading failure")
        let session = SortformerSession(
            directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString),
            selection: .microphoneOnly,
            onWindow: { _ in XCTFail("No model was loaded") },
            onFailure: { failure.fulfill() }
        )
        XCTAssertNil(session.sink(for: .systemAudio))
        XCTAssertNotNil(session.sink(for: .microphone))
        await session.finish()
        await fulfillment(of: [failure], timeout: 5)
        XCTAssertEqual(Memory.cacheLimit, limit)
    }

    func testOverloadAndCancellationKeepCaptureClockAndRestoreCache() async throws {
        guard let path = ProcessInfo.processInfo.environment["OST_TEST_SORTFORMER_DIR"] else {
            throw XCTSkip("Set OST_TEST_SORTFORMER_DIR to the verified Sortformer model directory.")
        }
        let priorLimit = Memory.cacheLimit
        defer { Memory.cacheLimit = priorLimit }
        Memory.cacheLimit = 32 * 1_048_576
        for cancel in [true, false] {
            // Stall delivery of the first result, then overflow the 400-frame queue.
            let (gate, release) = AsyncStream<Void>.makeStream()
            let (windows, output) = AsyncStream<SpeakerWindow>.makeStream()
            let session = SortformerSession(
                directory: URL(fileURLWithPath: path), selection: .systemAudioOnly,
                onWindow: { window in
                    output.yield(window)
                    if window.start == .zero { for await _ in gate { break } }
                }, onFailure: { output.finish() }
            )
            let timeout = Task {
                try await Task.sleep(for: .seconds(60))
                output.finish()
                release.finish()
            }
            defer {
                release.finish()
                session.cancel()
                timeout.cancel()
            }
            let send = try XCTUnwrap(session.sink(for: .systemAudio))
            XCTAssertNil(session.sink(for: .microphone))
            let silence = [Float](repeating: 0, count: 320)
            func enqueue(_ frames: Range<Int>) {
                for i in frames { send(PCMChunk(samples: silence, startTime: .milliseconds(i * 20))) }
            }
            var iterator = windows.makeAsyncIterator()
            enqueue(0..<100)
            guard let first = await iterator.next() else { return XCTFail("Missing first window") }
            XCTAssertEqual(first.start, .zero)
            XCTAssertEqual(Memory.cacheLimit, 32 * 1_048_576)
            enqueue(100..<600)
            if cancel { session.cancel() }
            release.finish()
            await session.finish()
            output.finish()
            var starts = [Duration]()
            while let window = await iterator.next() { starts.append(window.start) }
            XCTAssertEqual(starts, cancel ? [] : [.seconds(4), .seconds(6), .seconds(8), .seconds(10)])
            XCTAssertEqual(Memory.cacheLimit, 32 * 1_048_576)
        }
    }

    // Opt in with a local model directory. No microphone, network, or recording required.
    func testStreamingClockAndMemoryOnBothInputs() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["OST_TEST_SORTFORMER_DIR"] else {
            throw XCTSkip("Set OST_TEST_SORTFORMER_DIR to the verified Sortformer model directory.")
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let file = try AVAudioFile(forReading: root.appending(path: ".build/checkouts/mlx-audio-swift/Tests/media/multi_speaker.wav"))
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: pcm)
        let channel = try XCTUnwrap(pcm.floatChannelData?[0])
        XCTAssertEqual(file.processingFormat.sampleRate, 16_000)
        guard pcm.frameLength > 0, pcm.frameLength.isMultiple(of: 320) else {
            return XCTFail("Expected a whole number of 20 ms frames")
        }
        let frames = stride(from: 0, to: Int(pcm.frameLength), by: 320).map {
            Array(UnsafeBufferPointer(start: channel + $0, count: 320))
        }
        let limit = Memory.cacheLimit
        let (stream, response) = AsyncStream<SpeakerWindow>.makeStream(bufferingPolicy: .bufferingNewest(2))
        let session = SortformerSession(
            directory: URL(fileURLWithPath: path), selection: .both,
            onWindow: { response.yield($0) }, onFailure: { response.finish() }
        )
        defer { session.cancel() }
        let system = try XCTUnwrap(session.sink(for: .systemAudio))
        let microphone = try XCTUnwrap(session.sink(for: .microphone))
        var iterator = stream.makeAsyncIterator()
        let minutes = max(1, Int(env["OST_TEST_SORTFORMER_MINUTES"] ?? "") ?? 1)
        var speakers: [AudioSource: Set<Int>] = [:]
        var baseline = 0
        let mib = 1_048_576
        let timeout = Task {
            try await Task.sleep(for: .seconds(120 * minutes))
            response.finish()
        }
        defer { timeout.cancel() }
        for batch in 0..<(30 * minutes) {
            for step in 0..<100 {
                let i = batch * 100 + step
                system(PCMChunk(samples: frames[i % frames.count], startTime: .milliseconds(i * 20)))
                microphone(PCMChunk(samples: frames[(i + 500) % frames.count], startTime: .milliseconds(i * 20 + 28_800_000)))
            }
            for source in [AudioSource.systemAudio, .microphone] {
                guard let result = await iterator.next() else { return XCTFail("Missing inference result") }
                let start = Duration.seconds(2 * batch + (source == .microphone ? 28_800 : 0))
                XCTAssertEqual(result.source, source)
                XCTAssertEqual(result.start, start)
                XCTAssertEqual(result.end, start + .seconds(2))
                for turn in result.turns {
                    XCTAssertGreaterThanOrEqual(turn.range.lowerBound, start)
                    XCTAssertLessThanOrEqual(turn.range.upperBound, result.end)
                    speakers[source, default: []].insert(turn.speaker)
                }
            }
            if batch == 15 { baseline = Memory.activeMemory }
            if batch > 15 {
                XCTAssertLessThan(Memory.activeMemory, baseline + 32 * mib)
                XCTAssertLessThan(Memory.cacheMemory, 128 * mib)
            }
        }
        let tailStart = Duration.seconds(60 * minutes)
        system(PCMChunk(samples: frames[0], startTime: tailStart))
        await session.finish()
        response.finish()
        let tail = await iterator.next()
        XCTAssertEqual(tail?.source, .systemAudio)
        XCTAssertEqual(tail?.start, tailStart)
        XCTAssertEqual(tail?.end, tailStart + .milliseconds(20))
        for source in AudioSource.allCases { XCTAssertGreaterThanOrEqual(speakers[source]?.count ?? 0, 2) }
        XCTAssertEqual(Memory.cacheLimit, limit)
    }
}
