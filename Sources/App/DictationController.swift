import Foundation

@MainActor
protocol DictationRequest: AnyObject {
    var settings: StoredSettings? { get }
    /// Post-processes `text` with `mode`'s instructions (`Modes`).
    func clean(_ text: String, mode: String) async throws -> String
    /// Reads status, reserves the slot and opens the streaming upload.
    func reserve() async throws -> Admission
    /// Thread-safe: forwards canonical PCM to the open upload as capture produces it.
    nonisolated var sink: @Sendable (Data) -> Void { get }
    /// Ends the upload body. The outcome arrives through `result()`.
    func finish()
    /// Only a complete batch can be submitted through result() again.
    var canRetry: Bool { get }
    /// The upload's outcome, which the server may send before the body ends.
    func result() async throws -> String
    /// Closes the upload without ending its body; never waits for a reply.
    func cancel()
}

@MainActor
protocol NativeCapture: AnyObject {
    func start() throws
    /// Stops capture. True only when it streamed audio and did not fail.
    @discardableResult func stop() -> Bool
}

extension MicrophoneCapture: NativeCapture {}

/// Serializes admission, capture, cancellation and result visibility. Backend
/// disconnection releases only this client's reservation; never stops the server.
@MainActor
public final class DictationController {
    private let presentation: Presentation
    private let makeRequest: () -> DictationRequest
    private let permission: () async -> Bool
    private let makeCapture: (@escaping @Sendable (Data) -> Void,
                              @escaping (MicrophoneCapture.Event) -> Void) -> NativeCapture
    private var request: DictationRequest?
    /// Where the current request's transcript goes instead of review, kept for a retry.
    private var delivery: AppDelivery?
    /// The current request's mode, chosen when it started and kept for a retry.
    private var mode = Modes.standard
    private var capture: NativeCapture?
    private var task: Task<Void, Never>?
    private var outcome: Task<Void, Never>?
    private let log: AppLog
    /// Canonical PCM bytes sent for the current request, counted off the main thread.
    private var sent = ByteCount()
    /// When capture started, then when Stop ended the body: for `duration_ms`.
    private var mark: ContinuousClock.Instant?
    private let cue: (Cue) -> Void

    /// The moments a recording makes a sound: the microphone opening, and Stop.
    public enum Cue: Equatable, Sendable { case start, stop }

    init(presentation: Presentation, makeRequest: @escaping () -> DictationRequest,
         permission: @escaping () async -> Bool,
         makeCapture: @escaping (@escaping @Sendable (Data) -> Void,
                                 @escaping (MicrophoneCapture.Event) -> Void) -> NativeCapture,
         cue: @escaping (Cue) -> Void = { _ in }, log: AppLog = .inert) {
        self.presentation = presentation
        self.makeRequest = makeRequest
        self.permission = permission
        self.makeCapture = makeCapture
        self.cue = cue
        self.log = log
    }

    /// `delivery` sends the transcript into the focused app instead of review.
    /// `app` is the bundle identifier of the app a shortcut started this in,
    /// which may have its own mode; the Record button has none.
    func record(source: RecordingSource = .button, delivery: AppDelivery? = nil, app: String? = nil) {
        guard !presentation.stage.active, !presentation.canRetry else { return }
        let id = presentation.reserve(destination: delivery?.appName)
        let request = makeRequest()
        // Chosen now: a later settings change never moves this request to another mode.
        let mode = request.settings?.mode(forApp: app) ?? Modes.standard
        if request.settings?.usesModes == true { presentation.name(mode: Modes.name(mode), requestID: id) }
        self.request = request
        self.delivery = delivery
        self.mode = mode
        let sent = ByteCount()
        self.sent = sent
        mark = nil
        let pressed = ContinuousClock.now
        task = Task {
            do {
                let allowed = await permission()
                guard presentation.requestID == id, !Task.isCancelled else { request.cancel(); return }
                guard allowed else { throw CaptureFailure.permission }
                // The microphone opens before the helper answers, so words spoken as
                // the key goes down are kept. They wait in the request, which sends
                // nothing until the helper has checked these settings; a refusal or
                // a cancel discards them.
                let forward = request.sink
                let capture = makeCapture({ data in sent.add(data.count); forward(data) }) { [weak self = self] event in
                    self?.received(event, id: id)
                }
                self.capture = capture
                try capture.start()
                mark = .now
                presentation.listening(requestID: id)
                cue(.start)
                let admission = try await request.reserve()
                guard presentation.requestID == id, !Task.isCancelled else {
                    capture.stop(); request.cancel(); return
                }
                // The upload's outcome can arrive before Stop.
                outcome = Task { await finished(request, id: id, delivery: delivery, mode: mode) }
                guard presentation.admit(requestID: id, editorMode: admission.editorMode,
                                         modelID: admission.modelID,
                                         provider: admission.provider,
                                         endpointHost: request.settings?.speech.override.flatMap { URL(string: $0)?.host }) else {
                    capture.stop(); request.cancel(); return
                }
                // `duration_ms`: from Record to the microphone being open.
                log.record(.recordingStarted, AppLogFields(source: source.rawValue,
                                                           durationMs: Self.milliseconds(from: pressed, to: mark)))
            } catch { fail(error, id: id) }
        }
    }

    public func stop() { stop(capped: false) }

    func retry() {
        guard let request, let id = presentation.retry() else { return }
        mark = .now
        outcome = Task { [delivery, mode] in await finished(request, id: id, delivery: delivery, mode: mode) }
    }

    private func stop(capped: Bool) {
        guard presentation.stage == .recording, let id = presentation.requestID,
              let request, let capture else { return }
        // Transition before ending the body so cap and Stop share one path.
        presentation.release()
        self.capture = nil
        // A failed or empty capture is discarded, never sent as a complete body.
        guard capture.stop() else { fail(CaptureFailure.invalidAudio, id: id); return }
        log.record(capped ? .recordingAutoStopped : .recordingStopped,
                   AppLogFields(durationMs: Self.milliseconds(since: mark), bytes: sent.value))
        mark = .now
        cue(.stop)
        request.finish()
    }

    public func cancel() {
        let stage: String?
        switch presentation.stage {
        case .awaitingAdmission: stage = "admission"
        case .recording: stage = "recording"
        case .transcribing: stage = "transcribing"
        case .cleaning: stage = "cleaning"
        default: stage = nil // Nothing active: the app quitting, for example.
        }
        if let stage { log.record(.recordingCancelled, AppLogFields(stage: stage)) }
        // Invalidate display and all clipboard routes before closing the upload.
        presentation.cancel()
        task?.cancel(); task = nil
        outcome?.cancel(); outcome = nil
        request?.cancel(); request = nil
        capture?.stop(); capture = nil
    }

    private func finished(_ request: DictationRequest, id: UUID, delivery: AppDelivery?, mode: String) async {
        do {
            let text = try await request.result()
            request.cancel() // The upload has ended; release it.
            guard presentation.requestID == id, !Task.isCancelled else { return }
            // Text is a result only after Stop ended the body.
            guard presentation.stage == .transcribing else { throw BackendFailure.generic }
            self.request = nil
            log.record(text.isEmpty ? .transcriptionNoSpeech : .transcriptionCompleted,
                       AppLogFields(durationMs: Self.milliseconds(since: mark)))
            let settings = request.settings
            var cleaned: String?
            var note: String?
            var pasteRefusal: PasteRefusal?
            // Text already typed into the app is delivered as transcribed; post-processing would rewrite it.
            if let settings, settings.postprocess, mode == Modes.verbatim {
                // Verbatim sends nothing to post-processing.
                if !text.isEmpty { note = "Verbatim mode: not post-processed." }
            } else if let settings, settings.postprocess, !text.isEmpty, delivery?.typedAny != true {
                presentation.cleaning(host: settings.cleanup.host)
                let started = ContinuousClock.now
                var failure: String?
                do {
                    cleaned = try await request.clean(text, mode: mode)
                    note = "Post-processed by \(settings.cleanup.host) · \(settings.cleanupModelID)"
                        + (settings.usesModes ? " · \(Modes.name(mode)) mode" : "")
                } catch {
                    failure = (error as? BackendFailure)?.code ?? "generic_failure"
                    if failure == "mode_missing" {
                        note = "Showing original. The \(Modes.name(mode)) mode has no instructions. Check Modes in Settings."
                    } else if failure?.hasPrefix("instructions_") == true {
                        note = "Showing original. Check your post-processing instructions file in Settings."
                    } else if (error as? BackendFailure)?.issue == .externalKey {
                        note = "Showing original. Check your Post-processing key’s permissions for chat completions."
                    } else {
                        note = "Post-processing failed. Showing the original transcript."
                    }
                }
                guard presentation.requestID == id, !Task.isCancelled else { return }
                if let failure { log.record(.cleanupFailed, AppLogFields(code: failure)) }
                else { log.record(.cleanupCompleted, AppLogFields(durationMs: Self.milliseconds(since: started))) }
            }
            if let delivery, !text.isEmpty {
                // Synchronous through ⌘V: nothing can cancel between the check and the paste.
                pasteRefusal = delivery.finish(cleaned ?? text)
                guard let pasteRefusal else {
                    log.record(.pasteDelivered)
                    presentation.delivered(requestID: id)
                    return
                }
                log.record(.pasteSkipped, AppLogFields(stage: pasteRefusal.rawValue))
            }
            let store = settings.flatMap { $0.saveTranscripts ? TranscriptStore($0.transcriptsDir, log: log) : nil }
            presentation.complete(requestID: id, text: text, cleaned: cleaned, note: note, store: store,
                                  pasteNote: pasteRefusal?.note)
        } catch { fail(error, id: id) }
    }

    private func received(_ event: MicrophoneCapture.Event, id: UUID) {
        guard presentation.requestID == id else { return }
        // The microphone is open while the helper checks settings, too.
        if case .restarted(let detail) = event { log.record(.captureRestarted, detail); return }
        guard presentation.stage == .recording else { return }
        switch event {
        case .warning: presentation.warnNearLimit(requestID: id)
        case .limit: stop(capped: true)
        case .failed(let detail): fail(CaptureFailure.device, id: id, detail: detail)
        case .restarted: break
        case .level(let level): presentation.recordLevel(level, requestID: id)
        }
    }

    /// `detail`: the capture's content-free reason, added to the log line.
    private func fail(_ error: Error, id: UUID, detail: AppLogFields = AppLogFields()) {
        guard presentation.requestID == id else { return }
        let issue: DemoIssue
        let code: String
        if let failure = error as? BackendFailure { issue = failure.issue; code = failure.code }
        else if let failure = error as? CaptureFailure {
            switch failure {
            case .permission: issue = .microphonePermission; code = "microphone_permission"
            case .device: issue = .microphoneUnavailable; code = "microphone_failed"
            case .invalidAudio: issue = .microphoneUnavailable; code = "capture_invalid"
            }
        } else { issue = .workerFailed; code = "generic_failure" }
        var fields = detail
        fields.code = code; fields.stage = issue.rawValue
        log.record(.dictationFailed, fields)
        if presentation.stage == .transcribing, request?.canRetry == true {
            presentation.showUploadFailure(issue)
            return
        }
        presentation.show(issue: issue)
        request?.cancel(); request = nil
        capture?.stop(); capture = nil
    }

    private static func milliseconds(since start: ContinuousClock.Instant?) -> Int? {
        milliseconds(from: start, to: .now)
    }

    private static func milliseconds(from start: ContinuousClock.Instant?, to end: ContinuousClock.Instant?) -> Int? {
        guard let start, let end else { return nil }
        let elapsed = end - start
        return Int(elapsed.components.seconds) * 1000 + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
    }
}

/// Bytes forwarded by the capture sink, which runs off the main thread.
private final class ByteCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func add(_ bytes: Int) { lock.lock(); count += bytes; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}
