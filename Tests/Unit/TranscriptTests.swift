import XCTest

final class TranscriptTests: XCTestCase {
    @MainActor
    func testReviewSavesOnlySuccessfulExplicitExportsAndPreservesBothDrafts() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TranscriptStore("", environment: ["XDG_STATE_HOME": root.path])
        XCTAssertEqual(store.folder.path, root.appendingPathComponent("ouvi/transcripts").path)
        let model = Presentation()
        model.begin()
        model.release()
        model.complete(requestID: try XCTUnwrap(model.requestID), text: "um two", cleaned: "2", store: store)
        let first = model.editorID
        model.edit("2 minutes\n日本語", session: first)
        model.copy { _ in false }
        model.showOriginal(true)
        XCTAssertEqual(model.transcript, "um two")
        XCTAssertFalse(model.copySelection("stale", session: first) { _ in true })
        XCTAssertTrue(try store.list().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        XCTAssertTrue(model.copySelection("two", session: model.editorID) { $0 == "two" })
        model.edit("um ", session: model.editorID)
        model.showOriginal(false)
        model.copy { $0 == "2 minutes\n日本語" }
        XCTAssertTrue(model.copied)
        XCTAssertFalse(model.saveFailed)
        model.copy { _ in true } // The same text again adds no second file.
        model.showOriginal(true)
        XCTAssertEqual(model.transcript, "um ")
        model.cancel()
        model.copy { _ in XCTFail(); return true }
        try store.save(" \n")
        let entries = try store.list()
        XCTAssertEqual(entries.map(\.preview), ["2 minutes", "two"])
        let latest = try XCTUnwrap(entries.first)
        XCTAssertEqual(try store.text(latest), "2 minutes\n日本語")
        func permissions(_ url: URL) throws -> Int? {
            try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        }
        XCTAssertEqual(try permissions(store.folder), 0o700)
        XCTAssertEqual(try permissions(store.folder.appendingPathComponent(latest.id)), 0o600)
        try store.delete([latest])
        XCTAssertEqual(try store.list().map(\.preview), ["two"])
    }

    func testDeleteAllExcludesUnrelatedFilesAndRejectsSwappedLinks() throws {
        let fs = FileManager.default
        let root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fs.removeItem(at: root) }
        let store = TranscriptStore(root.path)
        try store.save("saved")
        let entry = try XCTUnwrap(store.list().first)
        let file = root.appendingPathComponent(entry.id)
        let other = root.appendingPathComponent("notes.txt")
        try fs.moveItem(at: file, to: other)
        try fs.createSymbolicLink(at: file, withDestinationURL: other)
        XCTAssertThrowsError(try store.text(entry))
        XCTAssertThrowsError(try store.delete([entry]))
        try store.save("another")
        try store.delete(store.list())
        XCTAssertTrue(try store.list().isEmpty)
        XCTAssertEqual(try String(contentsOf: other, encoding: .utf8), "saved")
        try fs.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        XCTAssertThrowsError(try store.save("private"))
        XCTAssertThrowsError(try store.list())
    }

    @MainActor
    func testOldSettingsAndIndependentEndpoints() throws {
        let old = Data(#"{"editorMode":"standard","networkIsolation":"required","vocabulary":[],"transcriptionMode":"external"}"#.utf8)
        let settings = try JSONDecoder().decode(StoredSettings.self, from: old)
        XCTAssertFalse(settings.saveTranscripts || settings.postprocess)
        var draft = SettingsView.Draft(settings)
        draft.baseURL = "https://us.api.openai.com/v1"
        draft.cleanupProvider = "openrouter"
        draft.cleanupURL = "https://other.example/v1"
        draft.cleanupModel = "fixture/model"
        draft.postprocess = true
        draft.saveTranscripts = true
        draft.transcriptsDir = "/private/example"
        let saved = draft.stored
        XCTAssertEqual(saved.speech.host, "us.api.openai.com")
        XCTAssertEqual(saved.cleanup.host, "other.example")
        XCTAssertEqual(SettingsView.Draft(saved).stored, saved)
        draft.cleanupURL += "/changed"
        XCTAssertNotEqual(try saved.fingerprint(), try draft.stored.fingerprint())
        draft.choose(provider: "openrouter")
        XCTAssertNil(draft.stored.baseUrl)
    }
}
