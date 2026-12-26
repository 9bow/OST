import Foundation
import Combine
import OSTCore

struct SubtitleAvailability: Equatable {
    let canClear: Bool
    let hasTranscript: Bool
    let hasTranslation: Bool
    var canSave: Bool { hasTranscript || hasTranslation }

    init(_ segments: [TranscriptSegment]) {
        canClear = !segments.isEmpty
        hasTranscript = segments.contains { $0.isFinal && $0.sourceText.contains { !$0.isWhitespace } }
        hasTranslation = segments.contains { $0.confirmedTranslation?.contains { !$0.isWhitespace } == true }
    }
}

@MainActor
final class OverlayState: ObservableObject {
    // Pack retries and session files still need the original IDs after a visual clear.
    private var clearedIDs = Set<UUID>()
    var segments: [TranscriptSegment] = [] {
        didSet {
            visibleSegments = clearedIDs.isEmpty ? segments : segments.filter { !clearedIDs.contains($0.id) }
        }
    }
    @Published private(set) var visibleSegments: [TranscriptSegment] = [] {
        didSet {
            let finalized = visibleSegments.prefix(while: \.isFinal)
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
            let trailing = visibleSegments.dropFirst(finalizedCount)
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

    func clearSubtitles() {
        clearedIDs = Set(segments.map(\.id))
        visibleSegments = []
        detectedLanguage = nil
    }

    func clear() {
        clearedIDs.removeAll()
        segments.removeAll()
        detectedLanguage = nil
        isListening = false
        microphoneMode = nil
        statusText = "Waiting"
    }
}
