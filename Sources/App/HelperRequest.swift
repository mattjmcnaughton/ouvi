import Foundation
import os

@MainActor
final class HelperRequest: DictationRequest {
    let settings: StoredSettings?
    private let helper: URL
    private let preview: @MainActor @Sendable (String) -> Void
    /// Streamed text appended to the transcript so far (OpenAI's realtime deltas).
    private let appended: @MainActor @Sendable (String) -> Void
    private nonisolated let live: (stream: AsyncStream<Data>, continuation: AsyncStream<Data>.Continuation)?
    private var streamTask: Task<String, Error>?
    private nonisolated let pcm = OSAllocatedUnfairLock(initialState: Data())
    private let stopped = AsyncStream<Void>.makeStream()
    // Replay the exact helper input, including the original settings fingerprint.
    private var uploadInput: Data?
    var canRetry: Bool { uploadInput != nil }

    init(settings: StoredSettings?, helper: URL, preview: @escaping @MainActor @Sendable (String) -> Void,
         appended: @escaping @MainActor @Sendable (String) -> Void = { _ in }) {
        self.settings = settings
        self.helper = helper
        self.preview = preview
        self.appended = appended
        live = settings?.useStreaming == true ? AsyncStream<Data>.makeStream() : nil
    }

    func reserve() async throws -> Admission {
        guard let settings, settings.external, let editor = EditorMode(rawValue: settings.editorMode) else {
            throw BackendFailure.configuration
        }
        let exit = await Preferences.helper(helper)(["check"], try settings.fingerprint()) { _ in }
        guard exit.status == 0 else { throw BackendFailure(code: exit.error ?? "worker_failed") }
        return Admission(editorMode: editor, modelID: settings.model, provider: settings.provider)
    }

    nonisolated var sink: @Sendable (Data) -> Void {
        if let live {
            return { chunk in
                var frame = withUnsafeBytes(of: UInt32(chunk.count).littleEndian) { Data($0) }
                frame.append(chunk)
                live.continuation.yield(frame)
            }
        }
        return { [pcm] chunk in pcm.withLock { $0.append(chunk) } }
    }

    func finish() {
        live?.continuation.yield(Data(count: 4)) // Explicit Stop, never commit on a broken pipe.
        live?.continuation.finish()
        stopped.continuation.yield(); stopped.continuation.finish()
    }

    func cancel() {
        uploadInput = nil
        streamTask?.cancel()
        live?.continuation.finish()
        stopped.continuation.finish()
    }

    func result() async throws -> String {
        if let live, let settings {
            let task = Task { [helper, preview, appended] in
                let output = OSAllocatedUnfairLock(initialState: "")
                let run = Preferences.helper(helper, audio: live.stream)
                let exit = await run(["stream"], try settings.fingerprint()) { line in
                    if line.hasPrefix("~"), let text = try? JSONDecoder().decode(String.self, from: Data(line.dropFirst().utf8)) {
                        Task { @MainActor in preview(text) }
                    } else if line.hasPrefix("+"), let text = try? JSONDecoder().decode(String.self, from: Data(line.dropFirst().utf8)) {
                        Task { @MainActor in appended(text) }
                    } else { output.withLock { $0 = line } }
                }
                try Task.checkCancellation()
                guard exit.status == 0 else { throw BackendFailure(code: exit.error ?? "external_failed") }
                return try JSONDecoder().decode(String.self, from: output.withLock { Data($0.utf8) })
            }
            streamTask = task
            return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        }
        if let uploadInput { return try await run(["upload"], input: uploadInput) }
        var events = stopped.stream.makeAsyncIterator()
        guard await events.next() != nil, let settings else { throw CancellationError() }
        try Task.checkCancellation()
        var input = try settings.fingerprint()
        let audio = pcm.withLock { data in defer { data = Data() }; return data }
        guard (1...maxPCM).contains(audio.count) else { throw BackendFailure(code: "invalid_audio") }
        withUnsafeBytes(of: UInt32(audio.count).littleEndian) { input.append(contentsOf: $0) }
        input.append(audio)
        uploadInput = input
        return try await run(["upload"], input: input)
    }

    func clean(_ text: String, mode: String) async throws -> String {
        guard let settings, settings.postprocess, Modes.valid(mode) else { throw BackendFailure.configuration }
        return try await run(["postprocess", "--checked", "--mode", mode], input: settings.fingerprint() + Data(text.utf8))
    }

    private func run(_ arguments: [String], input: Data) async throws -> String {
        try Task.checkCancellation()
        let output = OSAllocatedUnfairLock(initialState: "")
        let exit = await Preferences.helper(helper)(arguments, input) { line in output.withLock { $0 = line } }
        try Task.checkCancellation()
        guard exit.status == 0 else { throw BackendFailure(code: exit.error ?? "worker_failed") }
        let response = output.withLock { Data($0.utf8) }
        return try JSONDecoder().decode(String.self, from: response)
    }
}
