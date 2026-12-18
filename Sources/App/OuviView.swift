import SwiftUI

/// The registered shortcuts' display strings (`Shortcut.display`), for the
/// shortcut panel's recording hint.
public struct PanelShortcuts: Equatable {
    public let record: String
    public let cancel: String
    /// Where the into-app shortcut's text goes, as a sentence; nil for review.
    public let destination: String?
    public init(record: String, cancel: String, destination: String? = nil) {
        self.record = record; self.cancel = cancel; self.destination = destination
    }
}

/// A provider's name for display; the backend owns the list.
func providerName(_ provider: String) -> String {
    switch provider {
    case "openai": return "OpenAI"
    case "openrouter": return "OpenRouter"
    case "custom": return "Custom"
    default: return provider
    }
}

@MainActor
public struct OuviView: View {
    static let width: CGFloat = 380
    @ObservedObject private var preferences: Preferences
    @ObservedObject private var presentation: Presentation
    private let copy: (String) -> Bool
    private let animateActivity: Bool
    private let clock: Date?
    private let record: () -> Void
    private let stop: () -> Void
    private let retry: () -> Void
    private let cancel: () -> Void
    private let loginItem: LoginItem?
    private let revealLogs: ((String) -> Void)?
    private let chooseFolder: () -> String?
    private let log: AppLog
    /// Review's Copy all and Dismiss chords; the shell sets the configured ones.
    private var reviewShortcuts = ReviewShortcuts.defaults
    /// Set while the surface is in the shortcut panel, which is not key, so
    /// Return and Escape reach the user's app; the hint names these instead.
    private var panelShortcuts: PanelShortcuts?
    /// The tallest a setup page may be before it scrolls; nil never limits it.
    /// The shell sets it from the screen, so Settings is never cut off.
    private var pageHeightLimit: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.openURL) private var openURL
    private var reduceMotion: Bool { systemReduceMotion || !animateActivity }
    public init(presentation: Presentation, animateActivity: Bool = true, clock: Date? = nil,
                preferences: Preferences, loginItem: LoginItem? = nil,
                revealLogs: ((String) -> Void)? = nil, chooseFolder: @escaping () -> String? = { nil }, log: AppLog = .inert,
                record: @escaping () -> Void = {}, stop: @escaping () -> Void = {},
                retry: @escaping () -> Void = {},
                cancel: (() -> Void)? = nil, copy: @escaping (String) -> Bool) {
        self.presentation = presentation
        self.animateActivity = animateActivity
        self.clock = clock
        self.preferences = preferences
        self.loginItem = loginItem
        self.revealLogs = revealLogs
        self.chooseFolder = chooseFolder
        self.log = log
        self.record = record
        self.stop = stop
        self.retry = retry
        self.cancel = cancel ?? { presentation.cancel() }
        self.copy = copy
    }

    /// The same view, with the recording hint for the shortcut panel (non-nil)
    /// or the popover (nil).
    public func inPanel(_ shortcuts: PanelShortcuts?) -> OuviView {
        var view = self
        view.panelShortcuts = shortcuts
        return view
    }

    /// The same view, with setup pages scrolling past `height` points.
    public func limitingPages(to height: CGFloat?) -> OuviView {
        var view = self
        view.pageHeightLimit = height
        return view
    }

    /// The same view, with review's Copy all and Dismiss on these chords.
    public func reviewing(_ shortcuts: ReviewShortcuts) -> OuviView {
        var view = self
        view.reviewShortcuts = shortcuts
        return view
    }

    private var idle: Bool {
        !presentation.stage.active && presentation.stage != .fallback
    }

    public var body: some View {
        VStack(spacing: 16) {
            if preferences.showingSettings && idle {
                SettingsView(preferences: preferences, loginItem: loginItem, revealLogs: revealLogs,
                             heightLimit: pageHeightLimit, chooseFolder: chooseFolder, copy: copy, log: log)
            } else {
                header
                switch presentation.stage {
                case .ready: ready
                case .cleaning:
                    HStack(spacing: 10) {
                        if !reduceMotion { ProgressView().controlSize(.small) }
                        title("Cleaning up…")
                    }.padding(.top, 12)
                    caption("Sending transcript text to \(presentation.cleanupHost).")
                    action("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                case .awaitingAdmission, .transcribing:
                    if presentation.stage == .transcribing { trace.opacity(0.6) }
                    HStack(spacing: 10) {
                        if !reduceMotion { ProgressView().controlSize(.small) }
                        title(presentation.stage == .transcribing ? "Transcribing…" : "Preparing microphone…")
                    }.padding(.vertical, 12)
                    action("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                case .recording: recording
                case .fallback: review
                case .cancelled:
                    message("Recording cancelled", symbol: "mic.slash", detail: "Audio or text already sent can’t be recalled.")
                    back
                case .noSpeech:
                    message("No speech detected", symbol: "waveform.slash", detail: "Check the input volume on your microphone and try again.")
                    back
                case .issue(let issue): recovery(issue)
                }
            }
        }
        .padding(20)
        .frame(width: Self.width)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.48))
        .onExitCommand {
            if !idle && presentation.stage != .fallback { cancel() }
            else if preferences.showingSettings { preferences.close() }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Brand()
            Spacer()
            if let provider = presentation.provider ?? preferences.settings?.provider {
                let host = presentation.provider == nil
                    ? preferences.settings?.speech.override.flatMap { URL(string: $0)?.host }
                    : presentation.endpointHost
                let destination = host ?? providerName(provider)
                Label(destination, systemImage: "cloud").lineLimit(1).truncationMode(.middle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .help("Audio goes to \(destination) using \(presentation.modelID ?? preferences.settings?.model ?? "").")
            }
            if presentation.canRetry || (preferences.settings != nil && !needsKey && presentation.stage == .ready) {
                Button(action: preferences.openSettings) {
                    Image(systemName: "gearshape").frame(width: 20, height: 20)
                }
                .ouviButton().buttonBorderShape(.circle)
                .keyboardShortcut(",", modifiers: .command)
                .help("Settings (⌘,)").accessibilityLabel("Settings")
            }
        }.frame(height: 30)
    }

    private var needsKey: Bool {
        guard let provider = preferences.settings?.provider else { return false }
        return provider != "custom" && preferences.apiKeys[provider] == false
    }

    @ViewBuilder private var ready: some View {
        SoundRibbon().frame(height: 76).padding(.horizontal, -20).accessibilityHidden(true)
        if needsKey {
            title("Add your API key")
            caption("Your provider needs a key to transcribe audio. Save it in Keychain from Settings.")
            settingsButton
        } else if let settings = preferences.settings {
            VStack(spacing: 8) {
                title("Ready to dictate")
                if let issue = preferences.shortcutIssue {
                    caption(issue)
                } else if let shortcut = Shortcut(settings.recordShortcut) {
                    HStack(spacing: 6) {
                        Text("Hold")
                        Text(shortcut.display).fontWeight(.medium)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 5))
                            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.primary.opacity(0.14)))
                        Text("to talk from any app")
                    }.font(.callout).foregroundStyle(.secondary)
                }
            }
            action("Record", icon: "mic.fill", primary: true, action: record)
                .keyboardShortcut(.defaultAction)
            caption(settings.useStreaming ? "Audio streams to your provider as you speak.\nCancel can’t take back audio already sent."
                    : "Stop to send audio to your provider. Cancel to discard it.")
        } else {
            title("Welcome to ouvi")
            caption("Choose a transcription provider to get started. By default, ouvi sends audio when you stop recording.")
            settingsButton
        }
    }

    @ViewBuilder private var recording: some View {
        HStack(spacing: 9) {
            Circle().fill(.red).frame(width: 9, height: 9).padding(4)
                .background(.red.opacity(0.14), in: Circle()).accessibilityHidden(true)
            title("Listening")
            Spacer()
            if presentation.nearLimit { Text("Stops at 5:00").font(.callout).foregroundStyle(.secondary) }
            ElapsedTime(started: presentation.recordingStarted, clock: clock)
                .font(.system(size: 21, weight: .medium, design: .rounded).monospacedDigit())
        }
        trace
        if preferences.settings?.useStreaming == true {
            Text(presentation.livePreview.isEmpty ? "Streaming to your provider…" : String(presentation.livePreview.suffix(180)))
                .font(.system(size: 15)).lineSpacing(3)
                .lineLimit(3, reservesSpace: true).truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(13).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel("Live preview: \(presentation.livePreview)")
        }
        HStack(spacing: 10) {
            action("Cancel", action: cancel).frame(width: 112).keyboardShortcut(.cancelAction)
            action("Stop", icon: "stop.fill", primary: true, action: stop).keyboardShortcut(.defaultAction)
        }
        if let panelShortcuts {
            caption("Release or press \(panelShortcuts.record) to stop. \(panelShortcuts.cancel) cancels."
                    + (panelShortcuts.destination.map { "\n" + $0 } ?? ""))
        } else if preferences.settings?.useStreaming == true {
            caption("Cancel can’t take back audio already sent.")
        } else {
            caption("Return sends the recording. Escape discards it.")
        }
    }

    /// Each bar is one capture chunk. Empty slots stay dots until audio arrives.
    private var trace: some View {
        let levels = presentation.levels
        let empty = Presentation.levelCount - levels.count
        return voiceGradient.frame(height: 60).mask {
            HStack(spacing: 0) {
                ForEach(0..<Presentation.levelCount, id: \.self) { index in
                    let level = index < empty ? 0 : CGFloat(levels[index - empty])
                    Capsule().frame(width: 4, height: 4 + level * 56)
                        .opacity(index < empty ? 0.25 : 1).frame(maxWidth: .infinity)
                }
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var review: some View {
        HStack {
            title("Transcript")
            Spacer()
            if presentation.hasOriginal {
                Picker("Transcript version", selection: Binding(get: { presentation.showingOriginal }, set: { presentation.showOriginal($0) })) {
                    Text("Cleaned").tag(false)
                    Text("Original").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 150)
            } else if presentation.editorMode == .vim {
                Text(presentation.editorLabel).font(.callout).foregroundStyle(.secondary)
                    .accessibilityIdentifier("review-editor-mode")
            } else {
                Label("Editable", systemImage: "pencil").font(.callout).foregroundStyle(.secondary)
            }
        }
        if let note = presentation.pasteNote {
            Label(note, systemImage: "arrow.uturn.backward.circle").font(.callout).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
        ReviewEditor(presentation: presentation, write: copy)
            .id(presentation.editorID).frame(height: 184)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.1)))
        HStack(spacing: 10) {
            action("Dismiss") {
                log.record(.reviewDismissed)
                presentation.reset()
            }
            .frame(width: 112)
            .keyboardShortcut(reviewShortcuts.dismiss.keyEquivalent, modifiers: reviewShortcuts.dismiss.eventModifiers)
            .help("Discard transcript (\(reviewShortcuts.dismiss.display))")
            action(presentation.copied ? "Copied" : "Copy all", icon: presentation.copied ? "checkmark" : "doc.on.doc", primary: true) {
                presentation.copy(using: copy)
                if !presentation.copied { log.record(.reviewCopyFailed) }
            }
            .keyboardShortcut(reviewShortcuts.copy.keyEquivalent, modifiers: reviewShortcuts.copy.eventModifiers)
            .disabled(presentation.transcript?.isEmpty != false)
            .help("Copy edited transcript (\(reviewShortcuts.copy.display))")
        }
        if presentation.reviewNote != nil || presentation.store != nil {
            VStack(spacing: 3) {
                if presentation.hasOriginal && presentation.editorMode == .vim { caption(presentation.editorLabel) }
                if let note = presentation.reviewNote { caption(note) }
                if presentation.saveFailed {
                    Text("Copied, but couldn’t save. Choose a private, writable folder in General.").font(.callout)
                } else if let store = presentation.store {
                    Text("Copy and Cut save to \((store.folder.path as NSString).abbreviatingWithTildeInPath)")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(store.folder.path)
                }
            }
        }
    }

    @ViewBuilder private func recovery(_ issue: DemoIssue) -> some View {
        let detail = issue == .configuration
            ? "Restore the original settings to resend this recording, or dismiss it to discard the audio."
            : "Try again to resend this recording. Dismiss to discard it from memory."
        message(issue.title, symbol: issue == .externalKey ? "key.fill" : "exclamationmark.triangle.fill",
                detail: presentation.canRetry ? detail : issue.recovery)
        HStack(spacing: 10) {
            if presentation.canRetry {
                action("Dismiss", action: cancel).keyboardShortcut(.cancelAction)
                action("Try again", icon: "arrow.clockwise", primary: true, action: retry)
            } else if issue.settingsFix || issue == .microphonePermission || issue == .accessibilityPermission {
                action("Back", action: presentation.reset).frame(width: 98)
                if issue.settingsFix { settingsButton }
                else if issue == .accessibilityPermission {
                    action("Open Accessibility", icon: "accessibility", primary: true) {
                        AutoPaste.requestTrust()
                        openURL(AutoPaste.settingsURL)
                    }
                } else {
                    action("Microphone Settings", icon: "mic", primary: true) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { openURL(url) }
                    }
                }
            } else { back }
        }
    }

    private func message(_ text: String, symbol: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 24)).foregroundStyle(.orange)
                .frame(width: 52, height: 52).background(.thinMaterial, in: Circle()).accessibilityHidden(true)
            title(text)
            caption(detail).padding(.horizontal, 12)
        }.padding(.bottom, 4)
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 23, weight: .bold, design: .rounded)).accessibilityAddTraits(.isHeader)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.callout).lineSpacing(2).multilineTextAlignment(.center)
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private var settingsButton: some View {
        action("Open Settings", icon: "gearshape", primary: true, action: preferences.openSettings)
            .keyboardShortcut(.defaultAction)
    }

    private var back: some View {
        action("Back to ready", primary: true, action: presentation.reset).keyboardShortcut(.defaultAction)
    }
}

private struct ElapsedTime: View {
    let started: Date?
    let clock: Date?

    var body: some View {
        if let clock {
            text(at: clock)
        } else {
            TimelineView(.periodic(from: started ?? Date(), by: 1)) { text(at: $0.date) }
        }
    }

    private func text(at date: Date) -> some View {
        let seconds = min(max(Int(date.timeIntervalSince(started ?? date)), 0), 300)
        return Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
            .accessibilityLabel("Recording time \(seconds / 60) minutes \(seconds % 60) seconds")
    }
}
