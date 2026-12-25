import Foundation
import NaturalLanguage

public struct EndpointDetector: Sendable {
    public enum Event: Sendable, Equatable {
        case idle
        case speechStarted
        case speechContinued
        case endpoint
    }

    private let amplitudeThreshold: Float
    private let requiredSilentSamples: Int
    private let maximumUtteranceSamples: Int
    private var active = false
    private var utteranceSamples = 0
    private var silentSamples = 0

    public init(
        sampleRate: Double = 16_000,
        amplitudeThreshold: Float = 0.005,
        silenceDuration: Double = 0.8,
        maximumUtteranceDuration: Double = 15
    ) {
        precondition(sampleRate > 0)
        precondition(amplitudeThreshold >= 0)
        precondition(silenceDuration > 0)
        precondition(maximumUtteranceDuration > 0)
        self.amplitudeThreshold = amplitudeThreshold
        requiredSilentSamples = max(1, Int((sampleRate * silenceDuration).rounded()))
        maximumUtteranceSamples = max(1, Int((sampleRate * maximumUtteranceDuration).rounded()))
    }

    public mutating func observe(_ samples: [Float]) -> Event {
        guard !samples.isEmpty else { return active ? .speechContinued : .idle }
        let meanSquare = samples.reduce(Float.zero) { partial, sample in
            partial + sample * sample
        } / Float(samples.count)
        let isSpeech = sqrt(meanSquare) >= amplitudeThreshold

        if !active {
            guard isSpeech else { return .idle }
            active = true
            utteranceSamples = samples.count
            silentSamples = 0
            if utteranceSamples >= maximumUtteranceSamples {
                reset()
                return .endpoint
            }
            return .speechStarted
        }

        utteranceSamples += samples.count
        silentSamples = isSpeech ? 0 : silentSamples + samples.count
        if silentSamples >= requiredSilentSamples || utteranceSamples >= maximumUtteranceSamples {
            reset()
            return .endpoint
        }
        return .speechContinued
    }

    public mutating func reset() {
        active = false
        utteranceSamples = 0
        silentSamples = 0
    }
}

public struct SpeechTextTiming: Sendable {
    let characters: Range<Int>
    let audio: Range<Duration>

    public init(characters: Range<Int>, audio: Range<Duration>) {
        self.characters = characters
        self.audio = audio
    }
}

public struct ProgressiveSentenceSegmenter: Sendable {
    private var activeRawID: UUID?
    private var pending: TranscriptSegment?
    private var pendingHasTiming = false
    private var committed: [(segment: TranscriptSegment, endOffset: Int)] = []
    private var skippedCharacters = 0
    private var latestCharacterCount = 0

    public init() {}

    public mutating func observe(_ raw: TranscriptSegment) -> [TranscriptSegment] {
        events(for: raw).compactMap(\.segment)
    }

    public mutating func events(
        for raw: TranscriptSegment, timings: [SpeechTextTiming] = []
    ) -> [TranscriptEvent] {
        var output: [TranscriptEvent] = []
        if activeRawID != raw.id {
            if let previous = finalize(at: raw.startTime) {
                output.append(.segment(previous))
            }
            reset()
            activeRawID = raw.id
        }

        // A cumulative result can revise words or insert punctuation before the
        // preview. Match recent sentences by content before slicing off the tail.
        var rest = raw.sourceText.dropFirst(skippedCharacters)
        var offset = skippedCharacters
        for index in committed.indices {
            let previous = committed[index].segment.sourceText
            let text = rest.drop(while: \.isWhitespace)
            guard !text.isEmpty else { break }
            let sentence: Substring
            let tail = text.dropFirst(previous.count)
            let extendsWord = raw.language == .english && previous.last?.isLetter == true
                && tail.first?.isLetter == true
            if text.hasPrefix(previous), !extendsWord {
                let punctuation = tail.prefix { ".?!。？！,，、".contains($0) }
                sentence = text[..<punctuation.endIndex]
            } else {
                let revised = Self.sentences(in: String(text))
                guard let first = revised.first, raw.isFinal || revised.count > 1 else { return output }
                sentence = first
            }
            offset += rest.prefix(while: \.isWhitespace).count + sentence.count
            rest = text.dropFirst(sentence.count)
            committed[index].endOffset = offset
            if previous != sentence {
                committed[index].segment.sourceText = String(sentence)
                if let audio = Self.audioRange(for: (offset - sentence.count)..<offset, in: timings) {
                    committed[index].segment.startTime = audio.lowerBound
                    committed[index].segment.endTime = audio.upperBound
                }
                output.append(.segment(committed[index].segment))
            }
        }

        latestCharacterCount = offset + rest.count
        let sentences = Self.sentences(in: String(rest))
        if sentences.isEmpty, let pending {
            output.append(.discardPreview(pending.id))
            self.pending = nil
        }
        for (index, sentence) in sentences.enumerated() {
            let final = raw.isFinal || index < sentences.count - 1
            let startOffset = offset + rest.prefix(while: \.isWhitespace).count
            let range = startOffset..<(startOffset + sentence.count)
            // A single Speech result can contain sentences from different speakers.
            let audio = Self.audioRange(for: range, in: timings)
            let segment = TranscriptSegment(
                id: pending?.id ?? UUID(),
                startTime: audio?.lowerBound ?? pending?.startTime ?? committed.last?.segment.endTime ?? raw.startTime,
                endTime: audio?.upperBound ?? raw.endTime,
                language: raw.language,
                sourceText: String(sentence),
                isFinal: final,
                audioSource: raw.audioSource
            )
            output.append(.segment(segment))
            if final {
                offset = range.upperBound
                rest = rest.drop(while: \.isWhitespace).dropFirst(sentence.count)
                commit(segment, endOffset: offset)
            } else {
                pending = segment
                pendingHasTiming = audio != nil
            }
        }
        if raw.isFinal { reset() }
        return output
    }

    public mutating func finalize(at endTime: Duration) -> TranscriptSegment? {
        guard var segment = pending else { return nil }
        segment.isFinal = true
        if !pendingHasTiming { segment.endTime = endTime }
        commit(segment, endOffset: latestCharacterCount)
        return segment
    }

    public mutating func reset() {
        self = Self()
    }

    private mutating func commit(_ segment: TranscriptSegment, endOffset: Int) {
        pending = nil
        // Keep a short correction window even if the provider never resets its raw ID.
        if committed.count == 4 { skippedCharacters = committed.removeFirst().endOffset }
        committed.append((segment, endOffset))
    }

    private static func audioRange(for range: Range<Int>, in timings: [SpeechTextTiming]) -> Range<Duration>? {
        guard let first = timings.first(where: { $0.characters.overlaps(range) }),
              let last = timings.last(where: { $0.characters.overlaps(range) }),
              first.audio.lowerBound < last.audio.upperBound else { return nil }
        return first.audio.lowerBound..<last.audio.upperBound
    }

    private static func sentences(in text: String) -> [Substring] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = trimmed
        var sentences: [Substring] = []
        tokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { range, _ in
            let sentence = trimmed[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty { sentences.append(sentence[...]) }
            return true
        }
        return sentences.isEmpty ? [trimmed[...]] : sentences
    }
}
