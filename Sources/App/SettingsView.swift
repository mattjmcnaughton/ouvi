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
    private enum Section: String, CaseIterable { case provider = "Speech", cleanup = "Post-processing", writing = "Writing", shortcuts = "Shortcuts", general = "General" }
    @State private var section = Section.provider
    @State private var browsing = false
    @State private var viewingUsage = false
    @State private var choosingModes = false
    /// The user's own model prices (`CustomPrices`), read on appear.
    @State private var customPrices: [String: ModelPrice] = [:]
    let chooseFolder: () -> String?
    let copy: (String) -> Bool
    let log: AppLog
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
    /// Whether macOS lists ouvi as allowed in Accessibility; read on appear.
    @State private var accessibilityAllowed = AutoPaste.trusted
    /// The user's instructions file as last read, for its status line.
    @State private var instructionsState: Result<Int, PostProcessingInstructions.Problem>?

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
        /// Streaming and post-processing exclude each other
        /// (`StoredSettings.exclusive`): turning one on turns the other off.
        var useStreaming = false { didSet { if useStreaming { postprocess = false } } }
        var saveTranscripts: Bool
        var transcriptsDir: String
        var trackUsage = false
        var showCosts = false
        var postprocess: Bool { didSet { if postprocess { useStreaming = false } } }
        var cleanupProvider: String
        var cleanupURL: String
        var cleanupModel: String
        /// `default`, `amend` or `replace`.
        var instructionsMode = "default"
        /// The selected mode and the per-app rules (`Modes`).
        var mode = Modes.standard
        var modeApps: [ModeApp] = []
        /// Dictate into apps: off by default, and then ouvi never pastes or types.
        var pasteEnabled = false
        var pasteShortcut = Shortcut.defaultPaste
        var playSounds: Bool
        var indicatorStyle = IndicatorStyle.pill
        var indicatorPosition = IndicatorPosition.top
        /// Where Ovo was dropped: kept as it is, since only a drag changes it.
        var indicatorOffset: IndicatorOffset?
        var indicatorAtCursor = false
        var ovo = OvoStyle.classic
        var ovoSize = OvoSize.medium
        var theme = AppTheme.classic
        var indicatorForRecord = false
        var checkForUpdates = false
        /// Other… chosen in the model menu, before a name is typed.
        var otherModel = false
        /// Endpoints and models typed for providers left this session, so
        /// switching back restores them instead of asking to retype them.
        var typed: [String: String] = [:]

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
            saveTranscripts = stored?.saveTranscripts ?? false
            transcriptsDir = stored?.transcriptsDir ?? ""
            trackUsage = stored?.trackUsage ?? false
            showCosts = stored?.showCosts ?? false
            postprocess = stored?.postprocess ?? false
            cleanupProvider = stored?.cleanupProvider ?? "openai"
            cleanupURL = stored?.cleanupBaseUrl ?? ""
            cleanupModel = stored?.cleanupModel ?? ""
            instructionsMode = stored?.postProcessingInstructions ?? "default"
            mode = stored?.mode ?? Modes.standard
            modeApps = stored?.modeApps ?? []
            pasteEnabled = stored?.pasteShortcut != nil
            pasteShortcut = stored?.pasteShortcut ?? Shortcut.defaultPaste
            playSounds = stored?.playSounds ?? true
            indicatorStyle = stored.flatMap { IndicatorStyle(rawValue: $0.indicatorStyle) } ?? .pill
            indicatorPosition = stored.flatMap { IndicatorPosition(rawValue: $0.indicatorPosition) } ?? .top
            indicatorOffset = stored?.indicatorOffset
            indicatorAtCursor = stored?.indicatorAtCursor ?? false
            ovo = stored?.ovoEgg ?? .classic
            ovoSize = stored?.ovoScale ?? .medium
            theme = stored?.appTheme ?? .classic
            indicatorForRecord = stored?.indicatorForRecord ?? false
            checkForUpdates = stored?.checkForUpdates ?? false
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
                                  baseUrl: url.isEmpty ? nil : url,
                                  externalModel: model.isEmpty ? nil : model, sendVocabulary: sendVocabulary)
            result.useStreaming = useStreaming
            result.saveTranscripts = saveTranscripts
            result.transcriptsDir = transcriptsDir
            result.trackUsage = trackUsage
            result.showCosts = showCosts
            result.postprocess = postprocess
            result.cleanupProvider = cleanupProvider
            let address = cleanupURL.trimmingCharacters(in: .whitespaces)
            let chat = cleanupModel.trimmingCharacters(in: .whitespaces)
            result.cleanupBaseUrl = address.isEmpty ? nil : address
            result.cleanupModel = chat.isEmpty ? nil : chat
            result.postProcessingInstructions = instructionsMode
            result.mode = mode
            result.modeApps = modeApps
            result.pasteShortcut = pasteEnabled ? pasteShortcut : nil
            result.playSounds = playSounds
            result.indicatorStyle = indicatorStyle.rawValue
            result.indicatorPosition = indicatorPosition.rawValue
            result.indicatorOffset = indicatorOffset
            result.indicatorAtCursor = indicatorAtCursor
            result.ovoStyle = ovo.rawValue
            result.ovoSize = ovoSize.rawValue
            result.theme = theme.rawValue
            result.indicatorForRecord = indicatorForRecord
            result.checkForUpdates = checkForUpdates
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
            typed["url " + self.provider] = baseURL
            typed["model " + self.provider] = externalModel
            self.provider = provider
            baseURL = typed["url " + provider] ?? ""
            externalModel = typed["model " + provider] ?? ""
            otherModel = false
        }

        mutating func choose(cleanupProvider provider: String) {
            guard provider != cleanupProvider else { return }
            typed["cleanup url " + cleanupProvider] = cleanupURL
            typed["cleanup model " + cleanupProvider] = cleanupModel
            cleanupProvider = provider
            cleanupURL = typed["cleanup url " + provider] ?? ""
            cleanupModel = typed["cleanup model " + provider] ?? ""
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

        /// All parse and differ pairwise, as the backend requires.
        var shortcutsValid: Bool {
            let all = stored.allShortcuts, parsed = all.compactMap(Shortcut.init)
            return parsed.count == all.count && Set(parsed).count == all.count
        }

        /// Every value parses, but two are the same chord.
        var shortcutsConflict: Bool {
            let all = stored.allShortcuts, parsed = all.compactMap(Shortcut.init)
            return parsed.count == all.count && Set(parsed).count < all.count
        }
    }

    init(preferences: Preferences, loginItem: LoginItem?, revealLogs: ((String) -> Void)?, heightLimit: CGFloat?,
         chooseFolder: @escaping () -> String?, copy: @escaping (String) -> Bool, log: AppLog) {
        self.log = log
        self.chooseFolder = chooseFolder
        self.copy = copy
        self.heightLimit = heightLimit
        self.preferences = preferences
        self.loginItem = loginItem
        self.revealLogs = revealLogs
        _draft = State(initialValue: Draft(preferences.settings))
    }

    /// The file exists but does not load: saving replaces it, and says so.
    private var replacing: Bool { preferences.settingsExist && preferences.settings == nil }
    /// The colors being chosen, previewed before they are saved.
    private var colors: Theme { Theme(draft.theme) }

    var body: some View {
        if browsing {
            TranscriptsView(store: TranscriptStore(draft.transcriptsDir, log: log), copy: copy) { browsing = false }
        } else if viewingUsage {
            UsageView(log: UsageLog(), prices: CustomPrices(), showCosts: draft.showCosts, configured: configuredModels) {
                viewingUsage = false
                customPrices = (try? CustomPrices().load()) ?? [:]
            }.themed(draft.theme)
        } else if choosingModes, let directory = preferences.configDirectory {
            ModesView(directory: directory, selected: $draft.mode, rules: $draft.modeApps,
                      instructions: PostProcessingInstructions.Mode(rawValue: draft.instructionsMode) ?? .standard) {
                choosingModes = false
            }
                .themed(draft.theme)
        } else {
            settings
        }
    }

    private var settings: some View {
        VStack(spacing: 14) {
            HStack {
                Brand()
                Spacer()
                Text("Settings").font(.headline).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            }
            SegmentedOrMenu(picker: Picker("Settings", selection: $section) {
                ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().controlSize(.small), alignment: .center)
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    switch section {
                    case .provider: providerSettings
                    case .cleanup: cleanupSettings
                    case .writing: writing
                    case .shortcuts: shortcuts
                    case .general:
                        if let loginItem { login(loginItem) }
                        Toggle(isOn: $draft.playSounds) { HStack { Text("Play sounds when recording starts and stops"); Spacer() } }
                            .toggleStyle(.switch)
                        Toggle(isOn: $draft.checkForUpdates) { HStack { Text("Check for updates daily"); Spacer() } }
                            .toggleStyle(.switch)
                        Text("Asks ouvi’s Homebrew tap on GitHub for the newest version. Updates install with Homebrew, so they need ouvi installed from its cask.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Text("Colors")
                            Spacer()
                            Picker("Colors", selection: $draft.theme) {
                                Text("Classic").tag(AppTheme.classic)
                                Text("Monochrome").tag(AppTheme.monochrome)
                                Text("System accent").tag(AppTheme.system)
                                Text("Lagoon").tag(AppTheme.lagoon)
                                Text("Yolk").tag(AppTheme.yolk)
                                Text("Holiday").tag(AppTheme.holiday)
                            }.labelsHidden().fixedSize()
                        }
                        if Calendar.current.component(.month, from: Date()) == 12, draft.theme != .holiday {
                            Text("It’s December: try Holiday, which puts a Santa hat on Ovo.")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Divider()
                        indicatorSettings
                        Divider()
                        transcriptSettings
                        Divider()
                        usageSettings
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
        // Previews the theme being chosen before it is saved.
        .themed(draft.theme)
        .onAppear {
            if let loginItem { loginStatus = loginItem.status() }
            customPrices = (try? CustomPrices().load()) ?? [:]
        }
        .onChange(of: preferences.settingsRevision) { draft = Draft(preferences.settings) }
        .onChange(of: section) { enteringKey = false; newKey = "" }
        .onChange(of: [draft.baseURL, draft.cleanupURL, draft.cleanupProvider]) { enteringKey = false; newKey = "" }
        // Here, not on the switch: Stream audio in Speech turns post-processing off too.
        .onChange(of: draft.postprocess) {
            enteringKey = false
            newKey = ""
            // A partial Custom draft must never prevent turning post-processing off.
            if !draft.postprocess {
                let saved = Draft(preferences.settings)
                draft.cleanupProvider = saved.cleanupProvider
                draft.cleanupURL = saved.cleanupURL
                draft.cleanupModel = saved.cleanupModel
            }
        }
    }

    /// What a shortcut dictation shows while it works. The sample is the real
    /// view with made-up levels; it never listens.
    @ViewBuilder private var indicatorSettings: some View {
        let compact = [.pill, .orb, .ovo].contains(draft.indicatorStyle)
        field("While dictating into an app, show") {
            SegmentedOrMenu(picker: Picker("Indicator", selection: $draft.indicatorStyle) {
                Text("Pill").tag(IndicatorStyle.pill)
                Text("Orb").tag(IndicatorStyle.orb)
                Text("Ovo").tag(IndicatorStyle.ovo)
                Text("Panel").tag(IndicatorStyle.panel)
                Text("Menu bar").tag(IndicatorStyle.off)
            }.labelsHidden(), alignment: .leading)
        }
        VStack(alignment: .leading, spacing: 8) {
            if compact, let sample = IndicatorContent(stage: .recording, destination: "Notes") {
                IndicatorView(style: draft.indicatorStyle, content: sample, levels: Self.sampleLevels,
                              started: Date(timeIntervalSinceReferenceDate: 0), clock: Date(timeIntervalSinceReferenceDate: 7),
                              ovo: draft.ovo, size: draft.ovoSize)
                    .accessibilityHidden(true)
            } else if draft.indicatorStyle == .off {
                RingGlyph(glyph: .recording, levels: Self.sampleLevels).frame(width: 18, height: 18)
            }
            Text(Self.indicatorNote(draft.indicatorStyle)).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if draft.indicatorStyle == .ovo {
            HStack {
                Text("Mascot")
                Spacer()
                Picker("Mascot", selection: $draft.ovo) {
                    Text("Ovo").tag(OvoStyle.classic)
                    Text("Voice bars").tag(OvoStyle.bars)
                    Text("Headphones").tag(OvoStyle.headphones)
                    Text("Nest").tag(OvoStyle.nest)
                    Text("Smiling O").tag(OvoStyle.smile)
                    Divider()
                    Text("Raccoon").tag(OvoStyle.raccoon)
                    Text("Ghost").tag(OvoStyle.ghost)
                    Text("Owl").tag(OvoStyle.owl)
                    Text("Bunny").tag(OvoStyle.bunny)
                    Text("Yeti").tag(OvoStyle.yeti)
                    Text("Hippo").tag(OvoStyle.hippo)
                }.labelsHidden().fixedSize()
            }
            HStack {
                Text("Size")
                Spacer()
                Picker("Size", selection: $draft.ovoSize) {
                    Text("Small").tag(OvoSize.small)
                    Text("Medium").tag(OvoSize.medium)
                    Text("Large").tag(OvoSize.large)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
        }
        if compact {
            HStack {
                Text("Position")
                Spacer()
                Picker("Position", selection: $draft.indicatorPosition) {
                    Text("Under the menu bar").tag(IndicatorPosition.top)
                    Divider()
                    Text("Top left").tag(IndicatorPosition.topLeft)
                    Text("Top right").tag(IndicatorPosition.topRight)
                    Text("Left side").tag(IndicatorPosition.left)
                    Text("Right side").tag(IndicatorPosition.right)
                    Text("Bottom left").tag(IndicatorPosition.bottomLeft)
                    Text("Bottom center").tag(IndicatorPosition.bottom)
                    Text("Bottom right").tag(IndicatorPosition.bottomRight)
                    if draft.indicatorOffset != nil || draft.indicatorPosition == .custom {
                        Divider()
                        Text("Custom").tag(IndicatorPosition.custom)
                    }
                }.labelsHidden().fixedSize()
            }
            if draft.indicatorStyle == .ovo {
                Text("Or drag it anywhere while it shows, and it stays there.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if draft.indicatorPosition == .custom {
                Text("Only a mascot can be dragged, so this sits under the menu bar.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Toggle(isOn: $draft.indicatorAtCursor) { HStack { Text("Show it at the text cursor"); Spacer() } }
                .toggleStyle(.switch)
            if draft.indicatorAtCursor {
                Text(draft.pasteEnabled
                     ? "While dictating into an app, ouvi asks it where its text cursor is, never for its text. The record shortcut, and apps that don’t say, use Position."
                     : "Only while dictating into an app, which is off in Shortcuts.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        if draft.indicatorStyle != .panel {
            Toggle(isOn: $draft.indicatorForRecord) { HStack { Text("Also for the record shortcut"); Spacer() } }
                .toggleStyle(.switch)
            Text(draft.indicatorForRecord ? "Review still opens in the panel when the transcript is ready."
                 : "The record shortcut shows the full panel.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        if !draft.pasteEnabled && !(draft.indicatorForRecord && draft.indicatorStyle != .panel) {
            Text("Dictate into apps is off in Shortcuts, so nothing uses this yet.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private static let sampleLevels: [Float] = [0.1, 0.35, 0.7, 0.9, 0.5, 0.2, 0.1, 0.45, 0.8, 0.6, 0.3, 0.75, 0.95, 0.55]

    private static func indicatorNote(_ style: IndicatorStyle) -> String {
        switch style {
        case .pill: return "One line: level, time and where the text goes."
        case .orb: return "Only the ring, following your voice."
        case .ovo: return "Ovo, an egg that leans in to listen and hatches a check once the text is in, or another mascot. Click it to open the full panel."
        case .panel: return "The full panel, with Stop and Cancel buttons."
        case .off: return "No window. The menu bar ring turns red and follows your voice."
        }
    }

    @ViewBuilder private var transcriptSettings: some View {
        Toggle(isOn: $draft.saveTranscripts) { HStack { Text("Save transcripts to disk"); Spacer() } }.toggleStyle(.switch)
        let folder = TranscriptStore(draft.transcriptsDir).folder.path
        HStack {
            Text("Folder").font(.callout.weight(.semibold))
            Text((folder as NSString).abbreviatingWithTildeInPath).font(.system(size: 11, design: .monospaced))
                .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(folder)
            Spacer(minLength: 0)
            Button("Change…") { if let path = chooseFolder() { draft.transcriptsDir = path } }.controlSize(.small)
        }
        Text("Off by default. Copy and Cut in review save the text you copy as a dated plain text file. Audio is never saved.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        HStack {
            Button("Browse transcripts…") { browsing = true }
            Spacer()
            if !draft.transcriptsDir.isEmpty { Button("Use default") { draft.transcriptsDir = "" } }
        }.controlSize(.small)
    }

    /// The Speech model, and the post-processing model when that is on.
    private var configuredModels: [(UsageRecord.Stage, String, String)] {
        let stored = draft.stored
        return [(.transcription, stored.provider, stored.model)]
            + (stored.postprocess ? [(.postProcessing, stored.cleanupProvider, stored.cleanupModelID)] : [])
    }

    @ViewBuilder private var usageSettings: some View {
        Toggle(isOn: $draft.trackUsage) { HStack { Text("Keep a usage log"); Spacer() } }.toggleStyle(.switch)
        Toggle(isOn: $draft.showCosts) { HStack { Text("Show estimated costs"); Spacer() } }.toggleStyle(.switch)
        Text("Off by default. Records each request’s time, model, audio length, bytes and tokens on this Mac, for speech and post-processing. Never audio or text, and nothing leaves your Mac.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        // OpenRouter reports each request's cost, so only the others need a price.
        if draft.showCosts, let missing = configuredModels.first(where: {
            $0.1 != "openrouter" && CustomPrices.price(customPrices, provider: $0.1, model: $0.2) == nil && !$0.2.isEmpty
        }) {
            Text("ouvi has no price for \(missing.2) (\(UsageView.providerName(missing.1))). Set one in Usage to include it in costs.")
                .font(.callout).foregroundStyle(colors.warning).fixedSize(horizontal: false, vertical: true)
        }
        HStack {
            Button("View usage…") { viewingUsage = true }
            Spacer()
        }.controlSize(.small)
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
        if draft.provider == "openrouter" && draft.useStreaming {
            Text("OpenRouter streaming doesn’t send vocabulary.").font(.callout).foregroundStyle(.secondary)
        } else {
            vocabularyControl(preferences.presets[draft.provider])
        }
    }

    private static let providers = [("openai", "OpenAI"), ("openrouter", "OpenRouter"), ("custom", "Custom")]

    @ViewBuilder private var providerSettings: some View {
        let preset = preferences.presets[draft.provider]
        HStack {
            Text("Provider").frame(width: 62, alignment: .leading)
            Spacer()
            Picker("Provider", selection: Binding(get: { draft.provider }, set: { draft.choose(provider: $0) })) {
                ForEach(Self.providers, id: \.0) { Text($0.1).tag($0.0) }
            }.labelsHidden()
        }
        .onChange(of: draft.provider) { enteringKey = false; newKey = "" }
        endpoint($draft.baseURL, provider: draft.provider)
        externalModel(draft.provider == "custom" ? nil : preset)
        Divider()
        keySettings(cleanup: false)
        Divider()
        streaming
            .onChange(of: [draft.provider, draft.externalModel, draft.baseURL]) {
                guard draft.stored != preferences.settings else { return }
                draft.useStreaming = false
                checkedModel = nil
                checkStatus = ""
            }
        let destination = draft.stored.speech.host
        Label(draft.useStreaming ? "Audio streams to \(destination) as you speak." : "Audio goes to \(destination) when you stop.", systemImage: "cloud")
            .font(.callout).foregroundStyle(.secondary).lineLimit(3).truncationMode(.middle).help(destination)
    }

    private func endpoint(_ url: Binding<String>, provider: String) -> some View {
        HStack {
            Text("Endpoint").frame(width: 62, alignment: .leading)
            TextField(StoredSettings.presets[provider]?.baseUrl ?? "https://…/v1", text: url)
                .textFieldStyle(.roundedBorder).font(.system(size: 12, design: .monospaced))
                .autocorrectionDisabled().accessibilityLabel("Endpoint")
        }
    }

    @ViewBuilder private var cleanupSettings: some View {
        // A model that only streams leaves no way to turn this on; turning it off always works.
        let streamOnly = draft.stored.streamOnly
        Toggle(isOn: $draft.postprocess) { HStack { Text("Transcript post-processing"); Spacer() } }.toggleStyle(.switch)
            .disabled(streamOnly && !draft.postprocess)
        Text("Off by default. A language model removes filler words, fixes punctuation and writes numbers as digits.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if streamOnly {
            Text("Your Speech model only streams, and ouvi doesn’t post-process streamed audio. Choose another model in Speech to use this.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else if draft.useStreaming {
            Text("Stream audio is on in Speech, so post-processing and modes are off. Turning this on turns streaming off: ouvi uses one or the other.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        Divider()
        Group {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Modes")
                    Text(modesSummary).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("Modes…") { choosingModes = true }.controlSize(.small).fixedSize()
                    .disabled(preferences.configDirectory == nil)
            }
            Divider()
            HStack {
                Text("Provider")
                Spacer()
                Picker("Post-processing provider", selection: Binding(get: { draft.cleanupProvider },
                                                              set: { draft.choose(cleanupProvider: $0) })) {
                    ForEach(Self.providers, id: \.0) { Text($0.1).tag($0.0) }
                }.labelsHidden()
            }
            endpoint($draft.cleanupURL, provider: draft.cleanupProvider)
            HStack {
                Text("Model").frame(width: 62, alignment: .leading)
                TextField(draft.cleanupProvider == "custom" ? "Model ID" : StoredSettings.cleanupDefault(draft.cleanupProvider), text: $draft.cleanupModel)
                    .textFieldStyle(.roundedBorder).autocorrectionDisabled().accessibilityLabel("Post-processing model")
            }
            Divider()
            instructionsSettings
            Divider()
            keySettings(cleanup: true)
            Text("Speech and Post-processing share a Keychain key only for the same provider and endpoint.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.disabled(!draft.postprocess)
        if draft.postprocess {
            Label("Transcript text goes to \(draft.stored.cleanup.host) after each recording.", systemImage: "cloud")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The selected mode and how many apps have their own.
    private var modesSummary: String {
        let apps = draft.modeApps.count
        let rules = apps == 0 ? "Give an app its own, such as Message in Slack."
            : apps == 1 ? "1 app has its own." : "\(apps) apps have their own."
        return "\(Modes.name(draft.mode)) is selected. \(rules)"
    }

    /// The user's instructions file, next to the settings file.
    private var instructionsFile: URL? {
        preferences.settingsPath.map {
            PostProcessingInstructions.userFile(in: URL(fileURLWithPath: $0).deletingLastPathComponent())
        }
    }

    private func readInstructions() {
        guard let file = instructionsFile else { return instructionsState = nil }
        do { instructionsState = .success(try PostProcessingInstructions.read(file).utf8.count) }
        catch { instructionsState = .failure(error as? PostProcessingInstructions.Problem ?? .unreadable) }
    }

    /// Default, Amend or Replace for the Default mode, with the file to edit and its state.
    @ViewBuilder private var instructionsSettings: some View {
        let mode = PostProcessingInstructions.Mode(rawValue: draft.instructionsMode) ?? .standard
        HStack {
            Text("Instructions")
            Spacer()
            Picker("Instructions", selection: $draft.instructionsMode) {
                Text("Default").tag("default")
                Text("Amend").tag("amend")
                Text("Replace").tag("replace")
            }.pickerStyle(.segmented).labelsHidden().frame(width: 210)
        }
        Text(Self.instructionsSummary[mode] ?? "").font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .onAppear(perform: readInstructions)
            .onChange(of: preferences.settingsPath) { readInstructions() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                readInstructions()
            }
        if let file = instructionsFile {
            let status = instructionsStatus(mode)
            HStack(spacing: 8) {
                Text(file.lastPathComponent).font(.system(size: 11, design: .monospaced)).lineLimit(1)
                    .truncationMode(.middle).help(file.path)
                Text(status.text).font(.system(size: 11)).foregroundStyle(status.warning ? colors.warning : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Edit file…") { editInstructions(file, mode: mode) }.controlSize(.small).fixedSize()
            }
        }
        if let text = try? PostProcessingInstructions.readDefault() {
            DisclosureGroup("Show default") {
                ScrollView {
                    Text(text).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 140)
            }.font(.callout)
        }
    }

    private static let instructionsSummary: [PostProcessingInstructions.Mode: String] = [
        .standard: "The Default mode sends ouvi’s built-in instructions: lists, punctuation and fillers, never answering or carrying out what you dictate. Other modes send their own.",
        .amend: "The Default mode sends ouvi’s built-in instructions, then yours. Yours win where they conflict. Other modes send their own.",
        .replace: "The Default mode sends only your instructions. Edit file… starts it from ouvi’s default. Other modes send their own."
    ]

    private func instructionsStatus(_ mode: PostProcessingInstructions.Mode) -> (text: String, warning: Bool) {
        switch instructionsState {
        case .success(let bytes): return (mode == .standard ? "Not used in Default" : "\(bytes.formatted()) bytes", false)
        case .failure(.tooLarge): return ("Too large. Keep it under 16 KB.", mode != .standard)
        case .failure(.unreadable): return ("Can’t read it. It must be yours, and only you may change it.", mode != .standard)
        case .failure(.missing), .failure(.blank), nil:
            return (mode == .replace ? "Empty. Replace needs your instructions." : "Not written yet", mode == .replace)
        }
    }

    /// Starts the file if needed (from the default for Replace) and opens it
    /// in the app that opens Markdown, or TextEdit.
    private func editInstructions(_ file: URL, mode: PostProcessingInstructions.Mode) {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try PostProcessingInstructions.create(file, mode: mode, default: (try? PostProcessingInstructions.readDefault()) ?? "")
        } catch { return instructionsState = .failure(.unreadable) }
        readInstructions()
        if NSWorkspace.shared.urlForApplication(toOpen: file) != nil {
            NSWorkspace.shared.open(file)
        } else {
            NSWorkspace.shared.open([file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                    configuration: NSWorkspace.OpenConfiguration())
        }
    }

    @ViewBuilder private func keySettings(cleanup: Bool) -> some View {
        let target = cleanup ? draft.stored.cleanup : draft.stored.speech
        let saved = cleanup ? preferences.settings?.cleanup : preferences.settings?.speech
        if saved == target {
            apiKey(provider: target.provider, cleanup: cleanup)
        } else {
            Text("Save these settings before adding a key for this endpoint.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func vocabularyControl(_ preset: ProviderPreset?) -> some View {
        Toggle(isOn: $draft.sendVocabulary) { HStack { Text("Send vocabulary to provider"); Spacer() } }.toggleStyle(.switch)
        if let note = vocabularyNote(draft.suggestion(preset)) {
            Text(note.text).font(.system(size: 11)).foregroundStyle(note.warning ? colors.warning : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var streaming: some View {
        let settings = draft.stored
        let discover = settings.provider == "openrouter" && settings.presetStreaming == nil
        let available = settings.presetStreaming ?? (!discover || checkedModel == settings.model)
        return VStack(alignment: .leading, spacing: 5) {
            Toggle(isOn: $draft.useStreaming) { HStack { Text("Stream audio"); Spacer() } }.toggleStyle(.switch).font(.body)
                .disabled(!available && !draft.useStreaming)
            if draft.useStreaming {
                Text("Cancel can’t take back audio already sent. Post-processing and modes are off while this is on.")
                    .foregroundStyle(.secondary)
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
            if draft.postprocess && !draft.useStreaming && (available || settings.streamOnly) {
                Text("Turning this on turns post-processing off: ouvi uses one or the other.").foregroundStyle(.secondary)
            }
            if discover {
                Button("Check streaming with OpenRouter") {
                    checkStatus = "Checking…"
                    Task {
                        let supported = await preferences.supportsStreaming(settings.model)
                        guard draft.stored.speech == settings.speech, draft.stored.model == settings.model else { return }
                        checkedModel = supported == true ? settings.model : nil
                        checkStatus = supported.map { $0 ? "Streaming supported." : "No compatible stream found." }
                            ?? "Check failed. Verify your saved key and realtime access."
                    }
                }.controlSize(.small).disabled(checkStatus == "Checking…" || settings.speech != preferences.settings?.speech)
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

    private static let keyLabels = ["saved": "Saved", "none": "No key", "optional": "Optional", "required": "Required"]

    /// Only whether a key is saved; Replace and Remove apply at once, through
    /// the helper, into the macOS Keychain.
    @ViewBuilder private func apiKey(provider: String, cleanup: Bool) -> some View {
        let status = (cleanup ? preferences.cleanupKeyStatus : preferences.keyStatus) ?? "required"
        let saved = status == "saved"
        HStack(spacing: 8) {
            Text("API key").fixedSize()
            Label(Self.keyLabels[status] ?? "Required", systemImage: saved ? "key.fill" : status == "none" ? "key.slash" : "key")
                .font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
                .foregroundStyle(.secondary)
                .accessibilityLabel(saved ? "API key saved in Keychain" : status == "none" ? "No key for this address" : "API key not set")
            Spacer(minLength: 0)
            if !enteringKey {
                Button(saved ? "Replace…" : "Add…") { enteringKey = true }.controlSize(.small).fixedSize()
                if saved || status == "none" {
                    Button("Remove") { preferences.removeKey(provider: provider, cleanup: cleanup) }.controlSize(.small).fixedSize()
                } else if provider == "custom" {
                    Button("No key") { preferences.useNoKey(cleanup: cleanup) }.controlSize(.small).fixedSize()
                        .help("This address takes no key. Other Custom addresses keep their own.")
                }
            }
        }
        .disabled(preferences.changingKey || !preferences.hasHelper)
        if enteringKey {
            HStack(spacing: 8) {
                SecureField("Paste the \(providerName(provider)) API key", text: $newKey)
                    .textFieldStyle(.roundedBorder).accessibilityLabel("New API key")
                Button("Save key") {
                    preferences.setKey(newKey, provider: provider, cleanup: cleanup)
                    newKey = ""
                    enteringKey = false
                }
                .controlSize(.small).disabled(newKey.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Cancel") { newKey = ""; enteringKey = false }.controlSize(.small)
            }
        }
        if let failure = preferences.keyFailure {
            Text(Preferences.explain(failure)).font(.system(size: 11)).foregroundStyle(colors.warning)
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
            intoApps
            Divider()
            field("While reviewing a transcript") {
                shortcutRow("Copy all", placeholder: Shortcut.defaultCopy, text: $draft.copyShortcut)
                shortcutRow("Dismiss", placeholder: Shortcut.defaultDismiss, text: $draft.dismissShortcut)
                if draft.shortcutsConflict {
                    Text("Each shortcut needs a different chord.")
                        .font(.system(size: 11)).foregroundStyle(colors.warning)
                }
                Text("Combine cmd, ctrl, option or shift with a key, like cmd+shift+c. Use cmd to avoid Vim conflicts.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let issue = preferences.shortcutIssue {
                    Text(issue).font(.system(size: 11)).foregroundStyle(colors.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Off by default. On, a second global shortcut dictates straight into
    /// the focused text field, which needs Accessibility; the record shortcut
    /// still opens review.
    @ViewBuilder private var intoApps: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $draft.pasteEnabled) { HStack { Text("Dictate into apps"); Spacer() } }.toggleStyle(.switch)
            Text("A second shortcut puts the transcript straight into the text field you were typing in. Record keeps opening review.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if draft.pasteEnabled {
                shortcutRow("Into app", placeholder: Shortcut.defaultPaste, text: $draft.pasteShortcut)
                Text(draft.useStreaming && draft.provider != "openrouter"
                     ? "With streaming on, ouvi types your words as they arrive, then finishes them after Stop."
                     : "ouvi pastes with ⌘V when you stop, then puts your clipboard back.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Label(accessibilityAllowed ? "Accessibility allowed" : "Needs Accessibility",
                          systemImage: accessibilityAllowed ? "checkmark.shield" : "exclamationmark.shield")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(accessibilityAllowed ? Color.secondary : colors.warning)
                    Spacer(minLength: 0)
                    if !accessibilityAllowed {
                        Button("Allow…") {
                            AutoPaste.requestTrust()
                            NSWorkspace.shared.open(AutoPaste.settingsURL)
                        }.controlSize(.small)
                    }
                }
                Text("ouvi reads only which field has focus\(cursorPlaced ? " and where its text cursor is" : ""), never its text. It never presses Return, and skips password fields.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Link("How to allow it", destination: AutoPaste.guideURL).font(.system(size: 11))
            }
        }
        .onAppear { accessibilityAllowed = AutoPaste.trusted }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityAllowed = AutoPaste.trusted
        }
    }

    /// The indicator is turned on to sit at the text cursor, which asks the app for it.
    private var cursorPlaced: Bool { draft.stored.placesAtCursor(intoApp: true) }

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
                .foregroundStyle(parsed == nil ? colors.warning : Color.secondary)
                .lineLimit(1).fixedSize().frame(minWidth: 64, alignment: .leading)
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
                Text("Open at login could not be changed.").font(.system(size: 11)).foregroundStyle(colors.warning)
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
            Text(Self.explain(failure)).font(.system(size: 11)).foregroundStyle(colors.warning)
                .fixedSize(horizontal: false, vertical: true)
        } else if section != .shortcuts && !draft.shortcutsValid {
            Text("Check the Shortcuts tab for invalid or repeated keys.").font(.callout)
        } else if section != .provider && !draft.transcriptionReady {
            Text("Finish setup in the Speech tab before saving.").font(.callout)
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

/// A segmented picker while its segments fit the width it is offered, else a
/// pop-up menu. A segmented control never shrinks below its segments, and some
/// Macs give every segment the widest one's width, so one that does not fit
/// would widen the whole page past the popover and clip it on both sides.
/// `ViewThatFits` cannot decide this: it compares ideal widths, and a
/// segmented control's ideal width is always that equal-segment one.
private struct SegmentedOrMenu<Content: View>: View {
    let picker: Content
    let alignment: HorizontalAlignment
    @State private var offered: CGFloat = 0
    @State private var needed: CGFloat = 0

    var body: some View {
        VStack(alignment: alignment, spacing: 0) {
            Color.clear.frame(height: 0)
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { offered = $0 }
            if needed <= offered + 0.5 {
                picker.pickerStyle(.segmented)
                    .onGeometryChange(for: CGFloat.self, of: \.size.width) { needed = $0 }
            } else {
                picker.pickerStyle(.menu).fixedSize()
            }
        }
    }
}
