import XCTest

final class ModesTests: XCTestCase {
    private typealias Problem = PostProcessingInstructions.Problem
    private let slack = "com.tinyspeck.slackmacgap"

    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testAModeIDIsAFileNameAndATypedNameBecomesOne() {
        for id in ["message", "stand-up", "a", "v2", String(repeating: "a", count: 32)] { XCTAssertTrue(Modes.valid(id), id) }
        for id in ["", "Message", "-lead", "two words", "../etc", "a/b", "a.md", String(repeating: "a", count: 33)] {
            XCTAssertFalse(Modes.valid(id), id)
        }
        XCTAssertEqual(Modes.id(named: "  Stand-up Notes! "), "stand-up-notes")
        XCTAssertEqual(Modes.id(named: "Café reply 2"), "caf-reply-2")
        // The two modes without a file can't be taken, and a name needs a letter or digit.
        for name in ["Default", "verbatim", "None", "   ", "!!!"] { XCTAssertNil(Modes.id(named: name), name) }
        XCTAssertEqual(Modes.name("stand-up-notes"), "Stand up notes")
        XCTAssertEqual(Modes.name("commit"), "Commit")
    }

    func testTheListIsDefaultShippedYoursThenVerbatim() throws {
        let root = try folder()
        XCTAssertEqual(Modes.list(in: root).map(\.id), ["default", "message", "email", "commit", "verbatim"])
        XCTAssertTrue(Modes.list(in: root).allSatisfy { $0.source == .builtIn })

        let modes = Modes.folder(in: root)
        try FileManager.default.createDirectory(at: modes, withIntermediateDirectories: true)
        // Only names ouvi could have given a mode count: not Default's, not another extension.
        for name in ["standup.md", "message.md", "Bad Name.md", "default.md", "verbatim.md", "none.md", "notes.txt", "aaa.md"] {
            try "Mine".write(to: modes.appendingPathComponent(name), atomically: false, encoding: .utf8)
        }
        let listed = Modes.list(in: root)
        XCTAssertEqual(listed.map(\.id), ["default", "message", "email", "commit", "aaa", "standup", "verbatim"])
        XCTAssertEqual(listed.map(\.source), [.builtIn, .edited, .builtIn, .builtIn, .custom, .custom, .builtIn])
    }

    func testYourFileWinsAndAProblemWithItNeverSendsTheShippedText() throws {
        let root = try folder()
        let shipped: (String) throws -> String = { "Shipped \($0)." }
        func problem(_ id: String) -> Problem? {
            do { _ = try Modes.text(id, in: root, shipped: shipped); return nil } catch { return error as? Problem }
        }
        XCTAssertEqual(try Modes.text("message", in: root, shipped: shipped), "Shipped message.")
        XCTAssertEqual(try Modes.instructions("message", in: root, shipped: shipped),
                       PostProcessingInstructions.frame + "\n\nShipped message.")
        XCTAssertEqual(problem("standup"), .missing, "a mode of the user's needs their file")
        // Default and Verbatim have no file, and an ID is never a path.
        for id in ["default", "verbatim", "../message", "Message"] { XCTAssertEqual(problem(id), .missing, id) }

        // Editing starts from the seed, privately, and never overwrites.
        try Modes.create("message", in: root, seed: "Seed.")
        let file = Modes.file("message", in: root)
        let attributes = FileManager.default
        XCTAssertEqual(try attributes.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(try attributes.attributesOfItem(atPath: Modes.folder(in: root).path)[.posixPermissions] as? Int, 0o700)
        try Modes.create("message", in: root, seed: "Other.")
        XCTAssertEqual(try Modes.text("message", in: root, shipped: shipped), "Seed.")
        XCTAssertThrowsError(try Modes.create("default", in: root, seed: "Seed."))

        try "\n  Write like a pirate.\n".write(to: file, atomically: false, encoding: .utf8)
        XCTAssertEqual(try Modes.instructions("message", in: root, shipped: shipped),
                       PostProcessingInstructions.frame + "\n\nWrite like a pirate.")
        try "  \n".write(to: file, atomically: false, encoding: .utf8)
        XCTAssertEqual(problem("message"), .blank, "a blank copy is not a reason to send ouvi's")
        try Data(repeating: UInt8(ascii: "a"), count: PostProcessingInstructions.limit + 1).write(to: file)
        XCTAssertEqual(problem("message"), .tooLarge)
        try "Mine".write(to: file, atomically: false, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o666], ofItemAtPath: file.path)
        XCTAssertEqual(problem("message"), .unreadable, "others could change what is sent")
    }

    func testAFileModeSendsOnlyItsOwnFileWhateverInstructionsIsSetTo() throws {
        let root = try folder()
        try "Use British spelling.".write(to: PostProcessingInstructions.userFile(in: root), atomically: false, encoding: .utf8)
        try Modes.create("standup", in: root, seed: "Three bullets.")
        for setting in PostProcessingInstructions.Mode.allCases {
            XCTAssertEqual(try Modes.sent("standup", setting: setting, in: root),
                           PostProcessingInstructions.frame + "\n\nThree bullets.", setting.rawValue)
            XCTAssertEqual(try Modes.sent("message", setting: setting, in: root) { "Shipped \($0)." },
                           PostProcessingInstructions.frame + "\n\nShipped message.", setting.rawValue)
        }
    }

    func testAnAppsRuleBeatsTheSelectedMode() {
        var settings = StoredSettings(modelId: nil)
        XCTAssertEqual(settings.mode(forApp: slack), "default")
        XCTAssertFalse(settings.usesModes)
        settings.mode = "email"
        settings.modeApps = [ModeApp(app: slack, mode: "message"), ModeApp(app: "com.apple.Terminal", mode: "verbatim")]
        XCTAssertEqual(settings.mode(forApp: slack), "message")
        XCTAssertEqual(settings.mode(forApp: "com.apple.Terminal"), "verbatim")
        XCTAssertEqual(settings.mode(forApp: "com.apple.mail"), "email", "no rule: the selected mode")
        XCTAssertEqual(settings.mode(forApp: nil), "email", "the Record button has no app")
        XCTAssertFalse(settings.usesModes, "modes do nothing while post-processing is off")
        settings.postprocess = true
        XCTAssertTrue(settings.usesModes)

        XCTAssertTrue(Modes.valid(settings.modeApps))
        XCTAssertFalse(Modes.valid(settings.modeApps + [ModeApp(app: slack, mode: "email")]), "one rule per app")
        XCTAssertFalse(Modes.valid([ModeApp(app: "not an app", mode: "email")]))
        XCTAssertFalse(Modes.valid([ModeApp(app: slack, mode: "Email")]))
    }

    /// Rules are a list, so the settings file's snake-case keys never rewrite a bundle identifier.
    func testModesSurviveTheSettingsFileAndDefaultWhenAbsent() throws {
        var settings = StoredSettings(modelId: nil)
        settings.mode = "stand-up"
        settings.modeApps = [ModeApp(app: "com.Example.My_App", mode: "message")]
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(settings)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains(#""mode":"stand-up""#), text)
        XCTAssertTrue(text.contains(#""mode_apps":[{"app":"com.Example.My_App","mode":"message"}]"#), text)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        XCTAssertEqual(try decoder.decode(StoredSettings.self, from: data), settings)

        let old = Data(#"{"editor_mode":"standard","network_isolation":"required","vocabulary":[]}"#.utf8)
        let before = try decoder.decode(StoredSettings.self, from: old)
        XCTAssertEqual(before.mode, "default")
        XCTAssertEqual(before.modeApps, [])
    }
}
