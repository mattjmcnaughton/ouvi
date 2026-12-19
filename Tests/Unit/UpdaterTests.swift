import XCTest

@MainActor
final class UpdaterTests: XCTestCase {
    /// A helper that answers `update check` with `reply` and `update install` with `install`.
    private func helper(_ reply: String?, check: HelperExit = HelperExit(status: 0, error: nil),
                        install: HelperExit = HelperExit(status: 0, error: nil),
                        calls: CallLog = CallLog()) -> HelperRun {
        { arguments, _, line in
            calls.append(arguments.joined(separator: " "))
            switch arguments {
            case ["update", "check"]: if let reply { line(reply) }; return check
            case ["update", "install"]: return install
            default: return HelperExit(status: 2, error: "unexpected")
            }
        }
    }

    func testComparesVersionNumbersNotText() {
        XCTAssertTrue(Updater.newer("1.10.0", than: "1.9.0"), "10 is more than 9")
        XCTAssertTrue(Updater.newer("1.2.1", than: "1.2"))
        XCTAssertFalse(Updater.newer("1.2", than: "1.2.0"), "a missing part is zero")
        XCTAssertFalse(Updater.newer("1.1.0", than: "1.2.0"))
        XCTAssertFalse(Updater.newer("2.0.0", than: "0.0.0-dev"), "a build from source is never offered an update")
    }

    func testCheckOffersOnlyANewerCaskVersion() async {
        let newer = Updater(run: helper(#"{"current":"1.1.0","latest":"1.2.0","homebrew":true}"#))
        await newer.check()
        XCTAssertEqual(newer.state, .available(current: "1.1.0", latest: "1.2.0"))
        XCTAssertEqual(newer.latest, "1.2.0")

        let same = Updater(run: helper(#"{"current":"1.2.0","latest":"1.2.0","homebrew":true}"#))
        await same.check()
        XCTAssertEqual(same.state, .upToDate("1.2.0"))
        XCTAssertNil(same.latest)
    }

    func testCopyHomebrewDidNotInstallIsNeverOffered() async {
        let updater = Updater(run: helper(#"{"current":"1.1.0","homebrew":false}"#))
        await updater.check()
        XCTAssertEqual(updater.state, .notHomebrew)
        let calls = CallLog()
        let installing = Updater(run: helper(#"{"current":"1.1.0","homebrew":false}"#, calls: calls))
        await installing.check()
        let installed = await installing.install()
        XCTAssertFalse(installed)
        XCTAssertEqual(calls.lines, ["update check"], "Install never runs without an offered update")
    }

    func testCheckFailureExplainsTheCode() async {
        let updater = Updater(run: helper(nil, check: HelperExit(status: 1, error: "update_unreachable")))
        await updater.check()
        XCTAssertEqual(updater.state, .failed(Updater.explain("update_unreachable")))
        XCTAssertTrue(Updater.explain("update_unreachable").contains("GitHub"))
    }

    func testInstallFailureIsLoggedAndShown() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = AppLog()
        log.use(directory: folder)
        let updater = Updater(run: helper(#"{"current":"1.1.0","latest":"1.2.0","homebrew":true}"#,
                                          install: HelperExit(status: 1, error: "update_failed")), log: log)
        await updater.check()
        let installed = await updater.install()
        XCTAssertFalse(installed)
        XCTAssertEqual(updater.state, .failed(Updater.explain("update_failed")))
        log.flush()
        let text = try String(contentsOf: folder.appendingPathComponent("app.log"), encoding: .utf8)
        XCTAssertTrue(text.contains(#""event":"update_failed""#) && text.contains(#""code":"update_failed""#), text)
    }

    func testInstallSucceedsOnlyWhenTheHelperDoes() async {
        let updater = Updater(run: helper(#"{"current":"1.1.0","latest":"1.2.0","homebrew":true}"#))
        await updater.check()
        let installed = await updater.install()
        XCTAssertTrue(installed)
        XCTAssertEqual(updater.state, .installing("1.2.0"), "the app reopens from here")
    }
}

final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [String] = []
    func append(_ line: String) { lock.withLock { all.append(line) } }
    var lines: [String] { lock.withLock { all } }
}
