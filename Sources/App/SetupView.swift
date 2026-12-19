import SwiftUI

/// First-run setup's pages, shown in the popover in place of Ready: choose a
/// provider and save its key, turn on the microphone and watch it hear you,
/// then learn the shortcut by using it. `Setup` decides which page is showing.
@MainActor
struct SetupView: View {
    @ObservedObject var setup: Setup
    @ObservedObject var preferences: Preferences
    /// Starts a dictation from the practice page, as Ready's Record does.
    let record: () -> Void
    @State private var draft = SettingsView.Draft(nil)
    /// A key being typed; cleared once handed to the helper. Never stored here.
    @State private var key = ""
    @FocusState private var focus: Field?
    @Environment(\.openURL) private var openURL
    @Environment(\.theme) private var theme

    private enum Field { case address, key }

    var body: some View {
        switch setup.step {
        case .provider: provider
        case .microphone: microphone
        case .practice: practice
        case nil: EmptyView()
        }
    }

    // MARK: Provider

    private static let providers = [("openai", "OpenAI"), ("openrouter", "OpenRouter"), ("custom", "Custom")]
    /// Where each preset provider hands out keys.
    private static let keyPages = ["openai": "https://platform.openai.com/api-keys",
                                   "openrouter": "https://openrouter.ai/settings/keys"]

    private var custom: Bool { draft.provider == "custom" }
    private var keySaved: Bool { preferences.apiKeys[draft.provider] == true && draft.provider == preferences.settings?.provider }
    private var typedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var busy: Bool { preferences.saving || preferences.changingKey }
    /// The file exists but does not load: saving replaces it, and says so.
    private var replacing: Bool { preferences.settingsExist && preferences.settings == nil }
    private var providerReady: Bool {
        draft.transcriptionReady && (custom || keySaved || !typedKey.isEmpty)
    }

    @ViewBuilder private var provider: some View {
        SoundRibbon().frame(height: 60).padding(.horizontal, -20).accessibilityHidden(true)
        VStack(spacing: 6) {
            title("Welcome to ouvi")
            caption("Talk instead of typing, in any app. First, choose who turns your speech into text.")
        }
        VStack(alignment: .leading, spacing: 10) {
            Picker("Provider", selection: Binding(get: { draft.provider }, set: { draft.choose(provider: $0) })) {
                ForEach(Self.providers, id: \.0) { Text($0.1).tag($0.0) }
            }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: .infinity)
            if custom {
                TextField("Address, such as http://localhost:8000/v1", text: $draft.baseURL)
                    .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                    .focused($focus, equals: .address).accessibilityLabel("Base URL")
                TextField("Model name", text: $draft.externalModel)
                    .textFieldStyle(.roundedBorder).autocorrectionDisabled().accessibilityLabel("Model")
            }
            SecureField(keySaved ? "Key saved. Paste another to replace it."
                        : custom ? "API key, if the server needs one"
                        : "Paste your \(providerName(draft.provider)) API key", text: $key)
                .textFieldStyle(.roundedBorder).focused($focus, equals: .key)
                .onSubmit(save).accessibilityLabel("API key")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label("Kept in your Mac’s Keychain", systemImage: "lock.fill")
                Spacer(minLength: 0)
                if let page = Self.keyPages[draft.provider].flatMap(URL.init) {
                    Button("Get a key") { openURL(page) }.buttonStyle(.link)
                        .help(page.absoluteString)
                }
            }.font(.callout).foregroundStyle(.secondary)
        }
        .controlSize(.large)
        .padding(14).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .disabled(busy)
        if let failure = preferences.saveFailure {
            problem(SettingsView.explain(failure))
        } else if let failure = preferences.keyFailure {
            problem(Preferences.explain(failure))
        } else if replacing {
            problem("Couldn’t read your settings file. Continuing will replace it.")
        }
        action(busy ? "Saving…" : "Continue", primary: true, action: save)
            .keyboardShortcut(.defaultAction).disabled(!providerReady || busy)
        VStack(spacing: 6) {
            caption("Audio goes to \(destination) when you stop recording, and nowhere else.")
            Button("More options in Settings", action: preferences.openSettings).buttonStyle(.link).font(.callout)
        }
        .onAppear { draft = SettingsView.Draft(preferences.settings); focus = custom ? .address : .key }
        .onChange(of: preferences.settingsRevision) { draft = SettingsView.Draft(preferences.settings) }
        .onChange(of: draft.provider) { key = ""; focus = custom ? .address : .key }
    }

    private var destination: String {
        let address = draft.stored.speech.address
        return URL(string: address)?.host ?? (custom ? "the address you enter" : providerName(draft.provider))
    }

    private func save() {
        guard providerReady, !busy else { return }
        let typed = typedKey
        key = ""
        Task {
            _ = await preferences.setUp(draft.stored, key: typed.isEmpty ? nil : typed, replace: replacing)
            setup.check(configured: preferences.configured)
        }
    }

    // MARK: Microphone

    @ViewBuilder private var microphone: some View {
        switch setup.microphone {
        case .undecided:
            badge("mic.fill")
            VStack(spacing: 6) {
                title("Turn on the microphone")
                caption("ouvi listens only while you record. It keeps audio in memory and never saves it.")
            }
            action("Allow Microphone", icon: "mic.fill", primary: true, action: setup.allowMicrophone)
                .keyboardShortcut(.defaultAction)
        case .allowed:
            LevelTrace(levels: setup.levels)
            VStack(spacing: 6) {
                title(setup.heard ? "Loud and clear" : "Say something")
                if setup.heard {
                    caption("Your microphone works. This check is not recorded or sent anywhere.")
                } else if setup.quiet {
                    caption("No sound yet. Check that the right input is chosen and its volume is up.")
                } else {
                    caption("The meter moves when ouvi hears you. This check is not recorded or sent anywhere.")
                }
            }
            HStack(spacing: 10) {
                if setup.quiet {
                    action("Sound Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension?input") { openURL(url) }
                    }.frame(width: 140)
                }
                action("Continue", primary: true, action: setup.next).keyboardShortcut(.defaultAction)
            }
        case .denied:
            badge("mic.slash.fill")
            VStack(spacing: 6) {
                title(DemoIssue.microphonePermission.title)
                caption("Turn on ouvi under Privacy & Security › Microphone. macOS may then ask to quit and reopen ouvi.")
            }
            HStack(spacing: 10) {
                action("Skip", action: setup.finish).frame(width: 98)
                action("Microphone Settings", icon: "mic", primary: true) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { openURL(url) }
                }.keyboardShortcut(.defaultAction)
            }
            Button("How microphone access works") {
                if let url = URL(string: "https://github.com/mattjmcnaughton/ouvi/blob/main/docs/PERMISSIONS.md#microphone") { openURL(url) }
            }.buttonStyle(.link).font(.callout)
        }
    }

    // MARK: Practice

    @ViewBuilder private var practice: some View {
        let settings = preferences.settings
        let record = Shortcut(settings?.recordShortcut ?? Shortcut.defaultRecord)?.display ?? ""
        let cancel = Shortcut(settings?.cancelShortcut ?? Shortcut.defaultCancel)?.display ?? ""
        let copy = ReviewShortcuts(settings).copy.display
        VStack(spacing: 12) {
            Keycaps(shortcut: record, large: true)
            VStack(spacing: 6) {
                title("Now try it")
                if let issue = preferences.shortcutIssue {
                    caption("\(issue). Choose another in Settings › Shortcuts, or use Record below.")
                } else {
                    caption("Hold these keys in any app, say a sentence, and let go.")
                }
            }
        }.padding(.top, 4)
        // One row per shortcut: a new shortcut is a new row.
        VStack(alignment: .leading, spacing: 9) {
            shortcut(record, "Hold to talk. Or tap to start, and tap again to stop.")
            shortcut(cancel, "Cancel a recording.")
            shortcut(copy, "Copy the transcript once you’ve looked it over.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14).background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        HStack(spacing: 10) {
            action("Skip", action: setup.finish).frame(width: 98)
            action("Record", icon: "mic.fill", primary: true, action: self.record).keyboardShortcut(.defaultAction)
        }
        caption("Your words appear for you to review. ouvi copies them only when you ask.")
    }

    private func shortcut(_ chord: String, _ meaning: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Keycaps(shortcut: chord).frame(width: 104, alignment: .leading)
            Text(meaning).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func badge(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 26)).foregroundStyle(theme.voice)
            .frame(width: 60, height: 60).background(.thinMaterial, in: Circle()).accessibilityHidden(true)
    }

    private func problem(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(theme.warning).multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Which setup page is showing, as dots in the header.
struct SetupProgress: View {
    let step: Setup.Step

    var body: some View {
        HStack(spacing: 5) {
            ForEach(Setup.Step.allCases, id: \.self) { each in
                Capsule().fill(each == step ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                    .frame(width: each == step ? 16 : 6, height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Setup step \(step.rawValue + 1) of \(Setup.Step.allCases.count)")
    }
}
