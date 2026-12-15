import Foundation
import Combine
import OSTCore

@MainActor
final class OverlayState: ObservableObject {
    @Published var segments: [TranscriptSegment] = [] {
        didSet {
            let finalized = segments.prefix(while: \.isFinal)
            var common = 0
            while common < min(finalized.count, finalizedCount), finalized[common] == oldValue[common] {
                common += 1
            }
            if common != finalizedCount || common != finalized.count {
                // A correction to the last group can join it to the preceding group.
                if let previous = groupedFinalized.dropLast().last,
                   let start = finalized.prefix(common).lastIndex(where: { $0.id == previous.id }) {
                    groupedFinalized.removeLast(2)
                    groupedFinalized += DisplaySegmentGrouper.group(Array(finalized[start...]))
                } else {
                    groupedFinalized = DisplaySegmentGrouper.group(Array(finalized))
                }
                finalizedCount = finalized.count
            }
            let trailing = segments.dropFirst(finalizedCount)
            groupedSegments = groupedFinalized + DisplaySegmentGrouper.group(Array(trailing))
        }
    }
    @Published var statusText = "Waiting"
    @Published var detectedLanguage: SupportedLanguage?
    @Published var isListening = false
    @Published var microphoneMode: MicrophoneMode?

    private var finalizedCount = 0
    private var groupedFinalized: [TranscriptSegment] = []
    private(set) var groupedSegments: [TranscriptSegment] = []

    func clear() {
        segments.removeAll()
        detectedLanguage = nil
        isListening = false
        microphoneMode = nil
        statusText = "Waiting"
    }
}
