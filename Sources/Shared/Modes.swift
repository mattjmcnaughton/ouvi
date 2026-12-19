import Foundation

/// A mode: one named set of post-processing instructions.
struct DictationMode: Equatable, Identifiable, Sendable {
    /// Shipped with ouvi, shipped but replaced by the user's file, or the user's own.
    enum Source: String, Equatable, Sendable { case builtIn = "built-in", edited, custom }
    let id: String
    let source: Source
    var name: String { Modes.name(id) }
}

/// One per-app rule: a shortcut dictation started in `app` (a bundle
/// identifier) uses `mode`.
public struct ModeApp: Codable, Equatable, Sendable {
    public var app: String
    public var mode: String
    public init(app: String, mode: String) { self.app = app; self.mode = mode }
}

/// Modes choose what post-processing is told. `default` is the Instructions
/// setting, `verbatim` skips post-processing, and every other mode is a
/// Markdown file: the user's `modes/<id>.md` beside `config.json`, or else the
/// one ouvi ships under the same name.
enum Modes {
    static let standard = "default"
    static let verbatim = "verbatim"
    /// Shipped as `Contents/Resources/modes/<id>.md`.
    static let shipped = ["message", "email", "commit"]
    static let folderName = "modes"
    /// Names no file mode may take: the two modes without a file, and the
    /// word `ouvi modes app` takes for no mode.
    static let reserved = [standard, verbatim, "none"]
    /// The most files listed from the user's folder.
    static let limit = 64
    /// The most per-app rules a settings file may hold.
    static let ruleLimit = 200

    /// Lowercase letters, digits and hyphens: a file name, and safe as an argument.
    static func valid(_ id: String) -> Bool {
        id.range(of: #"\A[a-z0-9][a-z0-9-]{0,31}\z"#, options: .regularExpression) != nil
    }

    /// A bundle identifier, such as `com.tinyspeck.slackmacgap`.
    static func validApp(_ id: String) -> Bool {
        id.range(of: #"\A[A-Za-z0-9][A-Za-z0-9._-]{0,154}\z"#, options: .regularExpression) != nil
    }

    /// The rules are valid ones, at most one per app.
    static func valid(_ rules: [ModeApp]) -> Bool {
        rules.count <= ruleLimit && Set(rules.map(\.app)).count == rules.count
            && rules.allSatisfy { validApp($0.app) && valid($0.mode) }
    }

    static func name(_ id: String) -> String {
        switch id {
        case standard: return "Default"
        case verbatim: return "Verbatim"
        default: return id.prefix(1).uppercased() + id.dropFirst().replacingOccurrences(of: "-", with: " ")
        }
    }

    /// A typed name as the mode ID it would get, or nil when nothing usable is left.
    static func id(named name: String) -> String? {
        let words = name.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        let id = String(words.joined(separator: "-").prefix(32))
        return valid(id) && !reserved.contains(id) ? id : nil
    }

    static func summary(_ mode: DictationMode) -> String {
        switch (mode.id, mode.source) {
        case (standard, _): return "A clean prompt for a coding agent, as Instructions sets it."
        case (verbatim, _): return "The transcript as it arrives. Nothing is sent to post-processing."
        case ("message", .builtIn): return "A chat message: your tone, plain text, no Markdown."
        case ("email", .builtIn): return "An email: greeting, paragraphs and sign-off as you say them."
        case ("commit", .builtIn): return "A Git commit message: a short subject line, then a body."
        case (_, .edited): return "Your edited copy of ouvi’s \(mode.name) mode."
        default: return "Your instructions."
        }
    }

    static func folder(in configDirectory: URL) -> URL { configDirectory.appendingPathComponent(folderName) }

    /// The user's file for a mode, whether or not it exists.
    static func file(_ id: String, in configDirectory: URL) -> URL {
        folder(in: configDirectory).appendingPathComponent(id + ".md")
    }

    /// Default, the shipped modes, the user's own by name, then Verbatim.
    /// Reads only file names; a file ouvi could not have named is skipped.
    static func list(in configDirectory: URL) -> [DictationMode] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder(in: configDirectory).path)) ?? []
        let mine = Set(names.filter { $0.hasSuffix(".md") }.map { String($0.dropLast(3)) }
            .filter { valid($0) && !reserved.contains($0) }.sorted().prefix(limit))
        return [DictationMode(id: standard, source: .builtIn)]
            + shipped.map { DictationMode(id: $0, source: mine.contains($0) ? .edited : .builtIn) }
            + mine.subtracting(shipped).sorted().map { DictationMode(id: $0, source: .custom) }
            + [DictationMode(id: verbatim, source: .builtIn)]
    }

    /// The shipped file for a mode, from `Contents/Resources/modes`.
    static func readShipped(_ id: String) throws -> String {
        try PostProcessingInstructions.resource(folderName + "/" + id + ".md")
    }

    /// A file mode's own text: the user's file when there is one, read as
    /// privately as the instructions file, else the shipped one. A user's
    /// file that is blank, too large or unreadable is a problem, never a
    /// reason to send the shipped text instead.
    static func text(_ id: String, in configDirectory: URL,
                     shipped: (String) throws -> String = readShipped) throws -> String {
        guard valid(id), !reserved.contains(id) else { throw PostProcessingInstructions.Problem.missing }
        do { return try PostProcessingInstructions.read(file(id, in: configDirectory)) }
        catch PostProcessingInstructions.Problem.missing {
            guard Self.shipped.contains(id) else { throw PostProcessingInstructions.Problem.missing }
            return try shipped(id)
        }
    }

    /// The system message a file mode sends.
    static func instructions(_ id: String, in configDirectory: URL,
                             shipped: (String) throws -> String = readShipped) throws -> String {
        PostProcessingInstructions.frame + "\n\n"
            + (try text(id, in: configDirectory, shipped: shipped)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The system message a dictation in `id` sends. Default follows the
    /// Instructions setting. Every other mode sends its own file alone: that
    /// setting and the user's instructions file never reach it.
    static func sent(_ id: String, setting: PostProcessingInstructions.Mode, in configDirectory: URL,
                     shipped: (String) throws -> String = readShipped) throws -> String {
        id == standard ? try PostProcessingInstructions.sent(setting, in: configDirectory)
            : try instructions(id, in: configDirectory, shipped: shipped)
    }

    /// Starts the user's file for a mode if it is missing, from `seed`: the
    /// shipped mode being edited, or ouvi's default for a new one. Never
    /// overwrites a file or follows a link.
    static func create(_ id: String, in configDirectory: URL, seed: String) throws {
        guard valid(id), !reserved.contains(id) else { throw PostProcessingInstructions.Problem.unreadable }
        try FileManager.default.createDirectory(at: folder(in: configDirectory), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try PostProcessingInstructions.create(file(id, in: configDirectory), mode: .replace, default: seed)
    }
}

extension StoredSettings {
    /// The mode a dictation started in `app` uses: that app's rule, else the
    /// selected mode. The Record button has no app.
    func mode(forApp app: String?) -> String {
        app.flatMap { id in modeApps.first { $0.app == id }?.mode } ?? mode
    }

    /// Whether the user has chosen anything but Default, so surfaces name the mode.
    var usesModes: Bool { postprocess && (mode != Modes.standard || !modeApps.isEmpty) }
}
