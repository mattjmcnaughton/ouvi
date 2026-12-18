import Foundation

extension Helper {
    static let transcriptsUsage = """
    ouvi transcripts list  (saved transcripts, newest first, numbered)
    ouvi transcripts show [N] | edit [N]  (N from list, default 1; edit uses $VISUAL, $EDITOR or vi)
    """

    /// Reads and edits the saved transcripts in the folder the app uses.
    static func transcripts(_ args: [String], _ settings: Settings) throws {
        if [["-h"], ["--help"], ["help"]].contains(args) { return print(transcriptsUsage) }
        let command = args.first ?? ""
        let number = args.count == 2 ? Int(args[1]) : args.count == 1 ? 1 : nil
        guard ["list", "show", "edit"].contains(command), let number, number >= 1,
              command != "list" || args.count == 1 else {
            FileHandle.standardError.write(Data((transcriptsUsage + "\n").utf8))
            exit(2)
        }
        let store = TranscriptStore(settings.exists ? try settings.load().transcriptsDir : "")
        guard let entries = try? store.list() else { throw Failure("transcripts_unavailable") }
        if command == "list" {
            let width = String(entries.count).count
            let dates = DateFormatter()
            dates.dateFormat = "yyyy-MM-dd HH:mm"
            for (index, entry) in entries.enumerated() {
                let number = String(index + 1)
                // Never let saved text send escape sequences to the terminal.
                let preview = String(entry.preview.unicodeScalars.map {
                    CharacterSet.controlCharacters.contains($0) ? " " : Character($0)
                })
                print(String(repeating: " ", count: width - number.count) + number,
                      dates.string(from: entry.date),
                      preview.count > 60 ? preview.prefix(59) + "…" : preview, separator: "  ")
            }
            return
        }
        guard entries.indices.contains(number - 1) else { throw Failure("transcript_not_found") }
        let entry = entries[number - 1]
        if command == "show" {
            guard let text = try? store.text(entry) else { throw Failure("transcripts_unavailable") }
            return print(text, terminator: text.hasSuffix("\n") ? "" : "\n")
        }
        do { _ = try store.edit(entry, with: openEditor) }
        catch let failure as Failure { throw failure }
        catch is TranscriptStore.BlankEdit { throw Failure("invalid_transcript") }
        catch { throw Failure("transcripts_unavailable") }
    }

    /// Runs the editor in the foreground as git does: through the shell, so
    /// `EDITOR="code --wait"` works, ignoring Ctrl-C here while the editor,
    /// with default signal handling, decides what it means.
    private static func openEditor(_ file: URL) throws {
        let environment = ProcessInfo.processInfo.environment
        let editor = [environment["VISUAL"], environment["EDITOR"]].lazy.compactMap { $0 }
            .first { !$0.allSatisfy(\.isWhitespace) } ?? "vi"
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var signals = sigset_t()
        sigemptyset(&signals)
        sigaddset(&signals, SIGINT)
        sigaddset(&signals, SIGQUIT)
        posix_spawnattr_setsigdefault(&attributes, &signals)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF))
        let previous = (signal(SIGINT, SIG_IGN), signal(SIGQUIT, SIG_IGN))
        defer { signal(SIGINT, previous.0); signal(SIGQUIT, previous.1) }
        let words: [String] = ["/bin/sh", "-c", editor + " \"$@\"", "sh", file.path]
        let arguments = words.map { strdup($0) }
        let variables = environment.map { strdup("\($0.key)=\($0.value)") }
        defer { (arguments + variables).forEach { free($0) } }
        var pid = pid_t()
        guard posix_spawn(&pid, "/bin/sh", nil, &attributes, arguments + [nil], variables + [nil]) == 0
        else { throw Failure("editor_failed") }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 {
            guard errno == EINTR else { throw Failure("editor_failed") }
        }
        guard status == 0 else { throw Failure("editor_failed") }
    }
}
