import Darwin
import Foundation

// Compile this isolated test with the OSTCore sources listed in docs/manual-qa.md.
@main
struct LongSessionTest {
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = SessionLogWriter()
        let store = SegmentStore()
        let urls = try await writer.start(directory: directory)
        var warmPeak = 0
        let samples = [Float](repeating: 0, count: 32_000)

        for index in 1...100_000 {
            let start = Duration.seconds((index - 1) / 2 * 2)
            let segment = TranscriptSegment(
                startTime: start, endTime: start + .seconds(2), language: .english,
                sourceText: "Transcript \(index).", isFinal: true,
                audioSource: index.isMultiple(of: 2) ? .microphone : .systemAudio
            )
            let text = "번역 \(index)."
            await store.merge(.segment(segment), limit: .max)
            _ = await store.applyTranslation(segmentID: segment.id, text: text, limit: .max)
            var speakers = SpeakerWindow(
                source: segment.audioSource, chunk: PCMChunk(samples: samples, startTime: start)
            )
            speakers.add(speaker: index % 4, from: 0, to: 2.08)
            guard let visible = await store.applySpeakers(speakers),
                  let last = visible.last, last.id == segment.id,
                  last.translatedText == text, last.speakerNumber == index % 4 + 1 else {
                preconditionFailure("Speaker update lost a segment or its translation")
            }
            try await writer.recordTranscript(id: segment.id, text: segment.sourceText, audioSource: segment.audioSource)
            try await writer.recordTranslation(id: segment.id, text: text)

            if index.isMultiple(of: 10_000) {
                var usage = rusage()
                precondition(getrusage(RUSAGE_SELF, &usage) == 0)
                let peak = usage.ru_maxrss
                print("\(index) segments, \(visible.count) retained, peak RSS \(Double(peak) / 1_048_576) MiB")
                precondition(visible.count == 1_000)
                if index == 20_000 { warmPeak = peak }
                if index == 100_000 {
                    // The in-memory index grew by over 8 MiB after warm-up on the test Mac.
                    precondition(peak - warmPeak < 6 * 1_048_576, "Memory growth exceeded the regression budget")
                }
            }
        }
        await writer.finish()
        for file in [urls.transcript, urls.translation] {
            var count = 0
            for try await _ in file.lines { count += 1 }
            precondition(count == 100_000, "Incomplete session file")
            print("\(count) saved lines in \(file.lastPathComponent)")
        }
    }
}
