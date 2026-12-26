import Foundation

public actor SegmentStore {
    private static let historyLimit = 1_000
    private var timelines: [AudioSource: SpeakerTimeline] = [:]
    private var finalized: [TranscriptSegment] = []
    private var volatile: [AudioSource: TranscriptSegment] = [:]

    public init() {}

    @discardableResult
    public func merge(_ event: TranscriptEvent, limit: Int = 3) -> [TranscriptSegment] {
        if case .discardPreview(let id) = event,
           let source = volatile.first(where: { $0.value.id == id })?.key {
            volatile[source] = nil
        }
        guard case .segment(var segment) = event else { return visibleSegments(limit: limit) }
        let source = segment.audioSource

        if segment.isFinal {
            if let timeline = timelines[source] {
                segment.speakerNumber = timeline.speaker(for: segment)
            }
            if let preview = volatile[source], preview.id == segment.id {
                segment = preservingTranslation(from: preview, in: segment)
                volatile[source] = nil
            }
            if let index = finalized.lastIndex(where: { $0.id == segment.id }) {
                // A text correction can outlive the short speaker history.
                let original = finalized[index]
                if segment.speakerNumber == nil, original.audioSource == source,
                   original.startTime == segment.startTime, original.endTime == segment.endTime {
                    segment.speakerNumber = original.speakerNumber
                }
                finalized[index] = preservingTranslation(from: original, in: segment)
            } else if let lastIndex = duplicateIndex(for: segment) {
                finalized[lastIndex] = preservingTranslation(from: finalized[lastIndex], in: segment)
            } else {
                if finalized.count == Self.historyLimit { finalized.removeFirst() }
                finalized.append(segment)
            }
        } else {
            if finalized.contains(where: { $0.id == segment.id }) {
                return visibleSegments(limit: limit)
            }
            if duplicateIndex(for: segment) != nil {
                return visibleSegments(limit: limit)
            }
            if let current = volatile[source],
               current.id != segment.id,
               current.startTime > segment.startTime {
                return visibleSegments(limit: limit)
            }
            if let existing = volatile[source], existing.id == segment.id {
                volatile[source] = preservingTranslation(from: existing, in: segment)
            } else {
                volatile[source] = segment
            }
        }
        return visibleSegments(limit: limit)
    }

    public func applyTranslation(
        segmentID: UUID,
        text: String,
        isFinal: Bool? = nil,
        limit: Int = 3
    ) -> [TranscriptSegment] {
        if isFinal != true, let source = volatile.first(where: { $0.value.id == segmentID })?.key {
            volatile[source]?.translatedText = text
        } else if isFinal != false, let index = finalized.lastIndex(where: { $0.id == segmentID }) {
            finalized[index].translatedText = text
            finalized[index].translationIsPreview = false
        }
        return visibleSegments(limit: limit)
    }

    public func visibleSegments(limit: Int = 3) -> [TranscriptSegment] {
        guard limit > 0 else { return [] }
        let previews = volatile.values.sorted {
            if $0.startTime != $1.startTime { return $0.startTime < $1.startTime }
            return $0.audioSource.rawValue < $1.audioSource.rawValue
        }.suffix(limit)
        let finalizedTail = finalized.suffix(max(0, limit - previews.count))
        return Array(finalizedTail) + previews
    }

    /// A late speaker decision updates existing rows without submitting text again.
    public func applySpeakers(_ window: SpeakerWindow) -> [TranscriptSegment]? {
        timelines[window.source, default: SpeakerTimeline()].append(window)
        var changed = false
        for index in finalized.indices where finalized[index].audioSource == window.source {
            let segment = finalized[index]
            guard segment.speakerNumber == nil, let end = segment.endTime,
                  end > window.start, window.covers(through: end),
                  let speaker = timelines[window.source]?.speaker(for: segment) else { continue }
            finalized[index].speakerNumber = speaker
            changed = true
        }
        return changed ? visibleSegments(limit: .max) : nil
    }

    public func clear() {
        timelines.removeAll()
        finalized.removeAll(keepingCapacity: false)
        volatile.removeAll(keepingCapacity: false)
    }

    private func preservingTranslation(
        from existing: TranscriptSegment,
        in replacement: TranscriptSegment
    ) -> TranscriptSegment {
        guard replacement.translatedText == nil, let translation = existing.translatedText,
              existing.language == replacement.language,
              !replacement.isFinal || existing.sourceText == replacement.sourceText else { return replacement }
        var replacement = replacement
        replacement.translatedText = translation
        replacement.translationIsPreview = !existing.isFinal || existing.translationIsPreview
        return replacement
    }

    private func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func duplicateIndex(for segment: TranscriptSegment) -> Int? {
        guard let index = finalized.lastIndex(where: { $0.audioSource == segment.audioSource }) else { return nil }
        let previous = finalized[index]
        if let first = previous.speakerNumber, let next = segment.speakerNumber, first != next { return nil }
        // Different speakers can give the same reply before their labels arrive.
        // Apply the same half-overlap rule as Speech to fully timed phrases.
        if previous.startTime != segment.startTime {
            if let a = previous.endTime, let b = segment.endTime {
                let overlap = min(a, b) - max(previous.startTime, segment.startTime)
                let shorter = min(a - previous.startTime, b - segment.startTime)
                guard overlap > .zero, overlap >= shorter / 2 else { return nil }
            } else {
                guard previous.startTime < (segment.endTime ?? segment.startTime),
                      segment.startTime < (previous.endTime ?? previous.startTime) else { return nil }
            }
        }
        guard previous.language == segment.language,
              normalized(previous.sourceText) == normalized(segment.sourceText) else { return nil }
        return index
    }
}
