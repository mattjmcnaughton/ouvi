import Darwin
import Foundation

/// Settings the app takes from `GET /v1/status` for one admitted request.
struct Admission: Equatable {
    let editorMode: EditorMode
    let modelID: String
    var language = "en"
    /// The external provider, or nil when this Mac transcribes.
    var provider: String?
}

/// A request outcome other than text (backend/PROTOCOL.md, Client rules). `code`
/// is a stable server code, a client-local code, or `generic_failure`.
struct BackendFailure: Error, Equatable {
    let code: String
    /// The paired helper's own stderr line for a configuration exit: a stable
    /// code and the settings file's path (backend `cli._check_config`), never
    /// file content. Shown to the user, never logged or parsed.
    var detail: String?
    static let generic = BackendFailure(code: "generic_failure")
    /// The paired helper's TDD §9 usage/configuration exit (2).
    static let configuration = BackendFailure(code: "configuration")

    var issue: DemoIssue {
        switch code {
        case "busy": return .busy
        case "model_missing", "model_invalid": return .modelMissing
        case "worker_failed", "result_too_large": return .workerFailed
        case "deadline_exceeded": return .deadlineExceeded
        case "invalid_audio": return .microphoneUnavailable
        case "configuration": return .configuration
        case "isolation_unavailable": return .isolationUnavailable
        case "engine_not_installed": return .engineNotInstalled
        case "credential_unavailable", "external_unauthorized": return .externalKey
        case "external_unreachable": return .externalUnreachable
        case "external_rejected", "external_failed": return .externalFailed
        default: return .serverUnavailable // incompatible_api, server_stopping, cancelled, generic...
        }
    }
}

