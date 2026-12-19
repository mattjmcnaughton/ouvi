import XCTest

/// Bytes a controlled request was handed, counted off the main thread.
private final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add(_ bytes: Int) { lock.lock(); count += bytes; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}

@MainActor
private final class ControlledRequest: DictationRequest {
    var settings: StoredSettings?
    var cleanup: CheckedContinuation<String, Error>?
    /// The mode each post-processing request named.
    var modes: [String] = []
    func clean(_ text: String, mode: String) async throws -> String {
        modes.append(mode)
        return try await withCheckedThrowingContinuation { cleanup = $0 }
    }
    var admission: CheckedContinuation<Admission, Error>?
    var result: CheckedContinuation<String, Error>?
    var finished = false
    var canRetry = false
    var closed = false
    var onClose: (() -> Void)?
    nonisolated let heard = Heard()
    nonisolated var sink: @Sendable (Data) -> Void { { [heard] in heard.add($0.count) } }
    func reserve() async throws -> Admission {
        try await withCheckedThrowingContinuation { admission = $0 }
    }
    func finish() { finished = true }
    func result() async throws -> String {
        try await withCheckedThrowingContinuation { result = $0 }
    }
    func cancel() {
        closed = true
        let notify = onClose
        onClose = nil
        notify?()
    }
}

@MainActor
private final class ControlledCapture: NativeCapture {
    var started = false
    var stopped = false
    var streamed = true
    func start() throws { started = true }
    func stop() -> Bool { stopped = true; return streamed }
}

final class DictationTests: XCTestCase {
    private static let vim = Admission(editorMode: .vim, modelID: "synthetic-model", provider: "openrouter")
    private static let standard = Admission(editorMode: .standard, modelID: "synthetic-model", provider: "openai")

    @MainActor
    func testCleanupAfterStopRespectsCancelAndKeepsOriginalOnDenial() async throws {
        for scenario in ["cancel", "denied", "success"] {
            let model = Presentation()
            let request = ControlledRequest()
            request.settings = StoredSettings(modelId: nil)
            request.settings?.postprocess = true
            request.settings?.cleanupBaseUrl = "https://chat.example/v1"
            let logs = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/state/ouvi/logs")
            defer { try? FileManager.default.removeItem(at: logs.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()) }
            let log = AppLog()
            log.use(directory: logs)
            let controller = DictationController(presentation: model, makeRequest: { request },
                permission: { true }, makeCapture: { _, _ in ControlledCapture() }, log: log)
            controller.record()
            try await wait { request.admission != nil }
            request.admission?.resume(returning: Self.standard)
            try await wait { model.stage == .recording && request.result != nil }
            XCTAssertNil(request.cleanup)
            controller.stop()
            request.result?.resume(returning: "um fifteen")
            try await wait { request.cleanup != nil }
            XCTAssertEqual(model.stage, .cleaning)
            XCTAssertEqual(model.cleanupHost, "chat.example")
            XCTAssertNil(model.transcript)
            if scenario == "cancel" { controller.cancel() }
            if scenario == "denied" {
                request.cleanup?.resume(throwing: BackendFailure(code: "external_unauthorized"))
            } else { request.cleanup?.resume(returning: "15") }
            if scenario == "cancel" {
                await Task.yield()
                XCTAssertEqual(model.stage, .cancelled)
                XCTAssertNil(model.transcript)
                model.copy { _ in XCTFail("Cancelled transcript copied"); return false }
            } else {
                try await wait { model.stage == .fallback }
                XCTAssertEqual(model.hasOriginal, scenario == "success")
                XCTAssertEqual(model.transcript, scenario == "success" ? "15" : "um fifteen")
                if scenario == "denied" { XCTAssertTrue(model.reviewNote?.contains("permissions") == true) }
            }
            // A cancelled cleanup logs neither outcome, and no line carries the text or the address.
            try await Task.sleep(for: .milliseconds(50))
            log.flush()
            let raw = try String(contentsOf: logs.appendingPathComponent(AppLog.fileName), encoding: .utf8)
            XCTAssertFalse(raw.contains("fifteen") || raw.contains("chat.example"))
            XCTAssertEqual(raw.contains("\"cleanup_completed\",\"duration_ms\""), scenario == "success")
            XCTAssertEqual(raw.contains("\"cleanup_failed\",\"code\":\"external_unauthorized\""), scenario == "denied")
            XCTAssertEqual(raw.contains("cleanup_"), scenario != "cancel")
        }
    }

    /// The app a shortcut started in chooses the mode; the Record button uses
    /// the selected one. Verbatim never asks for post-processing.
    @MainActor
    func testTheAppsModeChoosesTheInstructionsAndVerbatimSendsNothing() async throws {
        let slack = "com.tinyspeck.slackmacgap", terminal = "com.apple.Terminal"
        let cases: [(app: String?, mode: String, name: String)] = [
            (slack, "message", "Message"), (terminal, "verbatim", "Verbatim"), (nil, "email", "Email"),
            ("com.apple.Notes", "email", "Email"), (slack, "missing", "Message")
        ]
        for scenario in cases {
            let model = Presentation()
            let request = ControlledRequest()
            var settings = StoredSettings(modelId: nil)
            settings.postprocess = true
            settings.mode = "email"
            settings.modeApps = [ModeApp(app: slack, mode: "message"), ModeApp(app: terminal, mode: "verbatim")]
            request.settings = settings
            let controller = DictationController(presentation: model, makeRequest: { request },
                permission: { true }, makeCapture: { _, _ in ControlledCapture() })
            controller.record(source: .shortcut, app: scenario.app)
            try await wait { request.admission != nil }
            XCTAssertEqual(model.mode, scenario.name, "named from the first moment")
            request.admission?.resume(returning: Self.standard)
            try await wait { model.stage == .recording && request.result != nil }
            // A rule changed now belongs to the next dictation, not this one.
            request.settings?.modeApps = []
            request.settings?.mode = "commit"
            controller.stop()
            request.result?.resume(returning: "um fifteen")
            if scenario.mode == "verbatim" {
                try await wait { model.stage == .fallback }
                XCTAssertEqual(request.modes, [], "Verbatim sends nothing to post-processing")
                XCTAssertEqual(model.transcript, "um fifteen")
                XCTAssertFalse(model.hasOriginal)
                XCTAssertEqual(model.reviewNote, "Verbatim mode: not post-processed.")
                continue
            }
            try await wait { request.cleanup != nil }
            XCTAssertEqual(request.modes, [scenario.mode == "missing" ? "message" : scenario.mode])
            if scenario.mode == "missing" {
                request.cleanup?.resume(throwing: BackendFailure(code: "mode_missing"))
                try await wait { model.stage == .fallback }
                XCTAssertEqual(model.transcript, "um fifteen")
                XCTAssertTrue(model.reviewNote?.contains("Message mode has no instructions") == true, model.reviewNote ?? "")
            } else {
                request.cleanup?.resume(returning: "15")
                try await wait { model.stage == .fallback }
                XCTAssertEqual(model.transcript, "15")
                XCTAssertTrue(model.reviewNote?.hasSuffix("· \(scenario.name) mode") == true, model.reviewNote ?? "")
            }
            XCTAssertNil(model.mode, "review is no longer a request")
        }
        // Someone who never chose a mode sees and sends nothing new.
        let model = Presentation()
        let request = ControlledRequest()
        request.settings = StoredSettings(modelId: nil)
        request.settings?.postprocess = true
        let controller = DictationController(presentation: model, makeRequest: { request },
            permission: { true }, makeCapture: { _, _ in ControlledCapture() })
        controller.record(source: .shortcut, app: slack)
        try await wait { request.admission != nil }
        XCTAssertNil(model.mode)
        request.admission?.resume(returning: Self.standard)
        try await wait { model.stage == .recording && request.result != nil }
        controller.stop()
        request.result?.resume(returning: "um fifteen")
        try await wait { request.cleanup != nil }
        XCTAssertEqual(request.modes, ["default"])
        request.cleanup?.resume(returning: "15")
        try await wait { model.stage == .fallback }
        XCTAssertFalse(model.reviewNote?.contains("mode") == true, model.reviewNote ?? "")
    }

    @MainActor
    func testLiveUnicodeReviewAndEmptyRecognitionDifferFromEmptyCapture() async throws {
        for text in ["Live controlled λ.\nSecond line 😀", "", "no-capture"] {
            let model = Presentation()
            let request = ControlledRequest()
            let capture = ControlledCapture()
            if text == "no-capture" { capture.streamed = false }
            let controller = DictationController(presentation: model, makeRequest: { request },
                permission: { true }, makeCapture: { _, _ in capture })
            controller.record()
            try await wait { request.admission != nil }
            request.admission?.resume(returning: Self.vim)
            try await wait { model.stage == .recording }
            XCTAssertEqual(model.modelID, "synthetic-model")
            XCTAssertEqual(model.provider, "openrouter")
            controller.stop()
            if text == "no-capture" {
                XCTAssertFalse(request.finished, "an empty capture never ends the upload body")
                XCTAssertEqual(model.stage, .issue(.microphoneUnavailable))
            } else {
                XCTAssertTrue(request.finished)
                XCTAssertEqual(model.stage, .transcribing)
                try await wait { request.result != nil }
                request.result?.resume(returning: text)
                try await wait { model.stage != .transcribing }
                XCTAssertEqual(model.stage, text.isEmpty ? .noSpeech : .fallback)
                XCTAssertEqual(model.transcript, text.isEmpty ? nil : text)
                XCTAssertEqual(model.editorMode, .vim)
                XCTAssertFalse(model.copied)
                var clipboard = "Existing clipboard"
                model.copy { clipboard = $0; return true }
                XCTAssertEqual(clipboard, text.isEmpty ? "Existing clipboard" : text)
            }
            XCTAssertTrue(request.closed)
            XCTAssertTrue(capture.stopped)
        }
    }

    /// Into-app delivery: delivered transcripts skip review; a refused one
    /// lands in review with the reason, and never in the app.
    @MainActor
    func testIntoAppDeliveryPastesOrFallsBackToReviewWithAReason() async throws {
        for refusal in [nil, PasteRefusal.focusMoved] {
            let model = Presentation()
            let request = ControlledRequest()
            var pasted: [String] = []
            let delivery = AppDelivery(appName: "TextEdit", check: { refusal }, type: { _ in XCTFail("typed") },
                                       paste: { pasted.append($0); return nil })
            let controller = DictationController(presentation: model, makeRequest: { request },
                permission: { true }, makeCapture: { _, _ in ControlledCapture() })
            controller.record(source: .shortcut, delivery: delivery)
            try await wait { request.admission != nil }
            request.admission?.resume(returning: Self.standard)
            try await wait { model.stage == .recording }
            controller.stop()
            try await wait { request.result != nil }
            request.result?.resume(returning: "Into the app.")
            try await wait { model.stage != .transcribing }
            XCTAssertEqual(model.destination, refusal == nil ? "TextEdit" : nil,
                           "only a transcript that went into the app names it afterwards")
            if refusal == nil {
                XCTAssertEqual(pasted, ["Into the app."])
                XCTAssertEqual(model.stage, .delivered)
                XCTAssertNil(model.transcript, "a delivered transcript is not kept for review")
                var clipboard = "Existing clipboard"
                model.copy { clipboard = $0; return true }
                XCTAssertEqual(clipboard, "Existing clipboard")
                model.acknowledgeDelivery()
                XCTAssertEqual(model.stage, .ready)
                XCTAssertNil(model.destination)
            } else {
                XCTAssertEqual(pasted, [], "a moved focus never receives the paste")
                XCTAssertEqual(model.stage, .fallback)
                XCTAssertEqual(model.transcript, "Into the app.")
                XCTAssertEqual(model.pasteNote, PasteRefusal.focusMoved.note)
            }
        }
    }

    /// Streamed deltas are typed as they arrive; the final transcript types
    /// only what is missing, and typing stops for good once focus moves.
    @MainActor
    func testStreamedTypingCompletesOnlyTheRemainderAndStopsWhenFocusMoves() {
        var focused = true
        var typed = "", pasted: [String] = []
        let delivery = AppDelivery(appName: "Notes", check: { focused ? nil : .focusMoved },
                                   type: { typed += $0 }, paste: { pasted.append($0); return nil })
        delivery.append("Meet at ")
        delivery.append("the ferry ")
        XCTAssertNil(delivery.finish("Meet at the ferry terminal."))
        XCTAssertEqual(typed, "Meet at the ferry terminal.")
        XCTAssertEqual(pasted, [], "streamed text is completed by typing, not pasted again")
        delivery.append(" late delta")
        XCTAssertEqual(typed, "Meet at the ferry terminal.", "nothing is typed after the final transcript")

        typed = ""
        let revised = AppDelivery(appName: "Notes", check: { nil }, type: { typed += $0 }, paste: { _ in nil })
        revised.append("Meat at ")
        XCTAssertEqual(revised.finish("Meet at nine."), .differs, "never types over a revised prefix")

        typed = ""
        let moving = AppDelivery(appName: "Notes", check: { focused ? nil : .focusMoved },
                                 type: { typed += $0 }, paste: { _ in nil })
        moving.append("One ")
        focused = false
        moving.append("two ")
        focused = true
        moving.append("three ")
        XCTAssertEqual(typed, "One ", "typing never resumes after focus moved away")
        XCTAssertEqual(moving.finish("One two three."), .focusMoved)
    }

    @MainActor
    func testTheMicrophoneOpensBeforeTheHelperAnswersAndKeepsTheFirstWords() async throws {
        let model = Presentation()
        let request = ControlledRequest()
        let capture = ControlledCapture()
        var sink: (@Sendable (Data) -> Void)?
        var cues: [DictationController.Cue] = []
        let controller = DictationController(presentation: model, makeRequest: { request },
            permission: { true }, makeCapture: { forward, _ in sink = forward; return capture },
            cue: { cues.append($0) })
        controller.record()
        try await wait { request.admission != nil }
        // The helper has not answered yet: capture and the clock already run.
        XCTAssertTrue(capture.started)
        XCTAssertEqual(model.stage, .awaitingAdmission)
        let began = try XCTUnwrap(model.recordingStarted)
        XCTAssertEqual(cues, [.start])
        sink?(Data(count: 640))
        request.admission?.resume(returning: Self.standard)
        try await wait { model.stage == .recording }
        sink?(Data(count: 320))
        XCTAssertEqual(request.heard.value, 960, "audio from before admission is part of the recording")
        XCTAssertEqual(model.recordingStarted, began)
        controller.stop()
        XCTAssertTrue(request.finished)
        XCTAssertEqual(cues, [.start, .stop])
        controller.cancel()

        // A helper that refuses these settings ends the capture it never admitted.
        let refused = ControlledRequest()
        let unused = ControlledCapture()
        cues = []
        let second = DictationController(presentation: model, makeRequest: { refused },
            permission: { true }, makeCapture: { _, _ in unused }, cue: { cues.append($0) })
        second.record()
        try await wait { refused.admission != nil }
        refused.admission?.resume(throwing: BackendFailure(code: "credential_unavailable"))
        try await wait { model.stage != .awaitingAdmission }
        XCTAssertEqual(model.stage, .issue(.externalKey))
        XCTAssertTrue(unused.started)
        XCTAssertTrue(unused.stopped)
        XCTAssertFalse(refused.finished, "audio captured before a refusal is never sent")
        XCTAssertTrue(refused.closed)
        XCTAssertEqual(cues, [.start])
    }

    @MainActor
    func testCancelDuringAdmissionStopsCaptureAndLateResultNeverCopies() async throws {
        let model = Presentation()
        let request = ControlledRequest()
        let capture = ControlledCapture()
        let controller = DictationController(presentation: model, makeRequest: { request },
            permission: { true }, makeCapture: { _, _ in capture })
        controller.record()
        try await wait { request.admission != nil }
        XCTAssertTrue(capture.started)
        controller.cancel()
        XCTAssertTrue(capture.stopped)
        let resumed = expectation(description: "Late admission processed and released")
        request.onClose = { resumed.fulfill() }
        request.admission?.resume(returning: Self.vim)
        await fulfillment(of: [resumed], timeout: 2)
        XCTAssertFalse(request.finished)
        XCTAssertTrue(request.closed)
        XCTAssertEqual(model.stage, .cancelled)
        XCTAssertNil(model.transcript)
    }

    @MainActor
    func testStopCapConvergeAndCancellationWinsAgainstDelayedResult() async throws {
        for limitFirst in [false, true] {
            let model = Presentation()
            let request = ControlledRequest()
            let capture = ControlledCapture()
            var event: ((MicrophoneCapture.Event) -> Void)?
            let controller = DictationController(presentation: model, makeRequest: { request },
                permission: { true }, makeCapture: { event = $1; return capture })
            controller.record()
            try await wait { request.admission != nil }
            request.admission?.resume(returning: Self.standard)
            try await wait { model.stage == .recording }
            event?(.warning)
            XCTAssertTrue(model.nearLimit)
            if limitFirst { event?(.limit) } else { controller.stop() }
            XCTAssertTrue(request.finished)
            XCTAssertEqual(model.stage, .transcribing)
            // The opposite completion trigger must not start a second completion.
            request.finished = false
            if limitFirst { controller.stop() } else { event?(.limit) }
            XCTAssertFalse(request.finished)
            XCTAssertTrue(capture.stopped)
            try await wait { request.result != nil }
            controller.cancel()
            let resumed = expectation(description: "Late result processed and released")
            request.onClose = { resumed.fulfill() }
            request.result?.resume(returning: "Late controlled text must not appear")
            // No actor suspension occurs between this release callback and the
            // controller's visibility guard/completion. Assert only after it ran.
            await fulfillment(of: [resumed], timeout: 2)
            XCTAssertEqual(model.stage, .cancelled)
            XCTAssertNil(model.transcript)
            var copied = false
            model.copy { _ in copied = true; return true }
            XCTAssertFalse(copied)
            XCTAssertTrue(request.closed)
        }
    }

    @MainActor
    func testCaptureLevelsAndFailureDetailReachThePresentation() async throws {
        let model = Presentation()
        let request = ControlledRequest()
        let capture = ControlledCapture()
        var event: ((MicrophoneCapture.Event) -> Void)?
        let controller = DictationController(presentation: model, makeRequest: { request },
            permission: { true }, makeCapture: { _, callback in event = callback; return capture })
        controller.record()
        try await wait { request.admission != nil }
        request.admission?.resume(returning: Self.standard)
        try await wait { model.stage == .recording }
        event?(.level(0.4))
        XCTAssertEqual(model.levels, [0.4])
        controller.stop()
        event?(.level(0.9)) // A chunk queued behind Stop is not part of the trace.
        XCTAssertEqual(model.levels, [0.4])
        controller.cancel()

        // The helper's stable codes; a provider failure never falls back to another provider.
        let failures: [(BackendFailure, DemoIssue)] = [
            (.configuration, .configuration),
            (BackendFailure(code: "credential_unavailable"), .externalKey),
            (BackendFailure(code: "external_unauthorized"), .externalKey),
            (BackendFailure(code: "external_unreachable"), .externalUnreachable),
            (BackendFailure(code: "external_rejected"), .externalFailed),
            (BackendFailure(code: "external_failed"), .externalFailed),
            (BackendFailure(code: "result_too_large"), .resultTooLarge),
            (BackendFailure(code: "invalid_audio"), .microphoneUnavailable),
            (BackendFailure(code: "unexpected_synthetic_code"), .workerFailed),
        ]
        for (failure, issue) in failures {
            let refused = ControlledRequest()
            let controller = DictationController(presentation: model, makeRequest: { refused },
                permission: { true }, makeCapture: { _, _ in ControlledCapture() })
            controller.record()
            try await wait { refused.admission != nil }
            refused.admission?.resume(throwing: failure)
            try await wait { model.stage != .awaitingAdmission }
            XCTAssertEqual(model.stage, .issue(issue))
        }
    }

    @MainActor
    func testCaptureRestartKeepsRecordingAndEachCaptureEndingSaysWhy() async throws {
        let model = Presentation()
        let request = ControlledRequest()
        let capture = ControlledCapture()
        var event: ((MicrophoneCapture.Event) -> Void)?
        let logs = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/state/ouvi/logs")
        defer { try? FileManager.default.removeItem(at: logs.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()) }
        let log = AppLog()
        log.use(directory: logs)
        let controller = DictationController(presentation: model, makeRequest: { request },
            permission: { true }, makeCapture: { event = $1; return capture }, log: log)
        controller.record()
        try await wait { request.admission != nil }
        // The microphone is already open while the helper checks settings.
        event?(.restarted(AppLogFields(reason: "engine_stopped", sampleRate: 48_000, channels: 2,
                                       deviceChanged: true)))
        request.admission?.resume(returning: Self.standard)
        try await wait { model.stage == .recording }
        // macOS reconfigured the input; capture restarted on 44.1 kHz mono.
        event?(.restarted(AppLogFields(reason: "configuration_change", sampleRate: 44_100, channels: 1,
                                       deviceChanged: false)))
        XCTAssertEqual(model.stage, .recording)
        XCTAssertFalse(capture.stopped)
        event?(.failed(AppLogFields(reason: "restart_failed", status: -10868, sampleRate: 0, channels: 0,
                                    deviceChanged: true)))
        XCTAssertEqual(model.stage, .issue(.microphoneUnavailable))
        XCTAssertTrue(capture.stopped)
        XCTAssertTrue(request.closed)
        log.flush()
        let lines = try String(contentsOf: logs.appendingPathComponent(AppLog.fileName), encoding: .utf8)
            .split(separator: "\n").map { try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]) }
        let restarts = lines.filter { $0["event"] as? String == "capture_restarted" }
        XCTAssertEqual(restarts.map { $0["reason"] as? String }, ["engine_stopped", "configuration_change"])
        let restarted = try XCTUnwrap(restarts.last)
        XCTAssertEqual(restarted["sample_rate"] as? Int, 44_100)
        XCTAssertEqual(restarted["channels"] as? Int, 1)
        XCTAssertEqual(restarted["device_changed"] as? Bool, false)
        let failed = try XCTUnwrap(lines.first { $0["event"] as? String == "dictation_failed" })
        XCTAssertEqual(failed["code"] as? String, "microphone_failed")
        XCTAssertEqual(failed["stage"] as? String, "microphoneUnavailable")
        XCTAssertEqual(failed["reason"] as? String, "restart_failed")
        XCTAssertEqual(failed["status"] as? Int, -10868)
        XCTAssertEqual(failed["device_changed"] as? Bool, true)
    }

    @MainActor
    func testFailedBatchCanRetryWithoutRecaptureOrDismiss() async throws {
        for ending in ["success", "cancel", "dismiss", "stream"] {
            let model = Presentation()
            let request = ControlledRequest()
            var captures = 0
            let controller = DictationController(presentation: model, makeRequest: { request },
                permission: { true }, makeCapture: { _, _ in captures += 1; return ControlledCapture() })
            controller.record()
            try await wait { request.admission != nil }
            request.admission?.resume(returning: Self.vim)
            try await wait { model.stage == .recording && request.result != nil }
            controller.stop()
            request.canRetry = ending != "stream"
            for _ in 0..<2 {
                let id = model.requestID
                request.result?.resume(throwing: BackendFailure(code: "external_unreachable"))
                request.result = nil
                try await wait { model.stage == .issue(.externalUnreachable) }
                XCTAssertNil(model.requestID)
                if ending == "stream" {
                    XCTAssertFalse(model.canRetry)
                    XCTAssertTrue(request.closed)
                    break
                }
                XCTAssertTrue(model.canRetry)
                XCTAssertFalse(request.closed)
                if ending == "dismiss" {
                    controller.cancel()
                    controller.retry()
                    XCTAssertEqual(model.stage, .ready)
                    break
                }
                controller.retry()
                controller.retry()
                XCTAssertEqual(model.stage, .transcribing)
                XCTAssertNotEqual(model.requestID, id)
                try await wait { request.result != nil }
            }
            if ending == "cancel" || ending == "success" {
                if ending == "cancel" { controller.cancel() }
                let delivered = expectation(description: "Result handled")
                request.onClose = { delivered.fulfill() }
                request.result?.resume(returning: "Recovered")
                await fulfillment(of: [delivered], timeout: 2)
                XCTAssertEqual(model.stage, ending == "cancel" ? .cancelled : .fallback)
                XCTAssertEqual(model.transcript, ending == "cancel" ? nil : "Recovered")
                XCTAssertEqual(model.editorMode, .vim)
            }
            XCTAssertFalse(model.canRetry)
            XCTAssertTrue(request.closed)
            XCTAssertEqual(captures, 1)
        }
    }

    @MainActor
    func testAnAnswerBeforeStopEndsTheRequest() async throws {
        // The helper may answer before the body ends (a provider error mid-stream).
        // Text before Stop is not a result: the body never ended.
        let early: [(Result<String, Error>, DemoIssue)] = [
            (.failure(BackendFailure(code: "external_unreachable")), .externalUnreachable),
            (.success("Premature synthetic text"), .workerFailed),
        ]
        for (answer, issue) in early {
            let model = Presentation()
            let request = ControlledRequest()
            let capture = ControlledCapture()
            let controller = DictationController(presentation: model, makeRequest: { request },
                permission: { true }, makeCapture: { _, _ in capture })
            controller.record()
            try await wait { request.admission != nil }
            request.admission?.resume(returning: Self.standard)
            try await wait { model.stage == .recording && request.result != nil }
            request.result?.resume(with: answer)
            try await wait { model.stage != .recording }
            XCTAssertEqual(model.stage, .issue(issue))
            XCTAssertNil(model.transcript)
            XCTAssertTrue(capture.stopped)
            XCTAssertTrue(request.closed)
            XCTAssertFalse(request.finished)
        }
    }

    @MainActor
    func testPermissionDeniedReleasesReservationAndCanRetry() async throws {
        let model = Presentation()
        let request = ControlledRequest()
        var captures = 0
        let controller = DictationController(presentation: model, makeRequest: { request },
            permission: { false }, makeCapture: { _, _ in captures += 1; return ControlledCapture() })
        controller.record()
        try await wait { model.stage != .awaitingAdmission }
        XCTAssertEqual(model.stage, .issue(.microphonePermission))
        XCTAssertNil(request.admission, "without the microphone the helper is never asked")
        XCTAssertTrue(request.closed)
        XCTAssertEqual(captures, 0)
        model.reset()
        XCTAssertEqual(model.stage, .ready)
    }

    @MainActor
    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !condition() {
            guard ContinuousClock.now < deadline else {
                XCTFail("Timed out waiting for controlled boundary")
                throw CaptureFailure.device
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
