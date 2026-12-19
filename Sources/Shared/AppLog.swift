import Darwin
import Foundation

/// Every event the app logs. The raw values are the fixed names in `app.log`.
public enum AppEvent: String, CaseIterable, Sendable {
    case appLaunched = "app_launched"
    case appTerminated = "app_terminated"
    /// `count`: shortcuts registered.
    case shortcutsRegistered = "shortcuts_registered"
    /// `stage`: `record`, `cancel` or `paste`.
    case shortcutRegistrationFailed = "shortcut_registration_failed"
    /// `source`: `button` or `shortcut`; `duration_ms` from Record to the open microphone.
    case recordingStarted = "recording_started"
    /// `duration_ms` of capture, `bytes` of canonical PCM sent.
    case recordingStopped = "recording_stopped"
    /// The five-minute cap ended capture; same fields as stopped.
    case recordingAutoStopped = "recording_auto_stopped"
    /// `stage`: `admission`, `recording` or `transcribing`.
    case recordingCancelled = "recording_cancelled"
    /// `duration_ms` from Stop to the result.
    case transcriptionCompleted = "transcription_completed"
    case transcriptionNoSpeech = "transcription_no_speech"
    /// `code`: the stable failure code; `stage`: the issue shown. A capture
    /// failure adds `reason`, and `status`, `sample_rate`, `channels` and
    /// `device_changed` when it has them.
    case dictationFailed = "dictation_failed"
    /// macOS reconfigured the input mid-recording and capture continued.
    /// `reason`: `configuration_change` or `engine_stopped`; `sample_rate` and
    /// `channels` of the new input; `device_changed`: the default input changed.
    case captureRestarted = "capture_restarted"
    case reviewCopied = "review_copied"
    case reviewCopyFailed = "review_copy_failed"
    case reviewDismissed = "review_dismissed"
    /// `duration_ms` of the cleanup request. Never the text, the reply or the address.
    case cleanupCompleted = "cleanup_completed"
    /// `code`: the helper's stable code.
    case cleanupFailed = "cleanup_failed"
    /// Never the text, the file name or the folder.
    case transcriptSaved = "transcript_saved"
    case transcriptSaveFailed = "transcript_save_failed"
    /// `count`: files deleted.
    case transcriptsDeleted = "transcripts_deleted"
    /// The into-app shortcut's transcript went into the focused app.
    case pasteDelivered = "paste_delivered"
    /// `stage`: why it went to review instead (`PasteRefusal`), or why the
    /// shortcut did not start (`accessibility`, `secure_input`).
    case pasteSkipped = "paste_skipped"
    case panelShown = "panel_shown"
    case panelHidden = "panel_hidden"
    /// `mode`: `enabled` or `disabled`.
    case loginItemChanged = "login_item_changed"
    /// `mode`: the state that could not be set.
    case loginItemFailed = "login_item_failed"
    case settingsSaved = "settings_saved"
    /// `code`: the helper's stable code.
    case settingsSaveFailed = "settings_save_failed"
    /// Never the key, the provider's reply or which provider.
    case apiKeySaved = "api_key_saved"
    case apiKeyRemoved = "api_key_removed"
    /// A Custom address set to use no key.
    case noKeyChosen = "no_key_chosen"
    /// `code`: the helper's stable code.
    case apiKeyChangeFailed = "api_key_change_failed"
    /// Homebrew upgraded ouvi from the app; it reopens next.
    case updateInstalled = "update_installed"
    /// `code`: the helper's stable code. brew's own output is in `update.log`.
    case updateFailed = "update_failed"

    var level: String {
        switch self {
        case .shortcutRegistrationFailed, .dictationFailed, .reviewCopyFailed, .cleanupFailed,
             .transcriptSaveFailed, .loginItemFailed, .settingsSaveFailed, .apiKeyChangeFailed,
             .updateFailed: return "warning"
        default: return "info"
        }
    }
}

public enum RecordingSource: String, Sendable { case button, shortcut }

/// The closed set of fields an event may carry. Strings must be plain tokens
/// (`[A-Za-z0-9_.-]`, at most 64); anything else is written as `unrecognized`.
/// `code` keeps only what precedes a colon, so a helper's `code: detail` line
/// never brings its detail (a path, a field name) along.
public struct AppLogFields: Equatable, Sendable {
    public var code: String?
    public var stage: String?
    public var source: String?
    public var mode: String?
    public var durationMs: Int?
    public var count: Int?
    public var bytes: Int?
    /// Why capture failed or restarted: a fixed token such as `configuration_change`.
    public var reason: String?
    /// The OSStatus of a failed audio call.
    public var status: Int?
    public var sampleRate: Int?
    public var channels: Int?
    public var deviceChanged: Bool?

    public init(code: String? = nil, stage: String? = nil, source: String? = nil, mode: String? = nil,
                durationMs: Int? = nil, count: Int? = nil, bytes: Int? = nil, reason: String? = nil,
                status: Int? = nil, sampleRate: Int? = nil, channels: Int? = nil, deviceChanged: Bool? = nil) {
        self.code = code; self.stage = stage; self.source = source; self.mode = mode
        self.durationMs = durationMs; self.count = count; self.bytes = bytes
        self.reason = reason; self.status = status; self.sampleRate = sampleRate; self.channels = channels
        self.deviceChanged = deviceChanged
    }
}

/// Content-free JSON lines in `<logs>/app.log` (TDD §10): one line per
/// `AppEvent` with an ISO timestamp, a level and `AppLogFields`; never
/// transcripts, audio, vocabulary, settings content, paths or OS error text.
///
/// The directory comes from the backend (`ouvi settings show`'s `logs_dir`)
/// through `use(directory:)`; until then events are dropped, not buffered.
/// Writes happen on a private serial queue. The directory is created 0700 and
/// the file 0600; an existing one that is a symlink, not ours or open to others
/// is refused untouched. Past `maxBytes` the file becomes `app.log.1`,
/// replacing the previous one. Every failure is silent.
public final class AppLog: @unchecked Sendable {
    public static let fileName = "app.log"
    public static let defaultMaxBytes = 1 << 20
    static let unrecognized = "unrecognized"

    private let enabled: Bool
    private let maxBytes: Int
    private let queue = DispatchQueue(label: "com.mattjmcnaughton.ouvi.app-log")
    // Everything below is used only on `queue`.
    private let formatter: ISO8601DateFormatter
    private var directory: URL?
    private var fd: Int32 = -1

    public convenience init(maxBytes: Int = AppLog.defaultMaxBytes) {
        self.init(enabled: true, maxBytes: maxBytes)
    }

    private init(enabled: Bool, maxBytes: Int) {
        self.enabled = enabled
        self.maxBytes = maxBytes
        formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }

    /// Writes nothing: the render harness, synthetic demo and tests.
    public static var inert: AppLog { AppLog(enabled: false, maxBytes: 0) }

    /// The logs directory the backend reported. Earlier events were dropped.
    public func use(directory: URL) {
        guard enabled else { return }
        queue.async { [self] in
            guard self.directory != directory else { return }
            closeFile()
            self.directory = directory
        }
    }

    public func record(_ event: AppEvent, _ fields: AppLogFields = AppLogFields()) {
        guard enabled else { return }
        let date = Date()
        queue.async { [self] in
            guard directory != nil else { return }
            write(Data(line(event, fields, at: date).utf8))
        }
    }

    /// Waits for every event recorded so far, for example before the app exits.
    public func flush() { queue.sync {} }

    // MARK: Rendering

    private func line(_ event: AppEvent, _ fields: AppLogFields, at date: Date) -> String {
        var line = "{\"timestamp\":\"\(formatter.string(from: date))\",\"level\":\"\(event.level)\""
            + ",\"event\":\"\(event.rawValue)\""
        let strings: [(String, String?)] = [("code", fields.code.map(Self.code)), ("stage", fields.stage.map(Self.token)),
                                            ("source", fields.source.map(Self.token)),
                                            ("mode", fields.mode.map(Self.token)),
                                            ("reason", fields.reason.map(Self.token))]
        for case let (key, value?) in strings { line += ",\"\(key)\":\"\(value)\"" }
        let numbers: [(String, Int?)] = [("duration_ms", fields.durationMs), ("count", fields.count),
                                         ("bytes", fields.bytes), ("status", fields.status),
                                         ("sample_rate", fields.sampleRate), ("channels", fields.channels)]
        for case let (key, value?) in numbers { line += ",\"\(key)\":\(value)" }
        if let changed = fields.deviceChanged { line += ",\"device_changed\":\(changed)" }
        return line + "}\n"
    }

    /// A plain token, or `unrecognized`; never needs JSON escaping.
    static func token(_ value: String) -> String {
        let plain = !value.isEmpty && value.utf8.count <= 64 && value.utf8.allSatisfy { byte in
            (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte)
                || byte == 0x5F || byte == 0x2E || byte == 0x2D
        }
        return plain ? value : unrecognized
    }

    static func code(_ value: String) -> String {
        token(String(value.prefix { $0 != ":" }))
    }

    // MARK: The file

    private func write(_ data: Data) {
        guard let directory else { return }
        let path = directory.appendingPathComponent(Self.fileName).path
        if fd < 0 { fd = Self.open(path, in: directory) }
        guard fd >= 0 else { return }
        var info = stat()
        if fstat(fd, &info) == 0, info.st_size > 0, Int(info.st_size) + data.count > maxBytes {
            let inode = info.st_ino
            closeFile()
            var current = stat()
            // Only our own file: another writer may already have rotated it.
            if lstat(path, &current) == 0, current.st_ino == inode { _ = rename(path, path + ".1") }
            fd = Self.open(path, in: directory)
            guard fd >= 0 else { return }
        }
        let written = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        if written != data.count { closeFile() }
    }

    private func closeFile() {
        if fd >= 0 { _ = Darwin.close(fd); fd = -1 }
    }

    private static func open(_ path: String, in directory: URL) -> Int32 {
        guard prepare(directory) else { return -1 }
        let fd = Darwin.open(path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return -1 }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & 0o170000 == 0o100000, info.st_uid == getuid(),
              info.st_mode & 0o7777 == 0o600 else {
            _ = Darwin.close(fd)
            return -1
        }
        return fd
    }

    /// `ouvi/` and `logs/` as the backend's `paths.ensure_logs_dir` makes them.
    private static func prepare(_ logs: URL) -> Bool {
        let state = logs.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: state.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        for (url, exposed) in [(state, mode_t(0o022)), (logs, mode_t(0o077))] {
            _ = mkdir(url.path, 0o700)
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & 0o170000 == 0o040000,
                  info.st_uid == getuid(), info.st_mode & exposed == 0 else { return false }
        }
        return true
    }
}
