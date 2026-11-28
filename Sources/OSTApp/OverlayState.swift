import Foundation
import Combine
import OSTCore

@MainActor
final class OverlayState: ObservableObject {
    @Published var segments: [TranscriptSegment] = [] {
        didSet {
            let finalized = segments.prefix(while: \.isFinal)
            if !finalized.elementsEqual(oldValue.prefix(finalizedCount)) {
                groupedFinalized = DisplaySegmentGrouper.group(Array(finalized))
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
