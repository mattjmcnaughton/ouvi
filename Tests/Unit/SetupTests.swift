import XCTest

@MainActor
private final class MeterCapture: NativeCapture {
    var running = false
    func start() throws { running = true }
    func stop() -> Bool { running = false; return true }
}

/// A controlled microphone: its permission, the answer to the prompt, and
/// every capture setup opened on it.
@MainActor
private final class ControlledMicrophone {
    var status: Setup.Microphone
    var answer = true
    var asked = 0
    var captures: [MeterCapture] = []
    var event: ((MicrophoneCapture.Event) -> Void)?
    init(_ status: Setup.Microphone) { self.status = status }

    var setup: Setup {
        Setup(status: { self.status },
              request: { self.asked += 1; self.status = self.answer ? .allowed : .denied; return self.answer },
              makeCapture: { _, event in
                  self.event = event
                  let capture = MeterCapture()
                  self.captures.append(capture)
                  return capture
              })
    }
}

@MainActor
final class SetupTests: XCTestCase {
    private func settle(_ condition: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    func testStartsAtTheFirstMissingPieceAndNeverOnAMacAlreadySetUp() {
        let fresh = ControlledMicrophone(.undecided)
        let setup = fresh.setup
        XCTAssertNil(setup.step, "nothing shows before the settings are read")
        setup.check(configured: false)
        XCTAssertEqual(setup.step, .provider)
        setup.check(configured: true)
        XCTAssertEqual(setup.step, .microphone)
        XCTAssertTrue(fresh.captures.isEmpty, "the microphone never opens before it is allowed")
        XCTAssertEqual(fresh.asked, 0, "only the button shows the prompt")
        setup.check(configured: false) // The key was removed in Settings.
        XCTAssertEqual(setup.step, .provider)

        let ready = ControlledMicrophone(.allowed).setup
        ready.check(configured: true)
        XCTAssertNil(ready.step)
        ready.check(configured: false) // Later changes are Settings' business, not setup's.
        XCTAssertNil(ready.step)

        let keyed = ControlledMicrophone(.undecided).setup
        keyed.check(configured: true)
        XCTAssertEqual(keyed.step, .microphone)

        let allowed = ControlledMicrophone(.allowed)
        let late = allowed.setup
        late.check(configured: false)
        XCTAssertEqual(late.step, .provider)
        XCTAssertTrue(allowed.captures.isEmpty)
        late.check(configured: true)
        XCTAssertEqual(late.step, .microphone)
        XCTAssertEqual(allowed.captures.map(\.running), [true], "an allowed microphone starts metering at once")
    }

    func testTheMicrophonePagePromptsOnceMetersAndClosesTheMicrophoneWhenLeft() async {
        let microphone = ControlledMicrophone(.undecided)
        let setup = microphone.setup
        setup.check(configured: true)
        setup.allowMicrophone()
        setup.allowMicrophone() // A double click.
        await settle { setup.microphone == .allowed }
        XCTAssertEqual(microphone.asked, 1)
        XCTAssertEqual(microphone.captures.map(\.running), [true])

        for _ in 0..<5 { microphone.event?(.level(0.1)) }
        microphone.event?(.level(.nan))
        XCTAssertEqual(setup.levels, [Float](repeating: 0.1, count: 5))
        XCTAssertFalse(setup.heard)
        XCTAssertFalse(setup.quiet, "a few quiet chunks are not yet a problem")
        for _ in 0..<Setup.quietChunks { microphone.event?(.level(Setup.voiceLevel - 0.01)) }
        XCTAssertTrue(setup.quiet)
        microphone.event?(.level(Setup.voiceLevel))
        XCTAssertTrue(setup.heard)
        XCTAssertFalse(setup.quiet)
        for _ in 0..<100 { microphone.event?(.level(2)) }
        XCTAssertEqual(setup.levels.count, Presentation.levelCount)
        XCTAssertEqual(setup.levels.last, 1, "levels are clamped to the display range")

        setup.disappeared() // The popover closed.
        XCTAssertEqual(microphone.captures.map(\.running), [false])
        let frozen = setup.levels
        microphone.event?(.level(0.9)) // A chunk queued behind the close.
        XCTAssertEqual(setup.levels, frozen)
        setup.appeared()
        XCTAssertEqual(microphone.captures.map(\.running), [false, true])
        XCTAssertEqual(setup.levels, [])
        XCTAssertFalse(setup.heard)

        setup.next()
        XCTAssertEqual(setup.step, .practice)
        XCTAssertEqual(microphone.captures.map(\.running), [false, false], "practice records through the dictation path only")
        setup.appeared()
        XCTAssertEqual(microphone.captures.count, 2)
        setup.dictated()
        XCTAssertNil(setup.step)
    }

    func testADeniedMicrophoneOpensNothingAndADictationEndsSetupFromAnyPage() async {
        let microphone = ControlledMicrophone(.undecided)
        microphone.answer = false
        let setup = microphone.setup
        setup.check(configured: true)
        setup.allowMicrophone()
        await settle { setup.microphone == .denied }
        XCTAssertTrue(microphone.captures.isEmpty)
        setup.allowMicrophone()
        XCTAssertEqual(microphone.asked, 1, "macOS shows its prompt once; afterwards the page points to System Settings")
        microphone.status = .allowed // Turned on in System Settings.
        setup.appeared()
        XCTAssertEqual(setup.microphone, .allowed)
        XCTAssertEqual(microphone.captures.map(\.running), [true])
        setup.dictated() // The shortcut was used straight from this page.
        XCTAssertNil(setup.step)
        XCTAssertEqual(microphone.captures.map(\.running), [false])
    }
}
