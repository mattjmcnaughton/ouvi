import Foundation

// Test-only driver: the real shell request, private pipes and relocated helper.
@main
enum RequestProbe {
    @MainActor static func main() async throws {
        let helper = URL(fileURLWithPath: CommandLine.arguments[1])
        let preferences = Preferences(run: Preferences.helper(helper))
        preferences.loadSettings()
        while preferences.settingsRevision == 0 { try await Task.sleep(for: .milliseconds(10)) }
        let previews = AsyncStream<String>.makeStream()
        let request = HelperRequest(settings: preferences.settings, helper: helper) { previews.continuation.yield($0) }
        let admission = try await request.reserve()
        precondition(admission.provider == preferences.settings?.provider && admission.editorMode == .vim)
        request.sink([Float](repeating: 0.5, count: 32000).withUnsafeBytes { Data($0) })
        let outcome = Task { try await request.result() }
        switch CommandLine.arguments[2] {
        case "stream", "stream-cancel", "stream-error":
            var iterator = previews.stream.makeAsyncIterator()
            let partial = await iterator.next()
            precondition(partial == "Draft") // The provider saw audio before Stop.
            if CommandLine.arguments[2] == "stream-cancel" {
                request.cancel()
                do { _ = try await outcome.value; fatalError("delivered cancelled stream") }
                catch is CancellationError { return }
            }
            request.finish()
            if CommandLine.arguments[2] == "stream-error" {
                do { _ = try await outcome.value; fatalError("delivered partial result") }
                catch let failure as BackendFailure where failure.code == "external_failed" {
                    precondition(!request.canRetry)
                    return
                }
            }
            print(try await outcome.value)
        case "cancel":
            request.cancel()
            do { _ = try await outcome.value; fatalError("delivered cancelled request") }
            catch is CancellationError { return }
        case "changed", "cleanup-changed":
            let path = URL(fileURLWithPath: preferences.settingsPath!)
            var settings = preferences.settings!
            let cleanup = CommandLine.arguments[2] == "cleanup-changed"
            if cleanup { settings.cleanupBaseUrl = settings.baseUrl }
            else { settings.sendVocabulary.toggle() }
            let encoder = JSONEncoder()
            encoder.keyEncodingStrategy = .convertToSnakeCase
            try encoder.encode(settings).write(to: path)
            if cleanup {
                request.cancel()
                do { _ = try await request.clean("um two", mode: "default"); fatalError("cleaned with changed address") }
                catch let error as BackendFailure where error == .configuration { return }
            }
            request.finish()
            do { _ = try await outcome.value; fatalError("sent after settings changed") }
            catch let error as BackendFailure where error == .configuration {
                precondition(request.canRetry)
                do { _ = try await request.result(); fatalError("retried with changed settings") }
                catch let error as BackendFailure where error == .configuration { return }
            }
        case "interrupt":
            request.finish()
            _ = await Task.detached { readLine() }.value // The provider has the upload but has not replied.
            outcome.cancel()
            do { _ = try await outcome.value; fatalError("delivered interrupted upload") }
            catch { return }
        default:
            request.finish()
            print(try await outcome.value)
        }
    }
}
