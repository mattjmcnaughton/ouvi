import Foundation

extension Settings {
    /// The system message post-processing sends with the transcript.
    func instructions(_ settings: StoredSettings?) throws -> String {
        let mode = settings?.instructionsMode ?? .standard
        do {
            return try PostProcessingInstructions.compose(mode, default: PostProcessingInstructions.readDefault()) {
                try PostProcessingInstructions.read(PostProcessingInstructions.userFile(in: directory))
            }
        } catch let problem as PostProcessingInstructions.Problem {
            switch problem {
            case .tooLarge: throw Failure("instructions_too_large")
            case .missing, .blank: throw Failure(mode == .replace ? "instructions_missing" : "instructions_unavailable")
            case .unreadable: throw Failure("instructions_unavailable")
            }
        }
    }
}

extension Settings {
    /// The system message post-processing sends in `mode`: the Instructions
    /// setting for Default, else that mode's file. Verbatim sends nothing, so
    /// it has none.
    func instructions(_ settings: StoredSettings?, mode: String) throws -> String {
        if mode == Modes.standard { return try instructions(settings) }
        do { return try Modes.instructions(mode, in: directory) }
        catch let problem as PostProcessingInstructions.Problem {
            switch problem {
            case .tooLarge: throw Failure("instructions_too_large")
            case .missing, .blank: throw Failure("mode_missing")
            case .unreadable: throw Failure("instructions_unavailable")
            }
        }
    }
}

extension Helper {
    static let instructionsUsage = """
    ouvi instructions show | default | path  (what post-processing sends; ouvi's default; your file)
    ouvi instructions mode [default|amend|replace] | edit  (edit uses $VISUAL, $EDITOR or vi)
    """

    /// Shows, chooses and edits the post-processing instructions.
    static func instructions(_ args: [String], _ store: Settings) throws {
        let file = PostProcessingInstructions.userFile(in: store.directory)
        let settings = store.exists ? try store.load() : nil
        switch args {
        case [], ["show"]: print(try store.instructions(settings))
        case ["default"]:
            guard let text = try? PostProcessingInstructions.readDefault() else { throw Failure("instructions_unavailable") }
            print(text, terminator: text.hasSuffix("\n") ? "" : "\n")
        case ["path"]: print(file.path)
        case ["mode"]: print((settings?.instructionsMode ?? .standard).rawValue)
        case _ where args.count == 2 && args[0] == "mode" && PostProcessingInstructions.Mode(rawValue: args[1]) != nil:
            guard var settings, let mode = PostProcessingInstructions.Mode(rawValue: args[1]) else {
                throw Failure("configuration")
            }
            settings.postProcessingInstructions = mode.rawValue
            let encoder = JSONEncoder()
            encoder.keyEncodingStrategy = .convertToSnakeCase
            do { try store.save(encoder.encode(settings), replace: false) }
            catch let error as Failure { throw error }
            catch { throw Failure("config_write_failed") }
        case ["edit"]:
            let mode = settings?.instructionsMode ?? .standard
            do {
                try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                try PostProcessingInstructions.create(file, mode: mode, default: PostProcessingInstructions.readDefault())
            } catch { throw Failure("instructions_unavailable") }
            try openEditor(file)
            if mode == .standard {
                FileHandle.standardError.write(Data("Saved. Run `ouvi instructions mode amend` or `replace` to use it.\n".utf8))
            }
            do { _ = try PostProcessingInstructions.read(file) }
            catch PostProcessingInstructions.Problem.tooLarge { throw Failure("instructions_too_large") }
            catch {}
        default:
            FileHandle.standardError.write(Data((instructionsUsage + "\n").utf8))
            exit(2)
        }
    }
}
