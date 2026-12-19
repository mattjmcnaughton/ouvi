import Foundation

extension Helper {
    static let modesUsage = """
    ouvi modes [list] | show ID | path ID | edit ID  (edit uses $VISUAL, $EDITOR or vi)
    ouvi modes use ID | app BUNDLE_ID ID|none  (the selected mode; one app's mode)
      A mode sends only its own file, which show prints; `ouvi instructions` changes the default mode alone.
      edit message|email|commit starts your copy from ouvi's text; delete the file path prints to get ouvi's back.
    """

    /// Lists, shows, edits and chooses post-processing modes.
    static func modes(_ args: [String], _ store: Settings) throws {
        let settings = store.exists ? try store.load() : nil
        let known = Modes.list(in: store.directory)
        /// A mode the list has, or the stable code for one it does not.
        func mode(_ id: String) throws -> DictationMode {
            guard let mode = known.first(where: { $0.id == id }) else { throw Failure("mode_missing") }
            return mode
        }
        func save(_ change: (inout StoredSettings) -> Void) throws {
            guard var settings else { throw Failure("configuration") }
            change(&settings)
            let encoder = JSONEncoder()
            encoder.keyEncodingStrategy = .convertToSnakeCase
            do { try store.save(encoder.encode(settings), replace: false) }
            catch let error as Failure { throw error }
            catch { throw Failure("config_write_failed") }
        }
        switch args {
        case [], ["list"]:
            let width = known.map(\.id.count).max() ?? 0
            for mode in known {
                let apps = settings?.modeApps.filter { $0.mode == mode.id }.map(\.app) ?? []
                let marks = [mode.id == (settings?.mode ?? Modes.standard) ? "selected" : nil,
                             apps.isEmpty ? nil : apps.joined(separator: ", ")].compactMap { $0 }
                print(([mode.id.padding(toLength: width, withPad: " ", startingAt: 0), mode.source.rawValue]
                       + (marks.isEmpty ? [] : [marks.joined(separator: "; ")])).joined(separator: "  "))
            }
        case _ where args.count == 2 && args[0] == "show":
            let mode = try mode(args[1])
            if mode.id == Modes.verbatim { return print("Verbatim sends nothing to post-processing.") }
            print(try store.instructions(settings, mode: mode.id))
        case _ where args.count == 2 && args[0] == "path":
            guard Modes.valid(args[1]), !Modes.reserved.contains(args[1]) else { throw Failure("mode_missing") }
            print(Modes.file(args[1], in: store.directory).path)
        case _ where args.count == 2 && args[0] == "edit":
            // A new name starts from ouvi's default; a shipped mode from its own text.
            let id = args[1]
            guard Modes.valid(id), !Modes.reserved.contains(id) else { throw Failure("mode_missing") }
            do {
                let seed = Modes.shipped.contains(id) ? try Modes.readShipped(id) : try PostProcessingInstructions.readDefault()
                try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                try Modes.create(id, in: store.directory, seed: seed)
            } catch { throw Failure("instructions_unavailable") }
            let file = Modes.file(id, in: store.directory)
            try openEditor(file)
            do { _ = try PostProcessingInstructions.read(file) }
            catch PostProcessingInstructions.Problem.tooLarge { throw Failure("instructions_too_large") }
            catch {}
        case _ where args.count == 2 && args[0] == "use":
            let id = try mode(args[1]).id
            try save { $0.mode = id }
        case _ where args.count == 3 && args[0] == "app":
            guard Modes.validApp(args[1]) else { throw Failure("config_invalid: modes") }
            let id = args[2] == "none" ? nil : try mode(args[2]).id
            try save { settings in
                settings.modeApps.removeAll { $0.app == args[1] }
                if let id { settings.modeApps.append(ModeApp(app: args[1], mode: id)) }
            }
        default:
            FileHandle.standardError.write(Data((modesUsage + "\n").utf8))
            exit(2)
        }
    }
}
