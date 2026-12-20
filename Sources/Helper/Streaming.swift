import Foundation
import os

private func realtime(_ settings: StoredSettings) throws -> URL {
    if settings.provider == "openrouter", settings.speech.override == nil {
        return URL(string: "https://openrouter.ai/api/alpha/realtime")!
    }
    return try settings.speech.url().appendingPathComponent("realtime")
}

private func session(timeout: TimeInterval) -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.connectionProxyDictionary = [:]
    config.timeoutIntervalForResource = timeout
    return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
}

// A voice assistant or a file endpoint with streamed output isn't a live transcriber.
func streamingModels(_ settings: StoredSettings, key: String) async throws -> [String] {
    let client = session(timeout: 10)
    defer { client.invalidateAndCancel() }
    var request = URLRequest(url: try realtime(settings).appendingPathComponent("models"))
    request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    let (bytes, response) = try await client.bytes(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure("external_rejected") }
    var body = Data()
    for try await byte in bytes {
        guard body.count < 1 << 20 else { throw Failure("external_failed") }
        body.append(byte)
    }
    struct Listing: Decodable {
        struct Model: Decodable {
            struct Output: Decodable { let type: String; let streaming: Bool? }
            struct Endpoint: Decodable { let `protocol`: String? }
            let id: String, output_modalities: [Output], endpoints: [Endpoint]
        }
        let data: [Model]
    }
    return try JSONDecoder().decode(Listing.self, from: body).data.filter { model in
        model.output_modalities.contains { $0.type == "transcription" && $0.streaming == true } &&
        model.endpoints.contains { $0.protocol == "elevenlabs_scribe" } &&
        !model.id.contains(where: \.isNewline)
    }.map(\.id)
}

private func readFrame() throws -> Data {
    let input = FileHandle.standardInput
    let header = input.readData(ofLength: 4)
    guard header.count == 4 else { throw Failure("invalid_audio") }
    let size = Int(header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
    guard size <= 1 << 20, size % 4 == 0 else { throw Failure("invalid_audio") }
    let frame = input.readData(ofLength: size)
    guard frame.count == size else { throw Failure("invalid_audio") }
    return frame
}

/// Bytes each way and canonical PCM bytes sent in a live session, for the usage log.
private final class Meter: Sendable {
    let state = OSAllocatedUnfairLock(initialState: (sent: 0, received: 0, audio: 0))
}

private extension URLSessionWebSocketTask {
    func sendJSON(_ object: [String: Any], meter: Meter) async throws {
        let data = try JSONSerialization.data(withJSONObject: object)
        meter.state.withLock { $0.sent += data.count }
        try await send(.string(String(decoding: data, as: UTF8.self)))
    }

    func event(meter: Meter) async throws -> [String: Any] {
        guard case .string(let text) = try await receive() else { throw Failure("external_failed") }
        meter.state.withLock { $0.received += text.utf8.count }
        guard let event = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              event["type"] as? String != "error" else { throw Failure("external_failed") }
        return event
    }
}

// Scribe accepts 16 kHz. OpenAI needs 24 kHz: interpolate three samples per
// pair, keeping the previous pair across microphone buffer boundaries.
private struct Encoder {
    var previous: Float = 0
    var first: Float?
    var bytes = 0
    mutating func encode(_ frame: Data, scribe: Bool) throws -> Data {
        bytes += frame.count
        guard bytes <= maxPCM else { throw Failure("invalid_audio") }
        var result = Data()
        func emit(_ sample: Float) {
            withUnsafeBytes(of: Int16((sample * 32767).rounded()).littleEndian) { result.append(contentsOf: $0) }
        }
        try frame.withUnsafeBytes { raw in
            for i in stride(from: 0, to: raw.count, by: 4) {
                let value = raw.loadUnaligned(fromByteOffset: i, as: Float.self)
                guard abs(value) <= 1 else { throw Failure("invalid_audio") }
                if scribe { emit(value) }
                else if let first {
                    emit((previous + 2 * first) / 3)
                    emit((2 * first + value) / 3)
                    emit(value)
                    previous = value
                    self.first = nil
                } else { first = value }
            }
        }
        return result
    }
}

func stream(_ settings: StoredSettings, key: String?) async throws -> String {
    // Do not open a billable session during the microphone permission prompt.
    let first = try readFrame()
    guard !first.isEmpty else { throw Failure("invalid_audio") }
    let started = Date()
    let meter = Meter()
    let scribe = settings.provider == "openrouter"
    if scribe && settings.presetStreaming == nil {
        guard let key, try await streamingModels(settings, key: key).contains(settings.model) else { throw Failure("external_rejected") }
    }
    let base = try realtime(settings)
    guard var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { throw Failure("configuration") }
    parts.scheme = parts.scheme == "https" ? "wss" : "ws"
    parts.queryItems = scribe ? [URLQueryItem(name: "model", value: settings.model),
                                 URLQueryItem(name: "audio_format", value: "pcm_16000"),
                                 URLQueryItem(name: "commit_strategy", value: "manual")]
                              : [URLQueryItem(name: "intent", value: "transcription")]
    guard let url = parts.url else { throw Failure("configuration") }
    var request = URLRequest(url: url)
    if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
    let client = session(timeout: Double(maxSeconds) + 45)
    let socket = client.webSocketTask(with: request)
    socket.maximumMessageSize = 1 << 20
    defer { socket.cancel(with: .goingAway, reason: nil); client.invalidateAndCancel() }
    socket.resume()
    let handshake = Task {
        try await Task.sleep(for: .seconds(15))
        socket.cancel()
    }
    defer { handshake.cancel() }
    let terms = settings.sendVocabulary && !scribe ? settings.vocabulary : []
    let hello = try await socket.event(meter: meter)
    if scribe {
        guard hello["message_type"] as? String == "session_started" else { throw Failure("external_rejected") }
    } else {
        guard hello["type"] as? String == "session.created" else { throw Failure("external_rejected") }
        var transcription = ["model": settings.model]
        if !terms.isEmpty { transcription["prompt"] = "Vocabulary: \(terms.joined(separator: ", "))." }
        let input: [String: Any] = ["format": ["type": "audio/pcm", "rate": 24000],
                                   "transcription": transcription, "turn_detection": NSNull()]
        try await socket.sendJSON(["type": "session.update", "session": ["type": "transcription", "audio": ["input": input]]],
                                  meter: meter)
        guard try await socket.event(meter: meter)["type"] as? String == "session.updated" else { throw Failure("external_rejected") }
    }

    handshake.cancel()
    let stopping = OSAllocatedUnfairLock(initialState: false)
    // Keep reading server errors and previews even while stdin waits for audio.
    let sender = Task.detached {
        do {
            var encoder = Encoder()
            var chunk = first
            while !chunk.isEmpty {
                let audio = try encoder.encode(chunk, scribe: scribe)
                let sent = encoder.bytes
                meter.state.withLock { $0.audio = sent }
                if !audio.isEmpty {
                    if scribe {
                        try await socket.sendJSON(["message_type": "input_audio_chunk", "audio_base_64": audio.base64EncodedString(), "sample_rate": 16000, "commit": false],
                                                   meter: meter)
                    } else {
                        try await socket.sendJSON(["type": "input_audio_buffer.append", "audio": audio.base64EncodedString()],
                                                  meter: meter)
                    }
                }
                chunk = try readFrame()
            }
            stopping.withLock { $0 = true }
            if scribe {
                try await socket.sendJSON(["message_type": "input_audio_chunk", "audio_base_64": "", "sample_rate": 16000, "commit": true],
                                          meter: meter)
            } else { try await socket.sendJSON(["type": "input_audio_buffer.commit"], meter: meter) }
            try await Task.sleep(for: .seconds(30))
            socket.cancel()
        } catch {
            // Wake the receiver on a broken pipe or failed send. Never retry.
            socket.cancel()
        }
    }
    defer { sender.cancel() }
    var committed = "", partial = ""
    while true {
        let event = try await socket.event(meter: meter)
        let kind = event[scribe ? "message_type" : "type"] as? String
        // OpenAI's deltas only ever append, so they can be typed as they come;
        // Scribe's partials are revised and never are.
        var appended: String?
        if scribe && kind == "partial_transcript", let text = event["text"] as? String {
            partial = text
        } else if !scribe && kind == "conversation.item.input_audio_transcription.delta", let delta = event["delta"] as? String {
            partial += delta
            appended = delta
        } else if kind == (scribe ? "committed_transcript" : "conversation.item.input_audio_transcription.completed"),
                  let text = event[scribe ? "text" : "transcript"] as? String {
            committed += text
            if stopping.withLock({ $0 }) {
                let totals = meter.state.withLock { $0 }
                let usage = (event["usage"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
                recordUsage(settings, stage: .transcription, mode: "stream", audioBytes: totals.audio,
                            sent: totals.sent, received: totals.received, reply: usage, started: started)
                return try checkedTranscript(committed, terms: terms)
            }
            guard scribe else { throw Failure("external_failed") }
            committed += " "
            partial = ""
        } else if !scribe && ["input_audio_buffer.committed", "conversation.item.created", "conversation.item.added", "conversation.item.done", "rate_limits.updated"].contains(kind ?? "") {
            continue
        } else { throw Failure("external_failed") }
        let preview = committed + partial
        guard preview.utf8.count <= 65536 else { throw Failure("result_too_large") }
        var line = Data([126])
        line.append(try JSONEncoder().encode(String(preview.suffix(160))))
        line.append(10)
        if let appended, !appended.isEmpty {
            line.append(43) // "+": text appended to the transcript so far
            line.append(try JSONEncoder().encode(appended))
            line.append(10)
        }
        try FileHandle.standardOutput.write(contentsOf: line)
    }
}
