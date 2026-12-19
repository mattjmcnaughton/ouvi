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
    /// Settings is wider, so its five tabs and the indicator's five choices fit.
    static let settingsWidth: CGFloat = 440
    @ObservedObject private var preferences: Preferences
    @ObservedObject private var presentation: Presentation
    @ObservedObject private var setup: Setup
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
    /// A newer ouvi the Homebrew tap has, offered on the ready page.
    private var updateVersion: String?
    private let installUpdate: () -> Void
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.openURL) private var openURL
    /// The saved theme; the surface paints everything in it with these colors.
    private var theme: Theme { Theme(preferences.settings?.appTheme ?? .classic) }
    private var reduceMotion: Bool { systemReduceMotion || !animateActivity }
    public init(presentation: Presentation, animateActivity: Bool = true, clock: Date? = nil,
                preferences: Preferences, setup: Setup? = nil, loginItem: LoginItem? = nil,
                revealLogs: ((String) -> Void)? = nil, chooseFolder: @escaping () -> String? = { nil }, log: AppLog = .inert,
                record: @escaping () -> Void = {}, stop: @escaping () -> Void = {},
                retry: @escaping () -> Void = {},
                cancel: (() -> Void)? = nil, copy: @escaping (String) -> Bool,
                installUpdate: @escaping () -> Void = {}) {
        self.installUpdate = installUpdate
        self.presentation = presentation
        self.animateActivity = animateActivity
        self.clock = clock
        self.preferences = preferences
        self.setup = setup ?? .inert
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

    /// The same view, offering to install `version` (nil offers nothing).
    public func offeringUpdate(_ version: String?) -> OuviView {
        var view = self
        view.updateVersion = version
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

    /// Names what the surface shows, so a new page fades in. The old page
    /// leaves at once: two pages never share the surface or stretch it.
    private var page: String {
        if preferences.showingSettings && idle { return "settings" }
        switch presentation.stage {
        case .ready: return setup.step.map { "setup \($0) \(setup.microphone)" } ?? "ready"
        // One page from the press of Record to the transcript: the trace stays
        // put while the line above it and the buttons below follow the stage.
        case .awaitingAdmission, .recording, .transcribing, .cleaning: return "capture"
        case .fallback: return "review"
        case .cancelled, .noSpeech, .delivered, .issue: return "message"
        }
    }

    private static let arrival = AnyTransition.asymmetric(insertion: .opacity, removal: .identity)

    public var body: some View {
        let settings = preferences.showingSettings && idle
        VStack(spacing: 16) {
            if !settings { header }
            // Only the arriving page fades. The header and the surface's size
            // change at once; the popover and the panel move their own edges.
            VStack(spacing: 0) {
                if settings {
                    SettingsView(preferences: preferences, loginItem: loginItem, revealLogs: revealLogs,
                                 heightLimit: pageHeightLimit, chooseFolder: chooseFolder, copy: copy, log: log)
                        .transition(Self.arrival)
                } else {
                    VStack(spacing: 16) { stagePage }.id(page).transition(Self.arrival)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: page)
        }
        .padding(20)
        .frame(width: settings ? Self.settingsWidth : Self.width)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.48))
        .themed(preferences.settings?.appTheme ?? .classic)
        .onExitCommand {
            if !idle && presentation.stage != .fallback { cancel() }
            else if preferences.showingSettings { preferences.close() }
        }
    }

    @ViewBuilder private var stagePage: some View {
        switch presentation.stage {
        case .ready:
            if setup.step != nil {
                SetupView(setup: setup, preferences: preferences, record: record)
            } else { ready }
        case .awaitingAdmission, .recording, .transcribing, .cleaning: capture
        case .fallback: review
        case .cancelled:
            message("Recording cancelled", symbol: "mic.slash", detail: "Audio or text already sent can’t be recalled.")
            back
        case .delivered:
            // Shown for a moment in the panel; the shell returns to Ready.
            VStack(spacing: 10) {
                RingGlyph(glyph: .done).frame(width: 52, height: 52)
                title(presentation.destination.map { "Inserted into \($0)" } ?? "Inserted")
            }.padding(.vertical, 8)
        case .noSpeech:
            message("No speech detected", symbol: "waveform.slash", detail: "Check the input volume on your microphone and try again.")
            back
        case .issue(let issue): recovery(issue)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Brand()
            Spacer()
            if let step = setup.step, presentation.stage == .ready {
                SetupProgress(step: step)
            } else if let provider = presentation.provider ?? preferences.settings?.provider {
                let host = presentation.provider == nil
                    ? preferences.settings?.speech.override.flatMap { URL(string: $0)?.host }
                    : presentation.endpointHost
                let destination = host ?? providerName(provider)
                Label(destination, systemImage: "cloud").lineLimit(1).truncationMode(.middle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .help("Audio goes to \(destination) using \(presentation.modelID ?? preferences.settings?.model ?? "").")
            }
            if presentation.canRetry || (preferences.settings != nil && !needsKey && presentation.stage == .ready && setup.step == nil) {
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
        preferences.settings != nil && preferences.keyStatus == "required"
    }

    @ViewBuilder private var ready: some View {
        SoundRibbon().frame(height: 76).padding(.horizontal, -20).accessibilityHidden(true)
        if needsKey {
            title("Add your API key")
            caption(preferences.settings?.provider == "custom"
                    ? "Another Custom address has a key. Add one for this address, or choose No key, in Settings."
                    : "Your provider needs a key to transcribe audio. Save it in Keychain from Settings.")
            settingsButton
        } else if let settings = preferences.settings {
            VStack(spacing: 8) {
                title("Ready to dictate")
                if let issue = preferences.shortcutIssue {
                    caption(issue)
                } else if let shortcut = Shortcut(settings.recordShortcut) {
                    HStack(spacing: 7) {
                        Text("Hold")
                        Keycaps(shortcut: shortcut.display)
                        Text("to talk from any app")
                    }.font(.callout).foregroundStyle(.secondary)
                }
            }
            action("Record", icon: "mic.fill", primary: true, action: record)
                .keyboardShortcut(.defaultAction)
            caption(settings.useStreaming ? "Audio streams to your provider as you speak.\nCancel can’t take back audio already sent."
                    : "Stop to send audio to your provider. Cancel to discard it.")
            ModePicker(preferences: preferences)
        } else {
            title("Welcome to ouvi")
            caption("Choose a transcription provider to get started. By default, ouvi sends audio when you stop recording.")
            settingsButton
        }
        if let updateVersion {
            HStack {
                Label("ouvi \(updateVersion) is available", systemImage: "arrow.down.circle")
                Spacer()
                Button("Install…", action: installUpdate).controlSize(.small)
            }
            .font(.callout).foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
        }
    }

    @ViewBuilder private var capture: some View {
        let stage = presentation.stage
        // The microphone opens before the helper has checked the settings, and
        // the page says Listening only once it is open.
        let listening = stage == .awaitingAdmission || stage == .recording
        let open = presentation.recordingStarted != nil
        let streaming = preferences.settings?.useStreaming == true
        HStack(spacing: 9) {
            if listening {
                Circle().fill(theme.recording).frame(width: 9, height: 9).padding(4)
                    .background(theme.recording.opacity(0.14), in: Circle()).opacity(open ? 1 : 0.35).accessibilityHidden(true)
            } else if !reduceMotion {
                ProgressView().controlSize(.small).frame(width: 17, height: 17)
            }
            switch stage {
            case .transcribing: title("Transcribing…")
            case .cleaning: title("Post-processing…")
            default: title(open ? "Listening" : "Preparing microphone…")
            }
            Spacer()
            if listening {
                if presentation.nearLimit { Text("Stops at \(maxSeconds / 60):00").font(.callout).foregroundStyle(.secondary) }
                ElapsedTime(started: presentation.recordingStarted, clock: clock)
                    .font(.system(size: 21, weight: .medium, design: .rounded).monospacedDigit())
            }
        }.frame(height: 28)
        LevelTrace(levels: presentation.levels).opacity(listening ? 1 : 0.6)
        if listening && streaming {
            Text(presentation.livePreview.isEmpty ? "Streaming to your provider…" : String(presentation.livePreview.suffix(180)))
                .font(.system(size: 15)).lineSpacing(3)
                .lineLimit(3, reservesSpace: true).truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(13).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel("Live preview: \(presentation.livePreview)")
        }
        HStack(spacing: 10) {
            action("Cancel", action: cancel).frame(width: listening ? 112 : nil).keyboardShortcut(.cancelAction)
            if listening {
                action("Stop", icon: "stop.fill", primary: true, action: stop).keyboardShortcut(.defaultAction)
                    .disabled(!open)
            }
        }
        // What the shortcut's request will do with the text, when it has a say.
        let destination = (panelShortcuts?.destination.map { "\n" + $0 } ?? "")
            + (presentation.mode.map { "\n\($0) mode." } ?? "")
        if stage == .cleaning {
            caption("Sending transcript text to \(presentation.cleanupHost)." + destination)
        } else if stage == .transcribing {
            caption("Cancel can’t take back audio already sent." + destination)
        } else if let panelShortcuts {
            caption("Release or press \(panelShortcuts.record) to stop. \(panelShortcuts.cancel) cancels." + destination)
        } else if streaming {
            caption("Cancel can’t take back audio already sent." + destination)
        } else {
            caption("Return sends the recording. Escape discards it." + destination)
        }
    }

    @ViewBuilder private var review: some View {
        HStack {
            title("Transcript")
            Spacer()
            if presentation.hasOriginal {
                Picker("Transcript version", selection: Binding(get: { presentation.showingOriginal }, set: { presentation.showOriginal($0) })) {
                    Text("Processed").tag(false)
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
            Image(systemName: symbol).font(.system(size: 24)).foregroundStyle(theme.warning)
                .frame(width: 52, height: 52).background(.thinMaterial, in: Circle()).accessibilityHidden(true)
            title(text)
            caption(detail).padding(.horizontal, 12)
        }.padding(.bottom, 4)
    }

    private var settingsButton: some View {
        action("Open Settings", icon: "gearshape", primary: true, action: preferences.openSettings)
            .keyboardShortcut(.defaultAction)
    }

    private var back: some View {
        action("Back to ready", primary: true, action: presentation.reset).keyboardShortcut(.defaultAction)
    }
}

struct ElapsedTime: View {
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
