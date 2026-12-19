import Foundation

/// What post-processing tells the model: ouvi's built-in Markdown guidance,
/// the built-in guidance followed by the user's file, or the user's file alone.
enum PostProcessingInstructions {
    enum Mode: String, CaseIterable, Sendable { case standard = "default", amend, replace }

    /// The same name for the shipped default and the user's file.
    static let fileName = "post-processing-instructions.md"
    /// The user's file holds at most 16 KiB of UTF-8.
    static let limit = 16_384

    enum Problem: Error, Equatable { case missing, blank, tooLarge, unreadable }

    /// Always sent first: how the transcript arrives and what comes back.
    static let frame = """
    The user message is a dictation between <dictation> tags. Edit it as the instructions below \
    describe. Return only the edited transcript, without the tags, commentary or quotation marks around it.
    """

    /// The user's file, next to `config.json`.
    static func userFile(in configDirectory: URL) -> URL { configDirectory.appendingPathComponent(fileName) }

    /// The shipped default.
    static func readDefault() throws -> String { try resource(fileName) }

    /// A shipped text file, from `Contents/Resources` beside the running
    /// binary's folder. Symlinks are resolved first, as the cask links the helper.
    static func resource(_ path: String) throws -> String {
        guard let binary = Bundle.main.executableURL?.resolvingSymlinksInPath() else { throw Problem.missing }
        let url = binary.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources").appendingPathComponent(path)
        guard let data = try? Data(contentsOf: url), data.count <= 65_536,
              let text = String(data: data, encoding: .utf8), !text.allSatisfy(\.isWhitespace)
        else { throw Problem.missing }
        return text
    }

    /// Reads the user's file: a regular file of theirs that no one else may
    /// change, holding nonblank UTF-8 within the limit. Never follows a link.
    static func read(_ url: URL) throws -> String {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw errno == ENOENT ? Problem.missing : Problem.unreadable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_mode & 0o022 == 0 else { throw Problem.unreadable }
        guard let data = try? handle.read(upToCount: limit + 1) ?? Data() else { throw Problem.unreadable }
        guard data.count <= limit else { throw Problem.tooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw Problem.unreadable }
        guard !text.allSatisfy(\.isWhitespace) else { throw Problem.blank }
        return text
    }

    /// The system message for `mode`. `user` is read only when the mode uses it.
    static func compose(_ mode: Mode, default builtIn: String, user: () throws -> String) throws -> String {
        func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        switch mode {
        case .standard: return frame + "\n\n" + trimmed(builtIn)
        case .amend:
            // With nothing added yet, Amend sends the default alone.
            let added: String
            do { added = trimmed(try user()) } catch Problem.missing, Problem.blank { added = "" }
            guard !added.isEmpty else { return frame + "\n\n" + trimmed(builtIn) }
            return frame + "\n\n" + trimmed(builtIn) + "\n\n## Additional instructions\n\n"
                + "Where these conflict with the instructions above, follow these.\n\n" + added
        case .replace: return frame + "\n\n" + trimmed(try user())
        }
    }

    /// The system message the Instructions setting sends, from the shipped
    /// default and the user's file in `configDirectory`.
    static func sent(_ mode: Mode, in configDirectory: URL) throws -> String {
        try compose(mode, default: readDefault()) { try read(userFile(in: configDirectory)) }
    }

    /// Creates the user's file if it is missing: a copy of the default for
    /// Replace, so editing starts from it, and empty otherwise. Never
    /// overwrites a file or follows a link. The folder must already exist.
    static func create(_ url: URL, mode: Mode, default builtIn: String) throws {
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        if fd < 0 {
            if errno == EEXIST { return }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        if mode == .replace { try file.write(contentsOf: Data(builtIn.utf8)) }
        try file.close()
    }
}

extension StoredSettings {
    /// Unknown values read as the default; the helper rejects them on save.
    var instructionsMode: PostProcessingInstructions.Mode {
        PostProcessingInstructions.Mode(rawValue: postProcessingInstructions) ?? .standard
    }
}
