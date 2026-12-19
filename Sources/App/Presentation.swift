import Foundation
import Combine

public enum DemoIssue: String, CaseIterable {
    case microphonePermission, microphoneUnavailable, configuration, workerFailed, resultTooLarge
    case externalKey, externalUnreachable, externalFailed
    case accessibilityPermission, secureInput

    public var settingsFix: Bool {
        [.configuration, .externalKey, .externalUnreachable, .externalFailed].contains(self)
    }

    public var title: String {
        switch self {
        case .microphonePermission: return "Microphone access is off"
        case .microphoneUnavailable: return "No audio received"
        case .configuration: return "Check your settings"
        case .workerFailed: return "Dictation interrupted"
        case .resultTooLarge: return "Transcript too long"
        case .externalKey: return "Check your API key"
        case .externalUnreachable: return "Can’t reach the provider"
        case .externalFailed: return "Couldn’t transcribe audio"
        case .accessibilityPermission: return "Allow ouvi to paste"
        case .secureInput: return "A password field is active"
        }
    }

    public var recovery: String {
        switch self {
        case .microphonePermission: return "Allow ouvi to use the microphone in System Settings under Privacy & Security."
        case .microphoneUnavailable: return "Check your input device in Sound settings, then record again."
        case .configuration: return "Choose a provider and save your settings before recording."
        case .workerFailed: return "Record again. If this keeps happening, quit and reopen ouvi."
        case .resultTooLarge: return "Try recording in shorter sections."
        case .externalKey: return "ouvi couldn’t use your provider’s key. Add or replace it in Settings, then record again."
        case .externalUnreachable: return "Check your connection and the provider address, then record again."
        case .externalFailed: return "Check the model and streaming options for your provider, then record again."
        case .accessibilityPermission:
            return "To put text into other apps, turn on ouvi in System Settings › Privacy & Security › Accessibility. ouvi presses ⌘V or types, never Return, and reads only which field has focus."
        case .secureInput: return "ouvi won’t dictate into a password field. Use the record shortcut to review a transcript instead."
        }
    }
}

public enum DemoStage: Equatable {
    case ready, awaitingAdmission, recording, transcribing, cleaning, fallback, cancelled, noSpeech
    /// The into-app shortcut's transcript is in the app: shown briefly, nothing to review.
    case delivered
    case issue(DemoIssue)

    var active: Bool { [.awaitingAdmission, .recording, .transcribing, .cleaning].contains(self) }
}

/// Main-actor visibility/copy authority. The backend separately owns admission.
@MainActor
public final class Presentation: ObservableObject {
    public static let fixture = "Let’s meet by the ferry terminal at nine and catch the first boat to the island."
    @Published public private(set) var stage: DemoStage = .ready
    @Published private(set) var canRetry = false
    @Published public private(set) var transcript: String?
    /// Why an into-app transcript is in review instead; nil otherwise.
    @Published public private(set) var pasteNote: String?
    @Published public private(set) var copied = false
    @Published private(set) var showingOriginal = false
    @Published private(set) var saveFailed = false
    private(set) var cleanupHost = ""
    private(set) var reviewNote: String?
    private(set) var store: TranscriptStore?
    private var alternate: String?
    private var lastSaved: String?
    var hasOriginal: Bool { alternate != nil }
    @Published public private(set) var editorMode: EditorMode
    @Published public private(set) var editorLabel: String
    @Published public private(set) var editorID = UUID()
    @Published public private(set) var nearLimit = false
    /// The provider and model for the active request, even if settings change.
    @Published public private(set) var modelID: String?
    @Published public private(set) var provider: String?
    private(set) var endpointHost: String?
    /// When capture began, for the elapsed-time display.
    @Published public private(set) var recordingStarted: Date?
    /// Loudness of the most recent capture chunks (0...1, oldest first). A
    /// bounded display value, never audio; discarded with the request.
    @Published public private(set) var levels: [Float] = []
    @Published var livePreview = ""
    /// The app an into-app request's text is going into, or went into; nil
    /// for review, and when no text field had focus.
    @Published public private(set) var destination: String?
    /// The active request's mode by name, when the user uses modes; nil otherwise.
    @Published public private(set) var mode: String?
    public static let levelCount = 44
    public private(set) var requestID: UUID?
    private var discardEditor: (() -> Void)?

    public init(editorMode: EditorMode = .standard) {
        self.editorMode = editorMode
        editorLabel = editorMode == .vim ? "Vim · Normal" : "Standard"
    }

    @discardableResult public func reserve(destination: String? = nil) -> UUID {
        reset()
        self.destination = destination
        let id = UUID()
        requestID = id
        stage = .awaitingAdmission
        return id
    }

    /// The mode this request post-processes in, for the surfaces to name.
    func name(mode: String, requestID: UUID) {
        guard self.requestID == requestID, stage == .awaitingAdmission else { return }
        self.mode = mode
    }

    /// The microphone is open for this request, before the helper has admitted
    /// it: the surface shows Listening from here, and the clock starts.
    public func listening(requestID: UUID, started: Date = Date()) {
        guard self.requestID == requestID, stage == .awaitingAdmission else { return }
        recordingStarted = started
    }

    public func admit(requestID: UUID, editorMode: EditorMode, modelID: String,
                      provider: String, endpointHost: String? = nil, started: Date = Date()) -> Bool {
        guard self.requestID == requestID, stage == .awaitingAdmission else { return false }
        self.editorMode = editorMode
        self.modelID = modelID
        self.provider = provider
        self.endpointHost = endpointHost
        editorLabel = editorMode == .vim ? "Vim · Normal" : "Standard"
        recordingStarted = recordingStarted ?? started
        stage = .recording
        return true
    }

    /// One capture chunk's loudness, for the current recording only.
    public func recordLevel(_ level: Float, requestID: UUID) {
        guard self.requestID == requestID, stage == .recording, level.isFinite else { return }
        levels.append(min(max(level, 0), 1))
        if levels.count > Self.levelCount { levels.removeFirst(levels.count - Self.levelCount) }
    }

    public func warnNearLimit(requestID: UUID) {
        guard self.requestID == requestID, stage == .recording else { return }
        nearLimit = true
    }

    public func begin(editorMode: EditorMode? = nil) {
        reset()
        if let editorMode { self.editorMode = editorMode }
        editorLabel = self.editorMode == .vim ? "Vim · Normal" : "Standard"
        requestID = UUID()
        recordingStarted = Date()
        stage = .recording
    }

    public func release() {
        guard stage == .recording else { return }
        livePreview = ""
        stage = .transcribing
    }

    func cleaning(host: String) {
        guard stage == .transcribing else { return }
        cleanupHost = host
        stage = .cleaning
    }

    func complete(requestID: UUID, text: String, cleaned: String? = nil, note: String? = nil, store: TranscriptStore? = nil,
                  pasteNote: String? = nil) {
        guard self.requestID == requestID, stage == .transcribing || stage == .cleaning else { return }
        self.requestID = nil
        levels = []
        recordingStarted = nil
        mode = nil // Named only while the request runs; review's note keeps it.
        // The server already maps whitespace-only text to ""; never normalize again.
        guard !text.isEmpty else {
            stage = .noSpeech
            return
        }
        self.store = store
        reviewNote = note
        self.pasteNote = pasteNote
        alternate = cleaned == nil ? nil : text
        transcript = cleaned ?? text
        destination = nil // In review, not in the app.
        stage = .fallback // Review; into-app delivery ends in `delivered` instead.
    }

    /// The into-app shortcut's transcript is in the app: nothing to review,
    /// and nothing of it is kept here. The shell returns this to Ready.
    func delivered(requestID: UUID) {
        guard self.requestID == requestID, stage == .transcribing || stage == .cleaning else { return }
        let destination = destination
        reset()
        self.destination = destination
        stage = .delivered
    }

    /// The Pasted confirmation has been shown long enough.
    public func acknowledgeDelivery() {
        if stage == .delivered { reset() }
    }

    func showOriginal(_ original: Bool) {
        guard stage == .fallback, original != showingOriginal, let alternate else { return }
        editorID = UUID()
        discardEditor?()
        discardEditor = nil
        self.alternate = transcript
        transcript = alternate
        showingOriginal = original
        copied = false
        saveFailed = false
    }

    func showUploadFailure(_ issue: DemoIssue) {
        requestID = nil
        canRetry = true
        stage = .issue(issue)
    }

    func retry() -> UUID? {
        guard canRetry else { return nil }
        canRetry = false
        let id = UUID()
        requestID = id
        stage = .transcribing
        return id
    }

    public func cancel() {
        if canRetry { reset(); return }
        guard stage.active || stage == .fallback else { return }
        reset()
        stage = .cancelled
    }

    public func reset() {
        canRetry = false
        modelID = nil
        provider = nil
        endpointHost = nil
        livePreview = ""
        destination = nil
        mode = nil
        requestID = nil
        editorID = UUID()
        discardEditor?()
        discardEditor = nil
        transcript = nil
        alternate = nil
        showingOriginal = false
        saveFailed = false
        lastSaved = nil
        store = nil
        reviewNote = nil
        cleanupHost = ""
        pasteNote = nil
        copied = false
        nearLimit = false
        levels = []
        recordingStarted = nil
        stage = .ready
    }

    public func show(issue: DemoIssue) {
        reset()
        stage = .issue(issue)
    }

    public func edit(_ text: String, session: UUID) {
        guard stage == .fallback, editorID == session else { return }
        transcript = text
        copied = false
    }

    func updateEditorLabel(_ label: String, session: UUID) {
        guard stage == .fallback, editorID == session, editorLabel != label else { return }
        editorLabel = label
    }

    func attachEditor(session: UUID, discard: @escaping () -> Void) {
        guard stage == .fallback, editorID == session else { discard(); return }
        discardEditor = discard
    }

    func copySelection(_ text: String, session: UUID, using write: (String) -> Bool) -> Bool {
        guard stage == .fallback, editorID == session, !text.isEmpty else { return false }
        let success = write(text)
        // Pressing Copy again on the same text must not add a second identical file.
        if success, let store, text != lastSaved {
            do { try store.save(text); saveFailed = false; lastSaved = text }
            catch { saveFailed = true }
        }
        copied = success && text == transcript
        return success
    }

    /// Only an explicit Copy action may invoke this effect. Failure leaves Copy available.
    public func copy(using write: (String) -> Bool) {
        guard stage == .fallback, let transcript, !transcript.isEmpty else { return }
        _ = copySelection(transcript, session: editorID, using: write)
    }
}
