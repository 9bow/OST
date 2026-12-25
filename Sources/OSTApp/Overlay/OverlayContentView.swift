import SwiftUI
import OSTCore

enum OverlayPanelKind: Hashable {
    case combined
    case source
    case translation
}

struct OverlayContentView: View {
    let kind: OverlayPanelKind
    @ObservedObject var state: OverlayState
    @ObservedObject var preferences: PreferencesStore
    let isSettingsPreview: Bool

    init(
        kind: OverlayPanelKind,
        state: OverlayState,
        preferences: PreferencesStore,
        isSettingsPreview: Bool = false
    ) {
        self.kind = kind
        self.state = state
        self.preferences = preferences
        self.isSettingsPreview = isSettingsPreview
    }

    var body: some View {
        draggableContent
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .frame(minWidth: 320, minHeight: 96)
            .background(backgroundColor)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(.white.opacity(0.08), lineWidth: 1)
            }
            .overlay(alignment: .bottomTrailing) {
                if !preferences.overlayLocked, !isSettingsPreview {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(8)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
    }

    @ViewBuilder
    private var draggableContent: some View {
        if preferences.overlayLocked || isSettingsPreview {
            content
                .allowsHitTesting(false)
        } else {
            content
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
                .allowsWindowActivationEvents(true)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch kind {
        case .combined:
            switch preferences.subtitleDisplayMode {
            case .sourceOnly: sourceText
            case .translationOnly: translationText
            case .both:
                GeometryReader { geometry in
                    let microphone = state.microphoneMode ?? preferences.microphoneMode
                    let source = OverlaySizing.trackHeight(
                        lineCount: preferences.overlayLineCount, fontSize: preferences.sourceFontSize,
                        microphoneEnabled: microphone.isEnabled
                    )
                    let translation = OverlaySizing.trackHeight(
                        lineCount: preferences.overlayLineCount, fontSize: preferences.translationFontSize,
                        previewFontSize: preferences.previewFontSize,
                        microphoneEnabled: microphone.translates(.microphone)
                    )
                    let available = max(0, geometry.size.height - OverlaySizing.dividerHeight)
                    VStack(spacing: 8) {
                        sourceText.frame(height: available * source / (source + translation))
                        Divider().overlay(.white.opacity(0.12))
                        translationText
                    }
                }
            }
        case .source:
            sourceText
        case .translation:
            translationText
        }
    }

    private var sourceText: some View {
        LatestSubtitleView(
            segments: state.groupedSegments,
            track: .source,
            placeholder: t("Choose Start from the OST menu bar icon.\nTranscription results appear here."),
            font: .system(size: preferences.sourceFontSize, weight: .regular),
            foregroundColor: color(preferences.sourceColor),
            liveFont: .system(size: preferences.sourceFontSize, weight: .regular),
            liveForegroundColor: color(preferences.sourceColor),
            microphoneColor: color(preferences.microphoneColor),
            microphoneEnabled: (state.microphoneMode ?? preferences.microphoneMode).isEnabled,
            microphoneLabel: t("Microphone"),
            speakerLabel: t("Speaker"),
            liveAccessibilityLabel: t("Source transcript"),
            alignment: preferences.subtitleAlignment,
            showsPlaceholder: !state.isListening
        )
    }

    private var translationText: some View {
        LatestSubtitleView(
            segments: state.groupedSegments,
            track: .translation,
            placeholder: t("Choose Start from the OST menu bar icon.\nTranslation results appear here."),
            font: .system(size: preferences.translationFontSize, weight: .semibold),
            foregroundColor: color(preferences.translationColor),
            liveFont: .system(size: preferences.previewFontSize, weight: .semibold),
            liveForegroundColor: color(preferences.previewColor),
            microphoneColor: color(preferences.microphoneColor),
            microphoneEnabled: (state.microphoneMode ?? preferences.microphoneMode) == .transcriptionAndTranslation,
            microphoneLabel: t("Microphone"),
            speakerLabel: t("Speaker"),
            liveAccessibilityLabel: t("Current translation preview"),
            alignment: preferences.subtitleAlignment,
            showsPlaceholder: !state.isListening
        )
    }

    private var backgroundColor: Color {
        let value = preferences.backgroundColor
        return Color(
            red: value.red,
            green: value.green,
            blue: value.blue,
            opacity: value.alpha * preferences.backgroundOpacity
        )
    }

    private func color(_ value: RGBAColor) -> Color {
        Color(red: value.red, green: value.green, blue: value.blue, opacity: value.alpha)
    }

    private func t(_ english: String) -> String {
        AppCopy.text(english, language: preferences.appDisplayLanguage)
    }
}

private enum SubtitleTrack: Equatable {
    case source
    case translation

    func text(from segment: TranscriptSegment) -> String? {
        switch self {
        case .source:
            return segment.sourceText.isEmpty ? nil : segment.sourceText
        case .translation:
            guard let text = segment.translatedText, !text.isEmpty else { return nil }
            return text
        }
    }
}

private struct SubtitleEntry: Identifiable, Equatable {
    let id: UUID
    let source: AudioSource
    let text: String
}

private struct LatestSubtitleView: View {
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var followsLatest = true

    let segments: [TranscriptSegment]
    let track: SubtitleTrack
    let placeholder: String
    let font: Font
    let foregroundColor: Color
    let liveFont: Font
    let liveForegroundColor: Color
    let microphoneColor: Color
    let microphoneEnabled: Bool
    let microphoneLabel: String
    let speakerLabel: String
    let liveAccessibilityLabel: String
    let alignment: SubtitleAlignment
    let showsPlaceholder: Bool

    var body: some View {
        let stableEntries = segments.compactMap { segment -> SubtitleEntry? in
            guard segment.isFinal, let text = track.text(from: segment) else { return nil }
            let prefix = segment.speakerNumber.map { "[\(speakerLabel) \($0)] " } ?? ""
            return SubtitleEntry(id: segment.id, source: segment.audioSource, text: prefix + text)
        }
        let liveEntries = segments.filter { !$0.isFinal && track.text(from: $0) != nil }
        VStack(alignment: alignment.horizontalAlignment, spacing: OverlaySizing.rowSpacing) {
            ScrollView(.vertical) {
                if stableEntries.isEmpty {
                    if liveEntries.isEmpty, showsPlaceholder {
                        Text(placeholder)
                            .opacity(0.7)
                            .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)
                    }
                } else {
                    SubtitleHistory(entries: stableEntries, foregroundColor: foregroundColor, microphoneColor: microphoneColor,
                                    microphoneLabel: microphoneLabel, alignment: alignment)
                        .equatable()
                }
            }
            .font(font)
            .foregroundStyle(foregroundColor)
            .defaultScrollAnchor(.bottom)
            .scrollPosition($position)
            .onScrollGeometryChange(for: ScrollGeometry.self) { $0 } action: { previous, current in
                // A reflow can move the bottom while the last wheel event still
                // marks the position as user-controlled. Keep the prior intent.
                let resized = previous.contentSize != current.contentSize || previous.containerSize != current.containerSize
                if current.contentSize.height - current.visibleRect.maxY <= OverlaySizing.rowSpacing {
                    followsLatest = true
                } else if !resized && position.isPositionedByUser {
                    followsLatest = false
                } else if followsLatest {
                    position.scrollTo(edge: .bottom)
                }
            }
            ForEach(AudioSource.allCases.filter { $0 == .systemAudio || microphoneEnabled }, id: \.self) { source in
                let text = liveEntries.last { $0.audioSource == source }.flatMap(track.text)
                subtitle(text ?? " ", source: source)
                    .font(liveFont)
                    .foregroundStyle(source == .microphone ? microphoneColor : liveForegroundColor)
                    .opacity(text == nil ? 0 : 0.9)
                    .lineLimit(OverlaySizing.previewLineCount, reservesSpace: true)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)
                    .accessibilityHidden(text == nil)
                    .accessibilityLabel("\(source == .microphone ? microphoneLabel : liveAccessibilityLabel): \(text ?? "")")
            }
        }
        .multilineTextAlignment(alignment.textAlignment)
        .lineSpacing(2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SubtitleHistory: View, Equatable {
    let entries: [SubtitleEntry]
    let foregroundColor: Color
    let microphoneColor: Color
    let microphoneLabel: String
    let alignment: SubtitleAlignment

    var body: some View {
        // History is bounded. Measure wrapped rows so evicting the first one
        // cannot move the estimated bottom past the last visible subtitle.
        VStack(alignment: alignment.horizontalAlignment, spacing: OverlaySizing.rowSpacing) {
            ForEach(entries) { entry in row(entry) }
        }
    }

    private func row(_ entry: SubtitleEntry) -> some View {
        let microphone = entry.source == .microphone
        return subtitle(entry.text, source: entry.source)
            .foregroundStyle(microphone ? microphoneColor : foregroundColor)
            .accessibilityLabel(microphone ? "\(microphoneLabel): \(entry.text)" : entry.text)
            .opacity(entry.id == entries.last?.id ? 1 : 0.72)
            .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)
    }
}

private func subtitle(_ text: String, source: AudioSource) -> Text {
    source == .microphone
        ? Text("\(Image(systemName: "mic.fill")) \(text)")
        : Text(text)
}

private extension SubtitleAlignment {
    var horizontalAlignment: HorizontalAlignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    var frameAlignment: Alignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    var textAlignment: TextAlignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}
