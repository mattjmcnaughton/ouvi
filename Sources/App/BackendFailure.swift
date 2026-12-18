/// Settings checked by the helper before capture starts.
struct Admission: Equatable {
    let editorMode: EditorMode
    let modelID: String
    let provider: String
}

struct BackendFailure: Error, Equatable {
    let code: String
    static let generic = BackendFailure(code: "generic_failure")
    static let configuration = BackendFailure(code: "configuration")

    var issue: DemoIssue {
        switch code {
        case "result_too_large": return .resultTooLarge
        case "invalid_audio": return .microphoneUnavailable
        case "configuration": return .configuration
        case "credential_unavailable", "external_unauthorized": return .externalKey
        case "external_unreachable": return .externalUnreachable
        case "external_rejected", "external_failed": return .externalFailed
        case "on_device_model_missing", "on_device_unavailable": return .onDeviceModel
        default: return .workerFailed
        }
    }
}
