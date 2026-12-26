import AppKit
import OSTCore
import SwiftUI
import UniformTypeIdentifiers

struct MenuBarView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Group {
            Label(statusLabel, systemImage: statusImage)
            if let notice = model.speakerNotice { Text(t(notice)) }
            if let error = model.sessionLoggingError {
                Button {
                    model.openSettings(tab: .privacy)
                } label: {
                    Label(t(error), systemImage: "exclamationmark.triangle")
                }
            }
            if let language = model.overlayState.detectedLanguage {
                Text("\(t("Detected:")) \(AppCopy.languageName(language, displayLanguage: model.preferences.appDisplayLanguage))")
            }
            switch model.captureState {
            case .failed(.permissionDenied), .failed(.permissionRevoked):
                Button(t("Open System Audio Permission Settings")) { model.openAudioPrivacySettings() }
            case .failed(.microphonePermissionDenied):
                Button(t("Open Microphone Permission Settings")) { model.openMicrophonePrivacySettings() }
            default:
                EmptyView()
            }

            Divider()

            switch model.captureState {
            case .idle, .failed:
                Button(t("Start")) { Task { await model.start() } }
            case .requestingPermission, .preparingModels:
                Button(t("Cancel")) { Task { await model.stop() } }
            case .running, .stopping:
                Button(t("Stop")) { Task { await model.stop() } }
                    .disabled(model.captureState == .stopping)
            }
            Button(t("Restart Capture")) {
                Task { await model.restartCapture() }
            }
            .disabled(model.captureState != .running)

            Picker(t("Input language"), selection: sourceModeBinding) {
                Text(t("Automatic detection (MLX ASR)"))
                    .tag(SourceLanguageMode.automatic)
                    .disabled(model.preferences.transcriptionProvider != .qwen3ASR)
                ForEach(SupportedLanguage.productPickerCases, id: \.self) { productLanguage in
                    let language = productLanguage.applyingChinesePreference(
                        model.preferences.chineseScriptPreference
                    )
                    Text(AppCopy.productLanguageName(productLanguage, displayLanguage: model.preferences.appDisplayLanguage))
                        .tag(SourceLanguageMode.fixed(language))
                        .disabled(
                            model.preferences.transcriptionProvider == .appleSpeech
                                && !model.appleSpeechSupportedLanguages.contains(language)
                        )
                }
            }

            Picker(t("Target language"), selection: targetBinding) {
                ForEach(SupportedLanguage.productPickerCases, id: \.self) { productLanguage in
                    let language = productLanguage.applyingChinesePreference(
                        model.preferences.chineseScriptPreference
                    )
                    Text(AppCopy.productLanguageName(productLanguage, displayLanguage: model.preferences.appDisplayLanguage)).tag(language)
                }
            }

            Divider()

            Button(model.overlayVisible ? t("Hide Overlay") : t("Show Overlay")) {
                model.toggleOverlayVisibility()
            }
            Button(model.preferences.overlayLocked ? t("Unlock Overlay") : t("Lock Overlay")) {
                model.toggleOverlayLock()
            }
            Button(t("Reset overlay position and size")) { model.resetOverlayFrames() }
                .accessibilityIdentifier("resetOverlayFrames")

            Divider()

            if model.subtitleAvailability.canSave && !model.isSavingSubtitles {
                Menu(t("Save Subtitles")) {
                    saveButton(t("Transcript and translation"), mode: .both)
                    saveButton(t("Transcript only"), mode: .sourceOnly)
                        .disabled(!model.subtitleAvailability.hasTranscript)
                    saveButton(t("Translation only"), mode: .translationOnly)
                        .disabled(!model.subtitleAvailability.hasTranslation)
                }
                .accessibilityIdentifier("saveSubtitles")
            } else {
                Text(t("Save Subtitles"))
                    .accessibilityIdentifier("saveSubtitles")
            }
            Button(t("Clear Subtitles") + "...") {
                Task { confirmClearSubtitles() }
            }
            .disabled(!model.subtitleAvailability.canClear)
            .accessibilityIdentifier("clearSubtitles")

            Divider()

            Button(t("Settings…")) { model.openSettings() }
            Button(t("Quit")) { NSApplication.shared.terminate(nil) }

        }
    }

    private func saveButton(_ title: String, mode: SubtitleDisplayMode) -> some View {
        Button(title + "...") {
            Task {
                do {
                    try await model.saveSubtitles(mode) { await chooseSubtitleFile(title) }
                } catch {
                    let alert = NSAlert()
                    alert.messageText = t("Could not save subtitles.")
                    alert.informativeText = t("Choose a writable location and a file that is not being used for session recording.")
                    alert.runModal()
                }
            }
        }
    }

    private func chooseSubtitleFile(_ title: String) async -> URL? {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        panel.title = title
        panel.message = t("Save up to 1,000 confirmed subtitles from the overlay. Live previews are excluded.")
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "\(SessionLogWriter.fileTimestamp(.now))-subtitles.txt"
        panel.level = .modalPanel
        guard await panel.begin() == .OK else { return nil }
        return panel.url
    }

    private func confirmClearSubtitles() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = t("Clear subtitles from the overlay?")
        alert.informativeText = t("Unsaved subtitles will be lost. Capture and session files are unaffected.")
        alert.addButton(withTitle: t("Cancel")).keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: t("Clear Subtitles")).hasDestructiveAction = true
        if alert.runModal() == .alertSecondButtonReturn {
            model.overlayState.clearSubtitles()
        }
    }

    private var sourceModeBinding: Binding<SourceLanguageMode> {
        Binding(
            get: {
                guard case .fixed(let language) = model.preferences.sourceMode else {
                    return model.preferences.sourceMode
                }
                return .fixed(language.applyingChinesePreference(
                    model.preferences.chineseScriptPreference
                ))
            },
            set: { selection in
                guard case .fixed(let language) = selection else {
                    model.preferences.sourceMode = selection
                    return
                }
                model.preferences.sourceMode = .fixed(language.applyingChinesePreference(
                    model.preferences.chineseScriptPreference
                ))
            }
        )
    }

    private var targetBinding: Binding<SupportedLanguage> {
        Binding(
            get: {
                model.preferences.targetLanguage.applyingChinesePreference(
                    model.preferences.chineseScriptPreference
                )
            },
            set: {
                model.preferences.targetLanguage = $0.applyingChinesePreference(
                    model.preferences.chineseScriptPreference
                )
            }
        )
    }

    private var statusLabel: String {
        switch model.captureState {
        case .idle: t("Waiting")
        case .requestingPermission: t("Checking permission")
        case .preparingModels: t("Preparing models")
        case .running: model.overlayState.statusText
        case .stopping: t("Stopping")
        case .failed(let failure): AppCopy.captureFailure(failure, language: model.preferences.appDisplayLanguage)
        }
    }

    private var statusImage: String {
        switch model.captureState {
        case .running: "waveform.circle.fill"
        case .failed: "exclamationmark.triangle"
        default: "waveform.circle"
        }
    }

    private func t(_ english: String) -> String {
        AppCopy.text(english, language: model.preferences.appDisplayLanguage)
    }
}
