import Foundation

struct AppleSpeechResultIdentityTracker {
    private var active: (range: Range<Duration>, id: UUID)?

    mutating func segmentID(for range: Range<Duration>, final: Bool) -> UUID {
        // SpeechTranscriber delivers phrases in order and can revise the current one.
        let id: UUID
        if let active, isCorrection(of: active.range, with: range) {
            id = active.id
        } else {
            id = UUID()
        }
        active = final ? nil : (range, id)
        return id
    }

    private func isCorrection(of previous: Range<Duration>, with current: Range<Duration>) -> Bool {
        if previous.lowerBound == current.lowerBound { return true }
        // A small overlap at a phrase boundary must not erase the previous preview.
        // Compare against the shorter range because a partial result can grow.
        let overlap = min(previous.upperBound, current.upperBound) - max(previous.lowerBound, current.lowerBound)
        let shorter = min(previous.upperBound - previous.lowerBound, current.upperBound - current.lowerBound)
        return overlap > .zero && overlap >= shorter / 2
    }
}
