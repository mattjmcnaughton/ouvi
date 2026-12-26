import Foundation

/// How a paired-helper command ended: its exit status, and its one stderr line
/// when that line is short and plain (the CLI prints only stable codes there).
public struct HelperExit: Sendable, Equatable {
    public let status: Int32
    public let error: String?
    public init(status: Int32, error: String?) { self.status = status; self.error = error }
}

/// Runs the bundled helper and forwards each stdout line as it arrives.
public typealias HelperRun = @Sendable (_ arguments: [String], _ input: Data?,
                                        _ line: @escaping @Sendable (String) -> Void) async -> HelperExit


/// How a shortcut dictation shows itself while it works: a pill, an orb or
/// Ovo the egg (`IndicatorView`), the full panel, or only the menu bar ring.
public enum IndicatorStyle: String, CaseIterable, Sendable { case pill, orb, ovo, panel, off }

/// Where the pill, orb or Ovo sits on the screen: centred under the menu bar,
/// or at a side or corner. `custom` is where Ovo was last dropped
/// (`StoredSettings.indicatorOffset`); the pill and the orb, which cannot be
/// dragged, sit under the menu bar instead.
public enum IndicatorPosition: String, CaseIterable, Sendable {
    case top, topLeft = "top_left", topRight = "top_right", left, right
    case bottomLeft = "bottom_left", bottom, bottomRight = "bottom_right"
    case custom
}

/// Where Ovo was dropped, as fractions of the room it has to move in on the
/// screen without its menu bar and Dock: 0 at the left or bottom edge, 1 at
/// the right or top. Fractions keep it on screen at any display, resolution
/// and size.
public struct IndicatorOffset: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }

    public var valid: Bool { (0...1).contains(x) && (0...1).contains(y) }
}

/// How big Ovo and the other mascots draw. Medium is the original size.
public enum OvoSize: String, CaseIterable, Sendable { case small, medium, large }

/// Which egg the Ovo indicator draws. Every one has the same states and
/// Reduce Motion behavior (`OvoPose`).
public enum OvoStyle: String, CaseIterable, Sendable {
    /// Ovo as first drawn: an outlined egg with a face.
    case classic
    /// The egg cut into the app icon's five voice bars.
    case bars
    /// An outlined egg with closed eyes and headphones.
    case headphones
    /// A filled egg inside the menu bar ring.
    case nest
    /// A bold outlined egg with a smile: the "o" of ouvi.
    case smile
    /// A raccoon with a mask, whose round ears perk up at the voice.
    case raccoon
    /// A little ghost that floats and says "ooh" with the voice.
    case ghost
    /// An owl with big eyes and ear tufts that rise with the voice.
    case owl
    /// A bunny whose long ears stand up to listen.
    case bunny
    /// A shaggy yeti whose small ears perk up at the voice.
    case yeti
    /// A hippo whose tiny ears wiggle and whose mouth opens wide with the voice.
    case hippo
}

/// The app's color theme, for every surface (`Theme`). Monochrome draws in
/// the system's ink and grays only, for anyone who wants no color at all.
public enum AppTheme: String, CaseIterable, Sendable {
    /// ouvi's own iris and voice gradient, red while recording, green when done.
    case classic
    /// No color: the system's ink everywhere.
    case monochrome
    /// The Mac's accent color, with the system red and green.
    case system
    /// Teal, with a mint-to-blue voice.
    case lagoon
    /// Orange, with a yellow-to-orange voice.
    case yolk
    /// Red and green, with a Santa hat on every mascot.
    case holiday
}

/// The settings file as the backend reads it (`ouvi settings show`).
public struct StoredSettings: Equatable, Sendable, Codable {
    /// Retained for decoding so the helper can reject local configurations.
    public var modelId: String?
    public var editorMode: String
    public var networkIsolation: String
    public var vocabulary: [String]
    /// Global shortcuts in the config syntax (see `Shortcut`).
    public var recordShortcut: String
    public var cancelShortcut: String
    /// Review's Copy all and Dismiss (`ReviewShortcuts`).
    public var copyShortcut: String
    public var dismissShortcut: String
    /// Only an explicit `external` permits uploads.
    public var transcriptionMode: String
    /// `openai`, `openrouter` or `custom`.
    public var provider: String
    /// Required for Custom, optional override for the presets.
    public var baseUrl: String?
    /// The provider's model; nil uses the preset's default.
    public var externalModel: String?
    /// Vocabulary leaves the Mac only when this is also on.
    public var sendVocabulary: Bool
    var useStreaming = false
    var saveTranscripts = false
    var transcriptsDir = ""
    var postprocess = false
    /// The helper appends each provider request's metadata to the usage log
    /// (`UsageLog`): never audio or text. Off by default.
    var trackUsage = false
    /// Usage shows estimated costs. Off by default.
    var showCosts = false
    var cleanupProvider = "openai"
    var cleanupBaseUrl: String?
    var cleanupModel: String?
    /// `default`, `amend` or `replace` (`PostProcessingInstructions.Mode`).
    var postProcessingInstructions = "default"
    /// The mode a dictation uses unless its app has a rule (`Modes`).
    var mode = Modes.standard
    /// Per-app modes, for dictations a shortcut starts in that app.
    var modeApps: [ModeApp] = []
    /// The global shortcut that dictates straight into the focused app; nil
    /// (the default) turns that off, and ouvi then never pastes or types.
    public var pasteShortcut: String?
    /// A short sound when recording starts and when it stops.
    var playSounds = true
    /// An `IndicatorStyle`: what into-app dictation shows while it works.
    public var indicatorStyle = IndicatorStyle.pill.rawValue
    /// An `IndicatorPosition`, for the pill, the orb and Ovo.
    public var indicatorPosition = IndicatorPosition.top.rawValue
    /// Where Ovo was last dropped, for the `custom` position; nil until it is.
    public var indicatorOffset: IndicatorOffset?
    /// An into-app dictation shows the pill, orb or Ovo beside the text cursor
    /// of the field it is going to, instead of at `indicatorPosition`. Off by
    /// default: it asks the app where that cursor is (`AutoPaste.caretRect`).
    public var indicatorAtCursor = false
    /// An `OvoSize`, for the Ovo indicator.
    public var ovoSize = OvoSize.medium.rawValue
    /// The record shortcut uses the indicator too, until review opens.
    public var indicatorForRecord = false
    /// An `OvoStyle`, for the Ovo indicator.
    public var ovoStyle = OvoStyle.classic.rawValue
    /// An `AppTheme`, for the whole app.
    public var theme = AppTheme.classic.rawValue
    /// Once a day, ask the Homebrew tap whether a newer ouvi is out. Off by default.
    public var checkForUpdates = false

    public var external: Bool { transcriptionMode == "external" }

    public init(modelId: String?, editorMode: String = "standard", networkIsolation: String = "required",
                vocabulary: [String] = [], recordShortcut: String = Shortcut.defaultRecord,
                cancelShortcut: String = Shortcut.defaultCancel, copyShortcut: String = Shortcut.defaultCopy,
                dismissShortcut: String = Shortcut.defaultDismiss, transcriptionMode: String = "external",
                provider: String = "openai", baseUrl: String? = nil, externalModel: String? = nil,
                sendVocabulary: Bool = false) {
        self.modelId = modelId; self.editorMode = editorMode
        self.networkIsolation = networkIsolation; self.vocabulary = vocabulary
        self.recordShortcut = recordShortcut; self.cancelShortcut = cancelShortcut
        self.copyShortcut = copyShortcut; self.dismissShortcut = dismissShortcut
        self.transcriptionMode = transcriptionMode; self.provider = provider
        self.baseUrl = baseUrl; self.externalModel = externalModel; self.sendVocabulary = sendVocabulary
    }

    enum CodingKeys: String, CodingKey {
        case modelId, editorMode, networkIsolation, vocabulary, recordShortcut, cancelShortcut
        case copyShortcut, dismissShortcut, transcriptionMode, provider, baseUrl, externalModel, sendVocabulary
        case useStreaming, saveTranscripts, transcriptsDir, postprocess, cleanupProvider, cleanupBaseUrl, cleanupModel, pasteShortcut
        case playSounds, trackUsage, showCosts
        case indicatorStyle, indicatorPosition, indicatorForRecord, ovoStyle, theme
        case indicatorOffset, ovoSize, indicatorAtCursor
        case postProcessingInstructions
        case mode, modeApps
        case checkForUpdates
    }

    /// Shortcuts and transcription default when absent, as from a helper built before them.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        modelId = try values.decodeIfPresent(String.self, forKey: .modelId)
        editorMode = try values.decode(String.self, forKey: .editorMode)
        networkIsolation = try values.decode(String.self, forKey: .networkIsolation)
        vocabulary = try values.decode([String].self, forKey: .vocabulary)
        recordShortcut = try values.decodeIfPresent(String.self, forKey: .recordShortcut) ?? Shortcut.defaultRecord
        cancelShortcut = try values.decodeIfPresent(String.self, forKey: .cancelShortcut) ?? Shortcut.defaultCancel
        copyShortcut = try values.decodeIfPresent(String.self, forKey: .copyShortcut) ?? Shortcut.defaultCopy
        dismissShortcut = try values.decodeIfPresent(String.self, forKey: .dismissShortcut) ?? Shortcut.defaultDismiss
        transcriptionMode = try values.decodeIfPresent(String.self, forKey: .transcriptionMode) ?? "local"
        provider = try values.decodeIfPresent(String.self, forKey: .provider) ?? "openai"
        baseUrl = try values.decodeIfPresent(String.self, forKey: .baseUrl)
        externalModel = try values.decodeIfPresent(String.self, forKey: .externalModel)
        sendVocabulary = try values.decodeIfPresent(Bool.self, forKey: .sendVocabulary) ?? false
        useStreaming = try values.decodeIfPresent(Bool.self, forKey: .useStreaming) ?? false
        saveTranscripts = try values.decodeIfPresent(Bool.self, forKey: .saveTranscripts) ?? false
        transcriptsDir = try values.decodeIfPresent(String.self, forKey: .transcriptsDir) ?? ""
        postprocess = try values.decodeIfPresent(Bool.self, forKey: .postprocess) ?? false
        cleanupProvider = try values.decodeIfPresent(String.self, forKey: .cleanupProvider) ?? "openai"
        cleanupBaseUrl = try values.decodeIfPresent(String.self, forKey: .cleanupBaseUrl)
        cleanupModel = try values.decodeIfPresent(String.self, forKey: .cleanupModel)
        postProcessingInstructions = try values.decodeIfPresent(String.self, forKey: .postProcessingInstructions) ?? "default"
        mode = try values.decodeIfPresent(String.self, forKey: .mode) ?? Modes.standard
        modeApps = try values.decodeIfPresent([ModeApp].self, forKey: .modeApps) ?? []
        pasteShortcut = try values.decodeIfPresent(String.self, forKey: .pasteShortcut)
        playSounds = try values.decodeIfPresent(Bool.self, forKey: .playSounds) ?? true
        trackUsage = try values.decodeIfPresent(Bool.self, forKey: .trackUsage) ?? false
        showCosts = try values.decodeIfPresent(Bool.self, forKey: .showCosts) ?? false
        indicatorStyle = try values.decodeIfPresent(String.self, forKey: .indicatorStyle) ?? IndicatorStyle.pill.rawValue
        indicatorPosition = try values.decodeIfPresent(String.self, forKey: .indicatorPosition)
            ?? IndicatorPosition.top.rawValue
        indicatorOffset = try values.decodeIfPresent(IndicatorOffset.self, forKey: .indicatorOffset)
        indicatorAtCursor = try values.decodeIfPresent(Bool.self, forKey: .indicatorAtCursor) ?? false
        ovoSize = try values.decodeIfPresent(String.self, forKey: .ovoSize) ?? OvoSize.medium.rawValue
        indicatorForRecord = try values.decodeIfPresent(Bool.self, forKey: .indicatorForRecord) ?? false
        ovoStyle = try values.decodeIfPresent(String.self, forKey: .ovoStyle) ?? OvoStyle.classic.rawValue
        theme = try values.decodeIfPresent(String.self, forKey: .theme) ?? AppTheme.classic.rawValue
        checkForUpdates = try values.decodeIfPresent(Bool.self, forKey: .checkForUpdates) ?? false
    }

    /// A missing `model_id` keeps the file's; a null `base_url` or
    /// `external_model` clears it (`ouvi settings set`).
    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(modelId, forKey: .modelId)
        try values.encode(editorMode, forKey: .editorMode)
        try values.encode(networkIsolation, forKey: .networkIsolation)
        try values.encode(vocabulary, forKey: .vocabulary)
        try values.encode(recordShortcut, forKey: .recordShortcut)
        try values.encode(cancelShortcut, forKey: .cancelShortcut)
        try values.encode(copyShortcut, forKey: .copyShortcut)
        try values.encode(dismissShortcut, forKey: .dismissShortcut)
        try values.encode(transcriptionMode, forKey: .transcriptionMode)
        try values.encode(provider, forKey: .provider)
        try values.encode(baseUrl, forKey: .baseUrl)
        try values.encode(externalModel, forKey: .externalModel)
        try values.encode(sendVocabulary, forKey: .sendVocabulary)
        try values.encode(useStreaming, forKey: .useStreaming)
        try values.encode(saveTranscripts, forKey: .saveTranscripts)
        try values.encode(transcriptsDir, forKey: .transcriptsDir)
        try values.encode(postprocess, forKey: .postprocess)
        try values.encode(cleanupProvider, forKey: .cleanupProvider)
        try values.encode(cleanupBaseUrl, forKey: .cleanupBaseUrl)
        try values.encode(cleanupModel, forKey: .cleanupModel)
        try values.encode(postProcessingInstructions, forKey: .postProcessingInstructions)
        try values.encode(mode, forKey: .mode)
        try values.encode(modeApps, forKey: .modeApps)
        try values.encode(pasteShortcut, forKey: .pasteShortcut)
        try values.encode(playSounds, forKey: .playSounds)
        try values.encode(trackUsage, forKey: .trackUsage)
        try values.encode(showCosts, forKey: .showCosts)
        try values.encode(indicatorStyle, forKey: .indicatorStyle)
        try values.encode(indicatorPosition, forKey: .indicatorPosition)
        try values.encode(indicatorOffset, forKey: .indicatorOffset)
        try values.encode(indicatorAtCursor, forKey: .indicatorAtCursor)
        try values.encode(ovoSize, forKey: .ovoSize)
        try values.encode(indicatorForRecord, forKey: .indicatorForRecord)
        try values.encode(ovoStyle, forKey: .ovoStyle)
        try values.encode(theme, forKey: .theme)
        try values.encode(checkForUpdates, forKey: .checkForUpdates)
    }

    /// Every configured shortcut: the four always present, then the paste one when on.
    public var allShortcuts: [String] {
        [recordShortcut, cancelShortcut, copyShortcut, dismissShortcut] + (pasteShortcut.map { [$0] } ?? [])
    }
}

/// A preset provider's default address, default model and suggested models, as
/// the backend reports them. `models` is empty from a helper that predates them.
public struct ProviderPreset: Equatable, Sendable, Codable {
    public let baseUrl: String
    public let model: String
    public let models: [PresetModel]
    public init(baseUrl: String, model: String, models: [PresetModel] = []) {
        self.baseUrl = baseUrl; self.model = model; self.models = models
    }

    public init(from decoder: Decoder) throws {
        enum Keys: String, CodingKey { case baseUrl, model, models }
        let values = try decoder.container(keyedBy: Keys.self)
        self.init(baseUrl: try values.decode(String.self, forKey: .baseUrl),
                  model: try values.decode(String.self, forKey: .model),
                  models: try values.decodeIfPresent([PresetModel].self, forKey: .models) ?? [])
    }
}

/// A model Settings suggests for a preset provider.
public struct PresetModel: Equatable, Sendable, Codable, Identifiable {
    public let id: String
    public let name: String
    /// Whether the model uses the vocabulary sent as `prompt`: `used`,
    /// `ignored`, or `some_providers` (only some of OpenRouter's providers for
    /// it pass the prompt on). Any other value counts as not known.
    public let vocabulary: String
    public let streaming: Bool?
    public init(id: String, name: String, vocabulary: String, streaming: Bool? = nil) {
        self.streaming = streaming
        self.id = id; self.name = name; self.vocabulary = vocabulary
    }
}

@MainActor
public final class Preferences: ObservableObject {
    public static let appName = "ouvi"
    @Published public private(set) var showingSettings = false
    /// The settings file, when it loads; nil when it is missing or broken.
    @Published public private(set) var settings: StoredSettings?
    @Published public private(set) var settingsPath: String?
    /// Whether a settings file exists, loaded or not.
    @Published public private(set) var settingsExist = false
    /// Changes each time the settings file is read, so an editor can start
    /// over; a key change reads only `apiKeys` and keeps unsaved edits.
    @Published public private(set) var settingsRevision = 0
    @Published public private(set) var saving = false
    /// The last save's stable failure code, or nil.
    @Published public private(set) var saveFailure: String?
    @Published public private(set) var saved = false
    /// Set by the shell when a global shortcut could not be registered.
    @Published public private(set) var shortcutIssue: String?
    /// The logs folder as the backend computes it (`settings show`'s
    /// `logs_dir`); nil until read, or from a helper built before logs.
    @Published public private(set) var logsDir: String?
    /// Whether an API key is saved for each provider; never the key itself.
    @Published public private(set) var apiKeys: [String: Bool] = [:]
    @Published private(set) var cleanupKey = false
    /// The saved Speech and Post-processing addresses' key: `saved`, `none` (Custom
    /// chose No key), `optional` (Custom, no key needed) or `required`.
    @Published private(set) var keyStatus: String?
    @Published private(set) var cleanupKeyStatus: String?
    @Published public private(set) var presets: [String: ProviderPreset] = [:]
    /// A key being saved or removed, and the last such failure's code.
    @Published public private(set) var changingKey = false
    @Published public private(set) var keyFailure: String?
    private let run: HelperRun?
    private let log: AppLog

    public init(run: HelperRun?, log: AppLog = .inert) { self.run = run; self.log = log }

    public var hasHelper: Bool { run != nil }

    /// A provider is chosen and, unless it is Custom, its key is saved.
    public var configured: Bool {
        guard let settings else { return false }
        return settings.provider == "custom" || apiKeys[settings.provider] != false
    }

    public func openSettings() {
        showingSettings = true
        saved = false
        saveFailure = nil
        loadSettings()
    }

    public func close() {
        showingSettings = false
    }

    /// Read only the settings file (offline), for example at launch.
    public func loadSettings() {
        Task { await readSettings() }
    }

    /// A short line for Settings when registering a shortcut failed, or nil.
    public func report(shortcutIssue: String?) {
        self.shortcutIssue = shortcutIssue
    }

    private func readSettings(keysOnly: Bool = false) async {
        guard let run else { return }
        struct Shown: Decodable {
            let path: String
            let exists: Bool
            let settings: StoredSettings?
            let logsDir: String?
            let apiKeys: [String: Bool]?
            let cleanupKey: Bool?
            let keyStatus: String?
            let cleanupKeyStatus: String?
            let presets: [String: ProviderPreset]?
        }
        let output = Collected()
        let exit = await run(["settings", "show"], nil) { output.append($0) }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard exit.status == 0, let data = output.text.data(using: .utf8),
              let shown = try? decoder.decode(Shown.self, from: data) else { return }
        cleanupKey = shown.cleanupKey ?? false
        apiKeys = shown.apiKeys ?? [:]
        keyStatus = shown.keyStatus
        cleanupKeyStatus = shown.cleanupKeyStatus
        if keysOnly { return }
        settingsPath = shown.path
        settingsExist = shown.exists
        // Published before the revision, so observers learn where to log first.
        if let logsDir = shown.logsDir, logsDir != self.logsDir { self.logsDir = logsDir }
        settings = shown.settings
        presets = shown.presets ?? [:]
        settingsRevision += 1
    }

    /// Save `key` for `provider` in the Keychain through the helper, on stdin
    /// so it never appears in a process list. The app keeps no copy.
    public func setKey(_ key: String, provider: String, cleanup: Bool = false) {
        changeKey(["key", "set", provider], cleanup: cleanup, input: Data((key + "\n").utf8), event: .apiKeySaved)
    }

    public func removeKey(provider: String, cleanup: Bool = false) {
        changeKey(["key", "remove", provider], cleanup: cleanup, input: Data(), event: .apiKeyRemoved)
    }

    /// The saved Custom address takes no key, so it never borrows another's.
    public func useNoKey(cleanup: Bool = false) {
        changeKey(["key", "none", "custom"], cleanup: cleanup, input: Data(), event: .noKeyChosen)
    }

    private func changeKey(_ arguments: [String], cleanup: Bool, input: Data, event: AppEvent) {
        guard run != nil, !changingKey else { return }
        changingKey = true
        Task { await applyKey(arguments, cleanup: cleanup, input: input, event: event) }
    }

    /// Expects `changingKey` already set, and clears it.
    @discardableResult
    private func applyKey(_ arguments: [String], cleanup: Bool, input: Data, event: AppEvent) async -> Bool {
        guard let run else { changingKey = false; return false }
        let snapshot = try? settings?.fingerprint()
        let flags = (cleanup ? ["--post-processing"] : []) + (snapshot == nil ? [] : ["--checked"])
        keyFailure = nil
        let exit = await run(arguments + flags, (snapshot ?? Data()) + input) { _ in }
        changingKey = false
        if exit.status == 0 {
            log.record(event)
        } else {
            keyFailure = exit.error ?? "credential_write_failed"
            log.record(.apiKeyChangeFailed, AppLogFields(code: keyFailure))
        }
        // Only the key status: the settings file did not change, and a new
        // revision would discard unsaved edits, such as choosing External API.
        await readSettings(keysOnly: true)
        return exit.status == 0
    }

    public func save(_ values: StoredSettings, replace: Bool = false) {
        guard run != nil, !saving else { return }
        saving = true
        Task { await write(values, replace: replace) }
    }

    /// Expects `saving` already set, and clears it.
    @discardableResult
    private func write(_ values: StoredSettings, replace: Bool) async -> Bool {
        saved = false
        saveFailure = nil
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        guard let run, let input = try? encoder.encode(values) else { saving = false; return false }
        let exit = await run(["settings", "set"] + (replace ? ["--replace"] : []), input) { _ in }
        if exit.status == 0 {
            await readSettings()
            saved = true
            log.record(.settingsSaved)
        } else {
            saveFailure = exit.error ?? "config_write_failed"
            log.record(.settingsSaveFailed, AppLogFields(code: saveFailure))
        }
        saving = false
        return exit.status == 0
    }

    /// First-run setup's one save: the settings, then `key` for their provider.
    /// In that order, because the helper binds a key to the saved address.
    /// False when either failed; `saveFailure` or `keyFailure` says which.
    public func setUp(_ values: StoredSettings, key: String?, replace: Bool = false) async -> Bool {
        guard run != nil, !saving, !changingKey else { return false }
        saving = true
        keyFailure = nil
        guard await write(values, replace: replace) else { return false }
        guard let key else { return true }
        changingKey = true
        return await applyKey(["key", "set", values.provider], cleanup: false,
                              input: Data((key + "\n").utf8), event: .apiKeySaved)
    }

    /// What a failure code means for the user. Codes come from the CLI.
    public static func explain(_ code: String) -> String {
        let base = code.split(separator: ":").first.map(String.init) ?? code
        switch base {
        case "config_unloadable":
            return "The settings file could not be read. Open Settings to replace it."
        case "config_write_failed": return "Could not save settings. Check the settings folder permissions."
        case "api_key_invalid": return "That does not look like an API key."
        case "credential_unavailable", "credential_write_failed":
            return "The Keychain could not be changed."
        default: return "Couldn’t save changes. Try again."
        }
    }

    // MARK: The paired helper

    func supportsStreaming(_ model: String) async -> Bool? {
        guard let run, let snapshot = try? settings?.fingerprint() else { return nil }
        let reply = Collected()
        let exit = await run(["streaming-models"], snapshot) { reply.append($0) }
        guard exit.status == 0 else { return nil }
        return reply.text.split(separator: "\n").contains(Substring(model))
    }

    /// Runs the bundle's own helper with the app's environment.
    public nonisolated static func helper(_ executable: URL, audio: AsyncStream<Data>? = nil,
                                          environment: [String: String] = ProcessInfo.processInfo.environment) -> HelperRun {
        { arguments, input, line in
            let child = Child(executable: executable, arguments: arguments, input: input, environment: environment)
            return await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    DispatchQueue.global().async { continuation.resume(returning: child.run(audio: audio, line: line)) }
                }
            } onCancel: { child.interrupt() }
        }
    }
}

/// Lines collected from a short command.
private final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return lines.joined(separator: "\n") }
}

/// One helper process. Interrupting before it starts means it never starts.
private final class Child: @unchecked Sendable {
    private let lock = NSLock()
    private let process = Process()
    private var started = false
    private var cancelled = false
    private static let stderrBytes = 1_024

    private let input: Data?

    init(executable: URL, arguments: [String], input: Data?, environment: [String: String]) {
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment.filter { ["HOME", "TMPDIR", "XDG_CONFIG_HOME", "XDG_STATE_HOME"].contains($0.key) }
        self.input = input
    }

    func interrupt() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
        if started, process.isRunning { process.interrupt() }
    }

    /// Blocking: run, stream stdout lines, wait. Called off the main thread.
    func run(audio: AsyncStream<Data>?, line: @escaping @Sendable (String) -> Void) -> HelperExit {
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        // Settings travel on stdin, never in arguments a process list shows.
        let feed = input.map { _ in Pipe() }
        process.standardInput = feed ?? FileHandle.nullDevice
        lock.lock()
        guard !cancelled, FileManager.default.isExecutableFile(atPath: process.executableURL?.path ?? ""),
              (try? process.run()) != nil else {
            lock.unlock()
            return HelperExit(status: -1, error: cancelled ? "interrupted" : nil)
        }
        started = true
        lock.unlock()
        if let feed, let input {
            // The app also sends captured PCM here. Drain stdout concurrently.
            let writer = feed.fileHandleForWriting
            // A helper that exits early must not take the app down with SIGPIPE.
            _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
            if let audio {
                Task.detached {
                    defer { try? writer.close() }
                    do {
                        try writer.write(contentsOf: input)
                        for await chunk in audio { try writer.write(contentsOf: chunk) }
                    } catch { self.interrupt() }
                }
            } else {
                DispatchQueue.global().async {
                    try? writer.write(contentsOf: input)
                    try? writer.close()
                }
            }
        }
        // stderr is drained alongside, so a chatty helper cannot block on it.
        var kept = Data()
        let drained = DispatchGroup()
        drained.enter()
        DispatchQueue.global().async {
            let data = errors.fileHandleForReading.readDataToEndOfFile()
            kept = data.prefix(Self.stderrBytes + 1)
            drained.leave()
        }
        var buffer = Data()
        let reader = output.fileHandleForReading
        while true {
            let chunk = reader.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while let end = buffer.firstIndex(of: 10) {
                if let text = String(data: buffer[buffer.startIndex..<end], encoding: .utf8) { line(text) }
                buffer.removeSubrange(buffer.startIndex...end)
            }
            // No line the CLI prints is this long; never grow without bound.
            if buffer.count > 1 << 20 { buffer.removeAll() }
        }
        process.waitUntilExit()
        drained.wait()
        let status = process.terminationReason == .exit ? process.terminationStatus : -1
        return HelperExit(status: status, error: Self.firstLine(kept))
    }

    private static func firstLine(_ data: Data) -> String? {
        guard !data.isEmpty, data.count <= stderrBytes,
              let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }
        guard lines.count == 1, let first = lines.first, first.count <= 400,
              !first.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else { return nil }
        return String(first)
    }
}
