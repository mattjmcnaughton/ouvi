import AVFoundation
import Foundation

struct Failure: Error {
    let code: String
    init(_ code: String) { self.code = code }
}

// Use the same converter and sample checks as microphone capture. Never send
// the original file (which could include metadata or extra tracks).
func readAudio(_ path: String) throws -> Data {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let format = file.processingFormat
    guard file.length > 0, Double(file.length) <= format.sampleRate * Double(maxSeconds),
          [16000, 44100, 48000].contains(format.sampleRate), format.channelCount <= 2,
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else {
        throw Failure("invalid_audio")
    }
    var data = Data()
    let recording = try PCMRecording(format: format) { data.append($0) }
    while file.framePosition < file.length {
        try file.read(into: buffer)
        try recording.append(buffer)
    }
    guard recording.finish() > 0 else { throw Failure("invalid_audio") }
    return data
}

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

func transcribe(_ pcm: Data, settings: StoredSettings, endpoint: URL, key: String?) async throws -> String {
    let format = settings.speech.batchAudioFormat
    let audio: Data
    do {
        guard let encoded = try BatchAudio.encode(pcm, format: format) else { return "" }
        audio = encoded
    } catch {
        throw Failure("invalid_audio")
    }
    let boundary = UUID().uuidString
    var body = Data()
    func add(_ line: String) { body.append(contentsOf: (line + "\r\n").utf8) }
    func field(_ name: String, _ value: String) {
        add("--\(boundary)")
        add("Content-Disposition: form-data; name=\"\(name)\"\r\n")
        add(value)
    }
    field("model", settings.model)
    field("language", "en")
    field("response_format", "json")
    let terms = settings.sendVocabulary ? settings.vocabulary : []
    if !terms.isEmpty { field("prompt", "Vocabulary: \(terms.joined(separator: ", ")).") }
    add("--\(boundary)")
    add("Content-Disposition: form-data; name=\"file\"; filename=\"\(format.filename)\"")
    add("Content-Type: \(format.contentType)\r\n")
    body.append(audio)
    add("\r\n--\(boundary)--")

    let started = Date()
    // Up to 700 s for a 20-minute recording: a slow uplink plus the provider's processing time.
    let reply = try await post(body, to: endpoint, type: "multipart/form-data; boundary=\(boundary)", key: key,
                               timeout: 100 + Double(pcm.count / 4) / 16_000 / 2)
    recordUsage(settings, stage: .transcription, mode: "batch", audioBytes: pcm.count,
                sent: body.count, received: reply.count, reply: reply, started: started)
    struct Transcript: Decodable { let text: String }
    let text = try JSONDecoder().decode(Transcript.self, from: reply).text
    return try checkedTranscript(text, terms: terms)
}

func postprocess(_ text: String, instructions prompt: String, settings: StoredSettings, key: String?) async throws -> String {
    let body = try JSONSerialization.data(withJSONObject: ["model": settings.cleanupModelID, "messages": [
        ["role": "system", "content": prompt], ["role": "user", "content": "<dictation>\n\(text)\n</dictation>"]
    ]])
    let endpoint = try settings.cleanup.url().appendingPathComponent("chat/completions")
    let started = Date()
    // A 20-minute transcript (about 20,000 characters) gets 300 s to come back edited.
    let reply = try await post(body, to: endpoint, type: "application/json", key: key,
                               timeout: 100 + Double(text.utf8.count) / 100)
    recordUsage(settings, stage: .postProcessing, mode: "batch", sent: body.count, received: reply.count,
                reply: reply, started: started)
    struct Completion: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String; let refusal: String? }
            let message: Message
            let finish_reason: String?
        }
        let choices: [Choice]
    }
    guard let first = try JSONDecoder().decode(Completion.self, from: reply).choices.first,
          first.finish_reason == nil || first.finish_reason == "stop", first.message.refusal == nil,
          !first.message.content.allSatisfy(\.isWhitespace),
          // A reply far longer than the dictation is an answer to it, not an edit of it.
          first.message.content.count <= max(text.count * 3 + 200, 1_000) else { throw Failure("external_failed") }
    return try checkedTranscript(first.message.content, terms: [])
}

private func post(_ body: Data, to endpoint: URL, type: String, key: String?, timeout: TimeInterval) async throws -> Data {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.connectionProxyDictionary = [:]
    config.timeoutIntervalForResource = timeout
    // The reply sends nothing until the provider finishes, which can take longer than the 60 s default.
    config.timeoutIntervalForRequest = timeout
    let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    var request = URLRequest(url: endpoint)
    request.httpMethod = "POST"
    request.setValue(type, forHTTPHeaderField: "Content-Type")
    if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
    request.httpBody = body
    guard let (bytes, response) = try? await session.bytes(for: request),
          let http = response as? HTTPURLResponse else { throw Failure("external_unreachable") }
    switch http.statusCode {
    case 200: break
    case 401, 403: throw Failure("external_unauthorized")
    case 400..<500: throw Failure("external_rejected")
    default: throw Failure("external_failed")
    }
    var reply = Data()
    for try await byte in bytes {
        guard reply.count < 1 << 20 else { throw Failure("external_failed") }
        reply.append(byte)
    }
    return reply
}

func checkedTranscript(_ text: String, terms: [String]) throws -> String {
    guard try JSONEncoder().encode(text).count <= 65536 else { throw Failure("result_too_large") }
    if text.allSatisfy(\.isWhitespace) { return "" }
    func words(_ text: String) -> [Substring] { text.lowercased().split { !$0.isLetter && !$0.isNumber } }
    let expected = terms.flatMap(words)
    if !expected.isEmpty, words(text) == expected || words(text) == ["vocabulary"] + expected { return "" }
    return text
}
