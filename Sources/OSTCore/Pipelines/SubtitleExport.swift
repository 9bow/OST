import Foundation

public struct SubtitleExport: Sendable {
    public let text: String

    public init?(_ segments: [TranscriptSegment], mode: SubtitleDisplayMode) {
        var entries: [String] = []
        for segment in segments where segment.isFinal {
            let source = mode.showsSource ? segment.sourceText.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let translation = mode.showsTranslation
                ? segment.confirmedTranslation?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" : ""
            guard !source.isEmpty || !translation.isEmpty else { continue }
            let input = segment.audioSource == .microphone ? "[Microphone] " : ""
            let speaker = segment.speakerNumber.map { "[Speaker \($0)] " } ?? ""
            var entry = input + speaker + (source.isEmpty ? translation : source)
            if !source.isEmpty, !translation.isEmpty, translation != source {
                entry += "\n" + translation
            }
            entries.append(entry)
        }
        guard !entries.isEmpty else { return nil }
        text = entries.joined(separator: mode == .both ? "\n\n" : "\n") + "\n"
    }
}
