import AVFoundation
import CoreAudio
import Foundation

enum CaptureFailure: Error {
    case permission, device, invalidAudio
}

/// Why a chunk was refused, as a fixed log token (`AppLogFields.reason`) and,
/// for a converter error, its OSStatus. Never audio.
struct CaptureFault: Error, Equatable {
    var reason: String
    var status: Int?
}

/// Owns one bounded recording and its converter. Each converted chunk goes to
/// `sink` (the open upload) as capture produces it; no recording buffer is kept.
/// The engine callback and Stop may race; finishing atomically closes the
/// recording. A chunk in a new input format (the engine restarted on a
/// reconfigured device) gets a new converter and continues the same upload.
final class PCMRecording {
    private let lock = NSLock()
    private var converter: AVAudioConverter
    private let outputFormat: AVAudioFormat
    private let sink: (Data) -> Void
    private var sent = 0
    private var loudness: Float = 0
    private var failed = false
    private var closed = false
    private static let maximumBytes = maxPCM

    init(format: AVAudioFormat, sink: @escaping (Data) -> Void) throws {
        guard format.sampleRate.isFinite, format.sampleRate > 0, format.channelCount > 0,
              let output = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                         sampleRate: 16_000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: format, to: output) else {
            throw CaptureFailure.device
        }
        self.converter = converter
        outputFormat = output
        self.sink = sink
    }

    var nearLimit: Bool {
        lock.lock(); defer { lock.unlock() }
        return sent >= (maxSeconds - warningSeconds) * 16_000 * 4
    }

    var atLimit: Bool {
        lock.lock(); defer { lock.unlock() }
        return sent == Self.maximumBytes
    }

    /// The last accepted chunk's loudness, 0 (-55 dBFS RMS or quieter) to 1
    /// (-10 dBFS or louder). For display only.
    var level: Float {
        lock.lock(); defer { lock.unlock() }
        return loudness
    }

    func append(_ input: AVAudioPCMBuffer) throws {
        lock.lock(); defer { lock.unlock() }
        var accepted = false
        defer {
            // Invalidate before releasing the lock, not in the later UI event:
            // Stop must never end an upload whose capture failed.
            if !accepted { failed = true; closed = true }
        }
        guard !closed else { throw CaptureFault(reason: "closed") }
        guard sent < Self.maximumBytes else { accepted = true; return }
        // Bound converter allocation independently of a changing input device.
        guard input.frameLength > 0, input.frameLength <= 16_384 else { throw CaptureFault(reason: "buffer_size") }
        if input.format != converter.inputFormat {
            guard input.format.sampleRate.isFinite, input.format.sampleRate > 0, input.format.channelCount > 0,
                  let replacement = AVAudioConverter(from: input.format, to: outputFormat) else {
                throw CaptureFault(reason: "format_unsupported")
            }
            converter = replacement
        }
        let frames = ceil(Double(input.frameLength) * 16_000 / input.format.sampleRate) + 32
        guard frames <= 262_144,
              let output = AVAudioPCMBuffer(pcmFormat: outputFormat,
                                            frameCapacity: AVAudioFrameCount(frames)) else {
            throw CaptureFault(reason: "buffer_size")
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, state in
            if supplied { state.pointee = .noDataNow; return nil }
            supplied = true
            state.pointee = .haveData
            return input
        }
        guard status != .error, error == nil, let samples = output.floatChannelData?[0] else {
            throw CaptureFault(reason: "convert_failed", status: error?.code)
        }
        // Validate the entire converted chunk before accepting any of it. Loud
        // speech clips at ±1 and resampling overshoots it, so out-of-range
        // samples are clipped back; only non-finite ones are invalid.
        var energy: Float = 0
        for index in 0..<Int(output.frameLength) {
            guard samples[index].isFinite else { throw CaptureFault(reason: "non_finite") }
            samples[index] = min(max(samples[index], -1), 1)
            energy += samples[index] * samples[index]
        }
        if output.frameLength > 0 {
            let decibels = 10 * log10(max(energy / Float(output.frameLength), 1e-12))
            loudness = min(max((decibels + 55) / 45, 0), 1)
        }
        let count = min(Int(output.frameLength), (Self.maximumBytes - sent) / 4)
        var chunk = Data(capacity: count * 4)
        for index in 0..<count {
            var value = samples[index].bitPattern.littleEndian
            withUnsafeBytes(of: &value) { chunk.append(contentsOf: $0) }
        }
        if !chunk.isEmpty { sink(chunk) }
        sent += chunk.count
        accepted = true
    }

    /// Closes the recording and returns the bytes streamed, or 0 after a failure.
    func finish() -> Int {
        lock.lock(); defer { lock.unlock() }
        closed = true
        return failed ? 0 : sent
    }
}

/// Microphone permission and engine lifetime belong to the main actor. No file
/// writer or system clipboard is involved. Instantiate only after admission.
///
/// macOS reconfigures the input on its own during a recording: another app or a
/// Bluetooth profile switch changes the sample rate, or the default input
/// changes. The engine then stops itself. Capture replaces it with a fresh engine
/// (a stopped one keeps its old input format and refuses to start) and keeps the
/// same recording, so the upload continues. Each restart and failure carries
/// content-free `AppLogFields` saying why.
@MainActor
final class MicrophoneCapture {
    enum Event { case warning, limit, failed(AppLogFields), restarted(AppLogFields), level(Float) }
    private var engine = AVAudioEngine()
    private var recording: PCMRecording?
    private var observer: NSObjectProtocol?
    private var tapped = false
    private var timer: Timer?
    private var device: AudioObjectID?
    private let sink: @Sendable (Data) -> Void
    private let event: (Event) -> Void

    init(sink: @escaping @Sendable (Data) -> Void, event: @escaping (Event) -> Void) {
        self.sink = sink
        self.event = event
    }

    static func requestPermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { continuation.resume(returning: $0) }
            }
        default: return false
        }
    }

    func start() throws {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            throw CaptureFailure.permission
        }
        let buffer = try PCMRecording(format: engine.inputNode.outputFormat(forBus: 0), sink: sink)
        recording = buffer
        device = Self.defaultInput()
        do { try run(buffer) } catch { _ = stop(); throw CaptureFailure.device }
        let started = ContinuousClock.now
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.recording != nil else { return }
                guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
                    self.event(.failed(AppLogFields(reason: "permission_revoked"))); return
                }
                // The engine can stop before its configuration-change notification arrives.
                if !self.engine.isRunning { self.restart(reason: "engine_stopped") }
                let elapsed = started.duration(to: .now)
                if elapsed >= .seconds(maxSeconds - warningSeconds) { self.event(.warning) }
                if elapsed >= .seconds(maxSeconds) { self.event(.limit) }
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /// Taps the current engine's input into `buffer`, watches the engine for
    /// reconfiguration and starts it.
    private func run(_ buffer: PCMRecording) throws {
        let engine = engine
        // No tap format: `PCMRecording` converts whatever format arrives, and a
        // format that no longer matches the hardware would raise.
        engine.inputNode.installTap(onBus: 0, bufferSize: 4_096, format: nil) { [weak self] pcm, _ in
            do {
                try buffer.append(pcm)
                let capped = buffer.atLimit
                let level = buffer.level
                Task { @MainActor [weak self] in
                    guard let self, self.recording === buffer else { return }
                    self.event(.level(level))
                    if buffer.nearLimit { self.event(.warning) }
                    if capped { self.event(.limit) }
                }
            } catch {
                let fault = error as? CaptureFault
                Task { @MainActor [weak self] in
                    guard let self, self.recording === buffer else { return }
                    self.event(.failed(AppLogFields(reason: fault?.reason, status: fault?.status)))
                }
            }
        }
        tapped = true
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                // Only the current engine: a replaced one's late notice changes nothing.
                guard let self, self.engine === engine else { return }
                self.restart(reason: "configuration_change")
            }
        }
        try engine.start()
    }

    /// Stops and untaps the current engine and forgets its notifications.
    private func halt() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.stop()
        if tapped { engine.inputNode.removeTap(onBus: 0); tapped = false }
    }

    /// Replaces the stopped engine with a fresh one on the input's current
    /// format, keeping the recording and its upload.
    private func restart(reason: String) {
        guard let buffer = recording else { return }
        halt()
        engine = AVAudioEngine()
        let format = engine.inputNode.inputFormat(forBus: 0)
        let current = Self.defaultInput()
        var fields = AppLogFields(reason: reason, sampleRate: Int(format.sampleRate),
                                  channels: Int(format.channelCount), deviceChanged: current != device)
        device = current
        // A tap on an input with no channels or rate raises an exception.
        guard format.sampleRate.isFinite, format.sampleRate > 0, format.channelCount > 0 else {
            fields.reason = "no_input"
            event(.failed(fields)); return
        }
        do { try run(buffer) } catch {
            halt()
            fields.reason = "restart_failed"
            fields.status = (error as NSError).code
            event(.failed(fields)); return
        }
        event(.restarted(fields))
    }

    private static func defaultInput() -> AudioObjectID? {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return status == noErr ? id : nil
    }

    /// True only when the recording streamed audio and did not fail.
    @discardableResult func stop() -> Bool {
        let buffer = recording
        recording = nil
        timer?.invalidate(); timer = nil
        halt()
        return (buffer?.finish() ?? 0) > 0
    }
}
