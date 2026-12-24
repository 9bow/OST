import Foundation

public enum MLXTranscription {
    public static func finalEvents(
        text: String,
        detectedLanguage: String?,
        prompt: String,
        configuration: TranscriptionConfiguration,
        segmentID: UUID,
        startTime: Duration,
        endTime: Duration
    ) -> [TranscriptEvent] {
        let language: SupportedLanguage
        let chinese = configuration.chineseScriptPreference.language
        switch configuration.sourceMode {
        case .fixed(let fixed):
            language = fixed
        case .automatic:
            // MLX returns one label per utterance or comma-separated labels across chunks.
            guard let first = detectedLanguage?.split(separator: ",").first else {
                return text.isEmpty ? [.silence] : [.unsupportedLanguage]
            }
            switch first.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "en", "english": language = .english
            case "zh", "chinese", "mandarin": language = chinese
            case "ja", "japanese": language = .japanese
            case "ko", "korean": language = .korean
            default: return text.isEmpty ? [.silence] : [.unsupportedLanguage]
            }
        }
        let clean = MLXModelOutputSanitizer.transcription(text, prompt: prompt, language: language)
        guard !clean.isEmpty else { return [.silence] }
        let parts = configuration.sourceMode == .automatic
            ? split(clean, detected: language, chinese: chinese)
            : [(language, clean)]
        // ASR supplies timing for the whole utterance only. Keep that range and
        // give each translation its own ID, in spoken order.
        return parts.enumerated().map { index, part in
            .segment(TranscriptSegment(
                id: index == 0 ? segmentID : UUID(), startTime: startTime, endTime: endTime,
                language: part.0, sourceText: part.1, isFinal: true
            ))
        }
    }

    private static func split(
        _ text: String, detected: SupportedLanguage, chinese: SupportedLanguage
    ) -> [(SupportedLanguage, String)] {
        // Keep digits and punctuation with the surrounding text. Kana and adjacent
        // kanji form one Japanese phrase even when the ASR label is English.
        let words = text.matches(of: /(\p{sc=Latin}+(?:[ '-]+\p{sc=Latin}+)*)|(\p{sc=Hangul}+)|[\p{sc=Han}\p{sc=Hiragana}\p{sc=Katakana}]+/)
        var parts: [(SupportedLanguage, String)] = []
        var start = text.startIndex
        var current: SupportedLanguage?
        for (index, word) in words.enumerated() {
            let next: SupportedLanguage
            if let latin = word.1 {
                // Preserve a single name or acronym inside a non-English phrase.
                if index > 0, index + 1 < words.count, words[index - 1].1 == nil,
                   words[index + 1].1 == nil, !latin.contains(" "),
                   !text[words[index - 1].range.upperBound..<words[index + 1].range.lowerBound]
                        .contains(where: { ".!?。！？".contains($0) }) { continue }
                next = .english
            } else if word.2 != nil {
                next = .korean
            } else {
                next = detected == .japanese || word.0.contains(/[\p{sc=Hiragana}\p{sc=Katakana}]/)
                    ? .japanese : chinese
            }
            if let current, current != next {
                parts.append((current, text[start..<word.range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)))
                start = word.range.lowerBound
            }
            current = next
        }
        guard !parts.isEmpty, let current else { return [(detected, text)] }
        parts.append((current, String(text[start...])))
        return parts
    }
}
