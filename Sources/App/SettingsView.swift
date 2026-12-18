import SwiftUI

/// Open at login, as explicit effects. The shell supplies `SMAppService.mainApp`;
/// the render harness and tests supply `inert`, which changes nothing.
public struct LoginItem {
    public enum Status: Equatable { case enabled, disabled, requiresApproval }
    public let status: () -> Status
    /// Register (true) or unregister (false); false when that failed.
    public let set: (Bool) -> Bool
    /// System Settings › Login Items, for approval.
    public let openSettings: () -> Void

    public init(status: @escaping () -> Status, set: @escaping (Bool) -> Bool,
                openSettings: @escaping () -> Void) {
        self.status = status; self.set = set; self.openSettings = openSettings
    }

    public static var inert: LoginItem {
        LoginItem(status: { .disabled }, set: { _ in false }, openSettings: {})
    }
}

@MainActor
struct SettingsView: View {
    private enum Section: String, CaseIterable { case provider = "Provider", writing = "Writing", shortcuts = "Shortcuts", general = "General" }
    @State private var section = Section.provider
    let heightLimit: CGFloat?
    @ObservedObject var preferences: Preferences
    /// Nil hides Open at login.
    let loginItem: LoginItem?
    /// Shows the logs folder in Finder; nil hides the button.
    let revealLogs: ((String) -> Void)?
    @State private var draft: Draft
    @State private var loginStatus = LoginItem.Status.disabled
    @State private var loginFailed = false
    /// A key being typed; cleared once handed to the helper. Never stored here.
    @State private var newKey = ""
    @State private var enteringKey = false
    @State private var checkedModel: String?
    @State private var checkStatus = ""

    /// Vocabulary is edited as one term per line.
    struct Draft: Equatable {
        var editorMode: String
        var vocabulary: String
        var recordShortcut: String
        var cancelShortcut: String
        var copyShortcut: String
        var dismissShortcut: String
        var provider: String
        var baseURL: String
        var externalModel: String
        var sendVocabulary: Bool
        var useStreaming = false
        /// Other… chosen in the model menu, before a name is typed.
        var otherModel = false

        /// The model menu's tag for a model name typed by hand.
        static let other = "\u{1}other"

        init(_ stored: StoredSettings?) {
            editorMode = stored?.editorMode ?? "standard"
            vocabulary = (stored?.vocabulary ?? []).joined(separator: "\n")
            recordShortcut = stored?.recordShortcut ?? Shortcut.defaultRecord
            cancelShortcut = stored?.cancelShortcut ?? Shortcut.defaultCancel
            copyShortcut = stored?.copyShortcut ?? Shortcut.defaultCopy
            dismissShortcut = stored?.dismissShortcut ?? Shortcut.defaultDismiss
            useStreaming = stored?.useStreaming ?? false
            provider = stored?.provider ?? "openai"
            baseURL = stored?.baseUrl ?? ""
            externalModel = stored?.externalModel ?? ""
            sendVocabulary = stored?.sendVocabulary ?? false
        }

        var stored: StoredSettings {
            let terms = vocabulary.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let model = externalModel.trimmingCharacters(in: .whitespaces)
            let url = baseURL.trimmingCharacters(in: .whitespaces)
            var result = StoredSettings(modelId: nil, editorMode: editorMode, vocabulary: terms,
                                  recordShortcut: recordShortcut, cancelShortcut: cancelShortcut,
                                  copyShortcut: copyShortcut, dismissShortcut: dismissShortcut,
                                  provider: provider,
                                  // A preset's address is fixed; the backend refuses one.
                                  baseUrl: provider == "custom" && !url.isEmpty ? url : nil,
                                  externalModel: model.isEmpty ? nil : model, sendVocabulary: sendVocabulary)
            result.useStreaming = useStreaming
            return result
        }

        /// Custom and Other need a model name, and Custom an address too.
        var transcriptionReady: Bool {
            if stored.streamOnly && !useStreaming { return false }
            let named = !externalModel.trimmingCharacters(in: .whitespaces).isEmpty
            guard provider == "custom" else { return !otherModel || named }
            return !baseURL.trimmingCharacters(in: .whitespaces).isEmpty && named
        }

        /// A new provider starts from its default model: a model name from
        /// one provider means nothing, or something else, at another.
        mutating func choose(provider: String) {
            guard provider != self.provider else { return }
            self.provider = provider
            externalModel = ""
            otherModel = false
        }

        /// The model menu's selection: a suggested model's ID, or `other` for
        /// a name that is not one of them (so existing files keep theirs).
        func modelChoice(_ preset: ProviderPreset) -> String {
            let model = externalModel.trimmingCharacters(in: .whitespaces)
            if otherModel || !(model.isEmpty || preset.models.contains { $0.id == model }) { return Self.other }
            return model.isEmpty ? preset.model : model
        }

        /// Choosing the default clears the name, so the file follows the preset.
        mutating func choose(model: String, preset: ProviderPreset) {
            otherModel = model == Self.other
            if !otherModel { externalModel = model == preset.model ? "" : model }
        }

        /// The chosen suggestion, if one is chosen; nil for Other… and Custom.
        func suggestion(_ preset: ProviderPreset?) -> PresetModel? {
            guard provider != "custom", let preset else { return nil }
            let choice = modelChoice(preset)
            return preset.models.first { $0.id == choice }
        }

        /// All four parse and differ pairwise, as the backend requires.
        var shortcutsValid: Bool {
            let parsed = [recordShortcut, cancelShortcut, copyShortcut, dismissShortcut].compactMap(Shortcut.init)
            return parsed.count == 4 && Set(parsed).count == 4
        }

        /// Every value parses, but two are the same chord.
        var shortcutsConflict: Bool {
            let parsed = [recordShortcut, cancelShortcut, copyShortcut, dismissShortcut].compactMap(Shortcut.init)
            return parsed.count == 4 && Set(parsed).count < 4
        }
    }

    init(preferences: Preferences, loginItem: LoginItem?, revealLogs: ((String) -> Void)?, heightLimit: CGFloat?) {
        self.heightLimit = heightLimit
        self.preferences = preferences
        self.loginItem = loginItem
        self.revealLogs = revealLogs
        _draft = State(initialValue: Draft(preferences.settings))
    }

    /// The file exists but does not load: saving replaces it, and says so.
    private var replacing: Bool { preferences.settingsExist && preferences.settings == nil }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Brand()
                Spacer()
                Text("Settings").font(.headline).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            }
            Picker("Settings", selection: $section) {
                ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    switch section {
                    case .provider: providerSettings
                    case .writing: writing
                    case .shortcuts: shortcuts
                    case .general:
                        if let loginItem { login(loginItem) }
                        if let path = preferences.settingsPath {
                            Divider()
                            field("Settings file") {
                                Text(path).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                            }
                        }
                        if let logs = preferences.logsDir { logsRow(logs) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .id(section)
            .frame(maxHeight: heightLimit.map { max(120, $0 - 200) } ?? .infinity)
            .fixedSize(horizontal: false, vertical: true)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16))
            .disabled(preferences.saving)
            if replacing {
                Text("Couldn’t read your settings file. Saving will replace it.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            status
            HStack(spacing: 10) {
                action(draft == Draft(preferences.settings) ? "Done" : "Cancel", action: preferences.close)
                    .frame(width: 112).keyboardShortcut(.cancelAction)
                action(replacing ? "Replace and save" : "Save", primary: true) {
                    preferences.save(draft.stored, replace: replacing)
                }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(!draft.transcriptionReady || !draft.shortcutsValid || !preferences.hasHelper || enteringKey)
            }.disabled(preferences.saving || preferences.changingKey)
        }
        .onAppear { if let loginItem { loginStatus = loginItem.status() } }
        .onChange(of: preferences.settingsRevision) { draft = Draft(preferences.settings) }
        .onChange(of: section) { enteringKey = false; newKey = "" }
    }

    @ViewBuilder private var writing: some View {
        HStack {
            Text("Transcript editor")
            Spacer()
            Picker("Editor", selection: $draft.editorMode) {
                Text("Standard").tag("standard")
                Text("Vim").tag("vim")
            }.pickerStyle(.segmented).labelsHidden().frame(width: 160)
        }
        Divider()
        field("Vocabulary, one term per line") {
            TextEditor(text: $draft.vocabulary).font(.body).frame(height: 104)
                .scrollContentBackground(.hidden).padding(6)
                .background(.background, in: RoundedRectangle(cornerRadius: 9))
                .accessibilityLabel("Vocabulary, one term per line")
        }
        if draft.provider == "apple" {
            Text("The on-device model uses these terms as hints. They stay on this Mac.").font(.callout).foregroundStyle(.secondary)
        } else if draft.provider == "openrouter" && draft.useStreaming {
            Text("OpenRouter streaming doesn’t send vocabulary.").font(.callout).foregroundStyle(.secondary)
        } else {
            vocabularyControl(preferences.presets[draft.provider])
        }
    }

    private static let cloudProviders = [("openai", "OpenAI"), ("openrouter", "OpenRouter"), ("custom", "Custom")]

    /// On this Mac appears only where this Mac has Apple's SpeechTranscriber
    /// (macOS 26 or later, and a model for the user's language).
    private var providers: [(String, String)] {
        let local = ["installed", "not_installed"].contains(preferences.onDevice) || draft.provider == "apple"
        return Self.cloudProviders + (local ? [("apple", "On this Mac")] : [])
    }

    @ViewBuilder private var providerSettings: some View {
        let preset = preferences.presets[draft.provider]
        HStack {
            Text("Provider").frame(width: 62, alignment: .leading)
            Spacer()
            Picker("Provider", selection: Binding(get: { draft.provider }, set: { draft.choose(provider: $0) })) {
                ForEach(providers, id: \.0) { Text($0.1).tag($0.0) }
            }.labelsHidden()
        }
        .onChange(of: draft.provider) { enteringKey = false; newKey = "" }
        if draft.provider == "custom" {
            TextField("https://…/v1", text: $draft.baseURL)
                .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                .autocorrectionDisabled().accessibilityLabel("Base URL")
        }
        if draft.provider == "apple" {
            onDeviceModel
        } else {
            externalModel(draft.provider == "custom" ? nil : preset)
        }
        Divider()
        if draft.provider != "apple" {
            if draft.provider == "custom" && (preferences.settings?.baseUrl == nil || draft.baseURL != preferences.settings?.baseUrl) {
                Text("Save the address before adding a key. A key for another address must be removed or replaced.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            } else {
                apiKey
            }
            Divider()
        }
        streaming
            .onChange(of: [draft.provider, draft.externalModel, draft.baseURL]) {
                guard draft.stored != preferences.settings else { return }
                draft.useStreaming = false
                checkedModel = nil
                checkStatus = ""
            }
        if draft.provider == "apple" {
            Label("Audio and text stay on this Mac.", systemImage: "lock")
                .font(.callout).foregroundStyle(.secondary)
        } else {
            cloudDestination(preset)
        }
    }

    /// Apple's speech model: whether it is downloaded, and a button to get it.
    @ViewBuilder private var onDeviceModel: some View {
        HStack(spacing: 8) {
            Text("Model").frame(width: 62, alignment: .leading)
            switch preferences.onDevice {
            case "installed": Label("Apple speech model ready", systemImage: "checkmark.circle").foregroundStyle(.secondary)
            case "not_installed": Text("Not downloaded").foregroundStyle(.secondary)
            default: Text("Not available on this Mac").foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let progress = preferences.onDeviceProgress {
                ProgressView(value: progress).frame(width: 90)
            } else if preferences.onDevice == "not_installed" {
                Button("Download") { preferences.installOnDevice() }.controlSize(.small)
            }
        }.font(.callout)
        if preferences.onDevice == "not_installed" && preferences.onDeviceProgress == nil {
            Text("macOS downloads the model from Apple once. After that, dictation works offline.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if preferences.onDeviceFailure != nil {
            Text("The download didn’t finish. Check your connection and try again.")
                .font(.system(size: 11)).foregroundStyle(.orange)
        }
    }

    @ViewBuilder private func cloudDestination(_ preset: ProviderPreset?) -> some View {
        let destination = preset?.baseUrl ?? (draft.baseURL.isEmpty ? "your custom endpoint" : draft.baseURL)
        Label(draft.useStreaming ? "Audio streams to \(destination) as you speak." : "Audio goes to \(destination) when you stop.", systemImage: "cloud")
            .font(.callout).foregroundStyle(.secondary).lineLimit(3).truncationMode(.middle).help(destination)
    }

    @ViewBuilder private func vocabularyControl(_ preset: ProviderPreset?) -> some View {
        Toggle(isOn: $draft.sendVocabulary) { HStack { Text("Send vocabulary to provider"); Spacer() } }.toggleStyle(.switch)
        if let note = vocabularyNote(draft.suggestion(preset)) {
            Text(note.text).font(.system(size: 11)).foregroundStyle(note.warning ? Color.orange : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var streaming: some View {
        let settings = draft.stored
        let discover = settings.provider == "openrouter" && settings.presetStreaming == nil
        let available = settings.presetStreaming ?? (!discover || checkedModel == settings.model)
        return VStack(alignment: .leading, spacing: 5) {
            Toggle(isOn: $draft.useStreaming) { HStack { Text(settings.onDevice ? "Show text as you speak" : "Stream audio"); Spacer() } }.toggleStyle(.switch).font(.body)
                .disabled(!available && !draft.useStreaming)
            if settings.onDevice {
                EmptyView()
            } else if draft.useStreaming {
                Text("Cancel can’t take back audio already sent.").foregroundStyle(.secondary)
                if settings.provider == "openrouter" { Text("Scribe streams without vocabulary hints.") }
            } else if settings.streamOnly {
                Text("Streaming required. Turn it on or choose another model before saving.")
            } else if settings.presetStreaming == false {
                Text("This model only accepts finished recordings.")
            } else if settings.presetStreaming == nil && !discover {
                Text("Support unknown. Requires OpenAI Realtime transcription.")
            }
            if settings.provider == "openai" && settings.model == "gpt-transcribe" {
                Text("Text arrives after Stop. Choose GPT Live Transcribe for a live preview.").foregroundStyle(.secondary)
            }
            if discover {
                Button("Check streaming with OpenRouter") {
                    checkStatus = "Checking…"
                    Task {
                        let supported = await preferences.supportsStreaming(settings.model)
                        guard draft.provider == "openrouter", draft.stored.model == settings.model else { return }
                        checkedModel = supported == true ? settings.model : nil
                        checkStatus = supported.map { $0 ? "Streaming supported." : "No compatible stream found." }
                            ?? "Check failed. Verify your saved key and realtime access."
                    }
                }.controlSize(.small).disabled(checkStatus == "Checking…")
                if !checkStatus.isEmpty { Text(checkStatus) }
            }
        }.font(.callout).fixedSize(horizontal: false, vertical: true)
    }

    /// A menu of the provider's suggested models plus Other…, which types any
    /// name; a plain name field for Custom or a helper without suggestions.
    @ViewBuilder private func externalModel(_ preset: ProviderPreset?) -> some View {
        if let preset, !preset.models.isEmpty {
            let choice = draft.modelChoice(preset)
            HStack {
                Text("Model").frame(width: 62, alignment: .leading)
                Spacer()
                Picker("Model", selection: Binding(get: { choice },
                                                   set: { draft.choose(model: $0, preset: preset) })) {
                    ForEach(preset.models) { model in
                        Text(model.name).tag(model.id)
                    }
                    Divider()
                    Text("Other…").tag(Draft.other)
                }
                .labelsHidden()
                .help(choice == Draft.other ? "Enter a model ID" : choice)
            }
            if choice == Draft.other {
                TextField("Model ID, such as \(preset.model)", text: $draft.externalModel)
                    .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                    .autocorrectionDisabled().accessibilityLabel("Other model ID")
            }
        } else {
            HStack(spacing: 8) {
                Text("Model").frame(width: 52, alignment: .leading)
                TextField(preset?.model ?? "Model name", text: $draft.externalModel)
                    .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                    .autocorrectionDisabled().accessibilityLabel("External model")
            }
        }
    }

    /// Whether the chosen model uses the vocabulary, from the backend's
    /// suggestions; a name typed by hand is not known. A warning only while
    /// the vocabulary is being sent.
    private func vocabularyNote(_ model: PresetModel?) -> (text: String, warning: Bool)? {
        let sending = draft.sendVocabulary
        let unknown = sending ? ("ouvi can’t tell whether this model uses vocabulary hints.", false) : nil
        guard let model else { return unknown }
        switch model.vocabulary {
        case "used":
            return ("\(model.name) uses the vocabulary as a hint.", false)
        case "ignored":
            return (sending ? "\(model.name) ignores the vocabulary: it is uploaded but not used."
                            : "\(model.name) does not use the vocabulary.", sending)
        case "some_providers":
            return ("\(model.name) uses the vocabulary only when \(providerName(draft.provider)) routes the recording to a provider that accepts it.", sending)
        default:
            return unknown
        }
    }

    /// Only whether a key is saved; Replace and Remove apply at once, through
    /// the helper, into the macOS Keychain.
    @ViewBuilder private var apiKey: some View {
        let provider = draft.provider
        let saved = preferences.apiKeys[provider] == true
        HStack(spacing: 8) {
            Text("API key").fixedSize()
            Label(saved ? "Saved" : (provider == "custom" ? "Optional" : "Required"), systemImage: saved ? "key.fill" : "key")
                .font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
                .foregroundStyle(.secondary)
                .accessibilityLabel(saved ? "API key saved in Keychain" : "API key not set")
            Spacer(minLength: 0)
            if !enteringKey {
                Button(saved ? "Replace…" : "Add…") { enteringKey = true }.controlSize(.small).fixedSize()
                if saved {
                    Button("Remove") { preferences.removeKey(provider: provider) }.controlSize(.small).fixedSize()
                }
            }
        }
        .disabled(preferences.changingKey || !preferences.hasHelper)
        if enteringKey {
            HStack(spacing: 8) {
                SecureField("Paste the \(providerName(provider)) API key", text: $newKey)
                    .textFieldStyle(.roundedBorder).accessibilityLabel("New API key")
                Button("Save key") {
                    preferences.setKey(newKey, provider: provider)
                    newKey = ""
                    enteringKey = false
                }
                .controlSize(.small).disabled(newKey.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Cancel") { newKey = ""; enteringKey = false }.controlSize(.small)
            }
        }
        if let failure = preferences.keyFailure {
            Text(Preferences.explain(failure)).font(.system(size: 11)).foregroundStyle(.orange)
        }
    }

    /// Typed in the config syntax, with the parsed chord beside each. Record and
    /// Cancel work from any app; Copy and Dismiss only in review.
    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 12) {
            field("In any app") {
                shortcutRow("Record", placeholder: Shortcut.defaultRecord, text: $draft.recordShortcut)
                shortcutRow("Cancel", placeholder: Shortcut.defaultCancel, text: $draft.cancelShortcut)
                Text("Hold Record to talk, or tap to start and tap again to stop.").font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            field("While reviewing a transcript") {
                shortcutRow("Copy all", placeholder: Shortcut.defaultCopy, text: $draft.copyShortcut)
                shortcutRow("Dismiss", placeholder: Shortcut.defaultDismiss, text: $draft.dismissShortcut)
                if draft.shortcutsConflict {
                    Text("Each shortcut needs a different chord.")
                        .font(.system(size: 11)).foregroundStyle(.orange)
                }
                Text("Combine cmd, ctrl, option or shift with a key, like cmd+shift+c. Use cmd to avoid Vim conflicts.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let issue = preferences.shortcutIssue {
                    Text(issue).font(.system(size: 11)).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func shortcutRow(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        let parsed = Shortcut(text.wrappedValue)
        return HStack(spacing: 8) {
            Text(label).frame(width: 52, alignment: .leading)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .autocorrectionDisabled()
                .accessibilityLabel("\(label) shortcut")
            Text(parsed?.display ?? "Not valid")
                .font(.system(size: 12, weight: parsed == nil ? .regular : .medium))
                .foregroundStyle(parsed == nil ? Color.orange : Color.secondary)
                .frame(width: 64, alignment: .leading)
                .accessibilityLabel(parsed.map { "\(label) shortcut is \($0.display)" } ?? "\(label) shortcut is not valid")
        }
    }

    private func logsRow(_ path: String) -> some View {
        HStack(spacing: 8) {
            Text("Logs").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            Text(path).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
                .accessibilityLabel("Logs folder: \(path)")
            Spacer(minLength: 0)
            if let revealLogs {
                Button("Show in Finder") { revealLogs(path) }.controlSize(.small)
            }
        }
    }

    /// Applies at once, outside the Save draft.
    private func login(_ item: LoginItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(
                get: { loginStatus != .disabled },
                set: { on in
                    loginFailed = !item.set(on)
                    loginStatus = item.status()
                })) { HStack { Text("Open at login"); Spacer() } }
                .toggleStyle(.switch)
            if loginStatus == .requiresApproval {
                HStack(spacing: 8) {
                    Text("Allow ouvi in Login Items to finish.").font(.system(size: 11)).foregroundStyle(.secondary)
                    Button("Open Login Items") { item.openSettings() }.controlSize(.small)
                }
            }
            if loginFailed {
                Text("Open at login could not be changed.").font(.system(size: 11)).foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder private var status: some View {
        if preferences.saving {
            HStack(spacing: 7) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text("Saving…").font(.system(size: 12, weight: .medium))
            }
        } else if let failure = preferences.saveFailure {
            Text(Self.explain(failure)).font(.system(size: 11)).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        } else if section != .shortcuts && !draft.shortcutsValid {
            Text("Check the Shortcuts tab for invalid or repeated keys.").font(.callout)
        } else if section != .provider && !draft.transcriptionReady {
            Text("Finish setup in the Provider tab before saving.").font(.callout)
        } else if preferences.saved && draft.stored == preferences.settings {
            Label("Saved. The next recording uses these settings.", systemImage: "checkmark")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        }
    }

    /// Codes from `settings set`; validation names a field, never a value.
    static func explain(_ code: String) -> String {
        if code.hasPrefix("config_invalid") {
            if code.contains("vocabulary") {
                return "A vocabulary term is not allowed (at most 200 terms of 100 characters, no control characters)."
            }
            return "These settings are not valid: \(code.dropFirst("config_invalid: ".count))."
        }
        return Preferences.explain(code)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }
}
