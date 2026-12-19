import Foundation

/// First-run setup: the pages the popover shows before the first dictation.
/// It starts once, when the settings are first read, and only if something is
/// missing: a provider (or its key), or an answer to the microphone prompt.
/// It ends when a dictation produces text, or when the user finishes or skips.
/// Nothing here is saved: an app that is already set up never sees it.
@MainActor
public final class Setup: ObservableObject {
    public enum Step: Int, CaseIterable, Sendable { case provider, microphone, practice }
    public enum Microphone: Equatable, Sendable { case undecided, allowed, denied }

    /// The page to show; nil outside setup.
    @Published public private(set) var step: Step?
    @Published public private(set) var microphone: Microphone
    /// Loudness of the latest chunks while the microphone page listens (0...1,
    /// oldest first). A display value: the audio itself is dropped as it arrives.
    @Published public private(set) var levels: [Float] = []
    /// The microphone page has heard something as loud as speech.
    @Published public private(set) var heard = false

    /// Loudness that counts as a voice: about -41 dBFS on `PCMRecording`'s scale.
    static let voiceLevel: Float = 0.3
    /// Chunks without a voice (about three seconds) before the page says so.
    static let quietChunks = 30

    private let status: () -> Microphone
    private let request: () async -> Bool
    private let makeCapture: (@escaping @Sendable (Data) -> Void,
                              @escaping (MicrophoneCapture.Event) -> Void) -> NativeCapture
    private var started = false
    private var asking = false
    private var capture: NativeCapture?

    /// `status` reads the microphone permission, `request` shows the macOS
    /// prompt, and `makeCapture` opens the microphone for the level meter.
    init(status: @escaping () -> Microphone, request: @escaping () async -> Bool,
         makeCapture: @escaping (@escaping @Sendable (Data) -> Void,
                                 @escaping (MicrophoneCapture.Event) -> Void) -> NativeCapture) {
        self.status = status
        self.request = request
        self.makeCapture = makeCapture
        microphone = status()
    }

    /// Never starts: the synthetic demo, the render harness and tests of other things.
    static var inert: Setup {
        Setup(status: { .allowed }, request: { true }, makeCapture: { _, _ in SilentCapture() })
    }

    /// The meter has listened for a while and heard no voice.
    public var quiet: Bool { !heard && levels.count >= Self.quietChunks }

    /// The settings (or a key) were read or changed. The first call starts
    /// setup at the first page still needed; later ones move past the provider
    /// page once one is set up, and back to it if it stops being set up.
    public func check(configured: Bool) {
        microphone = status()
        if !started {
            started = true
            if !configured { step = .provider }
            else if microphone == .undecided { step = .microphone }
        } else if step == .provider, configured {
            show(.microphone)
        } else if step != nil, !configured {
            show(.provider)
        }
    }

    /// The popover opened: the permission may have changed in System Settings.
    public func appeared() {
        microphone = status()
        listen()
    }

    /// The popover closed: the microphone never stays open behind it.
    public func disappeared() { hush() }

    /// The microphone page's button: shows the macOS prompt once.
    public func allowMicrophone() {
        guard step == .microphone, microphone == .undecided, !asking else { return }
        asking = true
        Task {
            let allowed = await request()
            asking = false
            microphone = allowed ? .allowed : .denied
            listen()
        }
    }

    /// The microphone page's Continue.
    public func next() {
        guard step == .microphone else { return }
        show(.practice)
    }

    /// A dictation produced text, so there is nothing left to set up.
    public func dictated() {
        if step != nil { finish() }
    }

    /// Ends setup: Finish, Skip, or the first transcript.
    public func finish() {
        hush()
        step = nil
    }

    private func show(_ next: Step) {
        hush()
        step = next
        listen()
    }

    /// Opens the microphone for the meter, only on its page and once allowed.
    private func listen() {
        guard step == .microphone, microphone == .allowed, capture == nil else { return }
        levels = []
        heard = false
        let capture = makeCapture({ _ in }) { [weak self] event in
            guard let self else { return }
            switch event {
            case .level(let level): self.meter(level)
            case .failed, .limit: self.hush()
            case .warning, .restarted: break
            }
        }
        self.capture = capture
        do { try capture.start() } catch { self.capture = nil }
    }

    private func hush() {
        capture?.stop()
        capture = nil
    }

    private func meter(_ level: Float) {
        guard capture != nil, level.isFinite else { return }
        levels.append(min(max(level, 0), 1))
        if levels.count > Presentation.levelCount { levels.removeFirst(levels.count - Presentation.levelCount) }
        if level >= Self.voiceLevel { heard = true }
    }
}

/// A capture that never opens the microphone, for `Setup.inert`.
@MainActor
private final class SilentCapture: NativeCapture {
    func start() throws {}
    func stop() -> Bool { false }
}
