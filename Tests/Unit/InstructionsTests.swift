import XCTest

final class InstructionsTests: XCTestCase {
    private typealias Instructions = PostProcessingInstructions

    func testEachModeComposesWhatItPromises() throws {
        let builtIn = "  Default rules.\n"
        let mine = "\nUse British spelling.\n\n"
        func compose(_ mode: Instructions.Mode, _ user: @escaping () throws -> String) throws -> String {
            try Instructions.compose(mode, default: builtIn, user: user)
        }
        let standard = try compose(.standard) { XCTFail("Default never reads the user's file"); return "" }
        XCTAssertEqual(standard, Instructions.frame + "\n\nDefault rules.")

        let amended = try compose(.amend) { mine }
        XCTAssertTrue(amended.hasPrefix(standard + "\n\n## Additional instructions"))
        XCTAssertTrue(amended.hasSuffix("follow these.\n\nUse British spelling."))
        // Amend with nothing written yet is the default alone; Replace with nothing fails.
        XCTAssertEqual(try compose(.amend) { throw Instructions.Problem.missing }, standard)
        XCTAssertEqual(try compose(.amend) { throw Instructions.Problem.blank }, standard)
        XCTAssertThrowsError(try compose(.amend) { throw Instructions.Problem.tooLarge })

        let replaced = try compose(.replace) { mine }
        XCTAssertEqual(replaced, Instructions.frame + "\n\nUse British spelling.")
        XCTAssertFalse(replaced.contains("Default rules"))
        XCTAssertThrowsError(try compose(.replace) { throw Instructions.Problem.missing }) {
            XCTAssertEqual($0 as? Instructions.Problem, .missing)
        }
    }

    func testReadsOnlyThePrivateFileWithinTheLimit() throws {
        let fs = FileManager.default
        let root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fs.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fs.removeItem(at: root) }
        let file = Instructions.userFile(in: root)
        func problem(_ url: URL = file) -> Instructions.Problem? {
            do { _ = try Instructions.read(url); return nil } catch { return error as? Instructions.Problem }
        }
        XCTAssertEqual(problem(), .missing)

        // Replace starts from the default; Amend starts empty; neither overwrites.
        try Instructions.create(file, mode: .replace, default: "Default rules.")
        XCTAssertEqual(try Instructions.read(file), "Default rules.")
        XCTAssertEqual(try fs.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        try Instructions.create(file, mode: .amend, default: "other")
        XCTAssertEqual(try Instructions.read(file), "Default rules.")
        let fresh = root.appendingPathComponent("amend.md")
        try Instructions.create(fresh, mode: .amend, default: "Default rules.")
        XCTAssertEqual(problem(fresh), .blank)

        // Exactly the limit is fine; one byte more is not.
        try Data(repeating: UInt8(ascii: "a"), count: Instructions.limit).write(to: file)
        XCTAssertEqual(try Instructions.read(file).utf8.count, Instructions.limit)
        try Data(repeating: UInt8(ascii: "a"), count: Instructions.limit + 1).write(to: file)
        XCTAssertEqual(problem(), .tooLarge)

        try "Mine".write(to: file, atomically: false, encoding: .utf8)
        try fs.setAttributes([.posixPermissions: 0o664], ofItemAtPath: file.path)
        XCTAssertEqual(problem(), .unreadable, "others could change what is sent")
        try fs.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        XCTAssertEqual(try Instructions.read(file), "Mine")

        let link = root.appendingPathComponent("link.md")
        try fs.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertEqual(problem(link), .unreadable)
        try Data([0xFF, 0xFE]).write(to: file)
        XCTAssertEqual(problem(), .unreadable)
    }

    func testUnknownModeReadsAsDefault() {
        var settings = StoredSettings(modelId: nil)
        XCTAssertEqual(settings.instructionsMode, .standard)
        settings.postProcessingInstructions = "replace"
        XCTAssertEqual(settings.instructionsMode, .replace)
        settings.postProcessingInstructions = "bogus"
        XCTAssertEqual(settings.instructionsMode, .standard)
    }
}
