// Spike probe for Apple's on-device SpeechTranscriber (macOS 26+), used by
// spike/check-on-device.sh. Commands:
//   status | install | record OUT.caf | trim IN.wav OUT.wav | batch FILE | stream FILE
// `stream` feeds the file at real-time speed with live previews on.
// MODULE=dictation swaps in DictationTranscriber, only to exercise these
// commands on Macs without SpeechTranscriber; ouvi itself never uses it.
import AVFoundation
import Foundation
import Speech
import os

func now() -> Double { ProcessInfo.processInfo.systemUptime }
func fmt(_ x: Double) -> String { String(format: "%.2f", x) }
func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }

let args = Array(CommandLine.arguments.dropFirst())
let dictation = ProcessInfo.processInfo.environment["MODULE"] == "dictation"

func module(live: Bool) async -> (any SpeechModule)? {
    if dictation {
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: .current) else { return nil }
        return DictationTranscriber(locale: locale, preset: live ? .progressiveShortDictation : .shortDictation)
    }
    guard SpeechTranscriber.isAvailable,
          let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) else { return nil }
    return SpeechTranscriber(locale: locale, transcriptionOptions: [],
                             reportingOptions: live ? [.volatileResults, .fastResults] : [], attributeOptions: [])
}

func results(_ m: any SpeechModule) -> AsyncThrowingStream<(String, Bool), Error> {
    AsyncThrowingStream { c in
        Task {
            do {
                if let t = m as? SpeechTranscriber { for try await r in t.results { c.yield((String(r.text.characters), r.isFinal)) } }
                else if let t = m as? DictationTranscriber { for try await r in t.results { c.yield((String(r.text.characters), r.isFinal)) } }
                c.finish()
            } catch { c.finish(throwing: error) }
        }
    }
}

switch args.first {
case "status":
    let available = SpeechTranscriber.isAvailable
    let matched = await SpeechTranscriber.supportedLocale(equivalentTo: .current)
    let supported = await SpeechTranscriber.supportedLocales.map(\.identifier).sorted()
    let installed = await SpeechTranscriber.installedLocales.map(\.identifier).sorted()
    print("speech_transcriber_available: \(available)")
    print("current_locale: \(Locale.current.identifier), matched: \(matched?.identifier ?? "none")")
    print("supported_locales (\(supported.count)): \(supported.joined(separator: " "))")
    print("installed_locales: \(installed.isEmpty ? "none" : installed.joined(separator: " "))")
    if let m = await module(live: false) {
        let status = await AssetInventory.status(forModules: [m])
        print("model_status: \(status)")
    } else { print("model_status: n/a") }

case "install":
    guard let m = await module(live: false) else { fail("unavailable") }
    let start = now()
    do {
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [m]) {
            let watch = Task {
                while !Task.isCancelled {
                    FileHandle.standardError.write(Data(String(format: "  downloading %.0f%%\n", request.progress.fractionCompleted * 100).utf8))
                    try? await Task.sleep(for: .seconds(3))
                }
            }
            try await request.downloadAndInstall()
            watch.cancel()
            print("download: finished in \(fmt(now() - start)) s")
        } else { print("download: nothing to download") }
    } catch {
        let e = error as NSError
        print("download: failed (\(e.domain) \(e.code))")
        exit(1)
    }
    let status = await AssetInventory.status(forModules: [m])
    print("model_status_after: \(status)")

case "record":
    guard await AVCaptureDevice.requestAccess(for: .audio) else {
        fail("Microphone access is off for this terminal app. Allow it in System Settings > Privacy & Security > Microphone, then run again.")
    }
    let engine = AVAudioEngine()
    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0 else { fail("No input device.") }
    let file = try AVAudioFile(forWriting: URL(fileURLWithPath: args[1]), settings: format.settings,
                               commonFormat: format.commonFormat, interleaved: format.isInterleaved)
    let peak = OSAllocatedUnfairLock(initialState: Float(0))
    input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
        try? file.write(from: buffer)
        guard let samples = buffer.floatChannelData?[0] else { return }
        var loudest: Float = 0
        for i in 0..<Int(buffer.frameLength) { loudest = max(loudest, abs(samples[i])) }
        let heard = loudest
        peak.withLock { $0 = max($0, heard) }
    }
    try engine.start()
    _ = readLine()
    input.removeTap(onBus: 0)
    engine.stop()
    // macOS can hand a terminal without microphone access silence instead of an error.
    guard peak.withLock({ $0 }) > 0.001 else {
        fail("The recording was silent. Check the input device in Sound settings and that your terminal app may use the microphone (System Settings > Privacy & Security > Microphone).")
    }
    print(fmt(Double(file.length) / format.sampleRate))

case "trim":
    // Cut the recording 0.1 s after the last 50 ms window within 20 dB of
    // the loudest one, as if Stop came right after the last word. A key
    // click is too short to count as speech.
    let source = try AVAudioFile(forReading: URL(fileURLWithPath: args[1]))
    let buffer = AVAudioPCMBuffer(pcmFormat: source.processingFormat, frameCapacity: AVAudioFrameCount(source.length))!
    try source.read(into: buffer)
    let samples = buffer.floatChannelData![0], count = Int(buffer.frameLength)
    let rate = source.processingFormat.sampleRate, window = Int(rate / 20)
    var energy: [Float] = []
    for start in stride(from: 0, to: count, by: window) {
        let end = min(count, start + window)
        var sum: Float = 0
        for i in start..<end { sum += samples[i] * samples[i] }
        energy.append(sum / Float(end - start))
    }
    let loudest = energy.max() ?? 0
    let last = energy.lastIndex { $0 >= loudest * 0.01 } ?? (energy.count - 1)
    let keep = min(count, (last + 1) * window + Int(rate / 10))
    buffer.frameLength = AVAudioFrameCount(keep)
    let output = try AVAudioFile(forWriting: URL(fileURLWithPath: args[2]), settings: source.fileFormat.settings,
                                 commonFormat: .pcmFormatFloat32, interleaved: false)
    try output.write(from: buffer)
    print(fmt(Double(count - keep) / rate))

case "batch", "stream":
    let live = args[0] == "stream"
    guard let m = await module(live: live) else { fail("unavailable") }
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [m]) else { fail("no audio format") }
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: args[1]))
    let duration = Double(file.length) / file.processingFormat.sampleRate
    let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: source)
    let converter = AVAudioConverter(from: file.processingFormat, to: format)!
    let capacity = AVAudioFrameCount(Double(source.frameLength) * format.sampleRate / file.processingFormat.sampleRate) + 1024
    let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity)!
    var fed = false
    var error: NSError?
    converter.convert(to: converted, error: &error) { _, status in
        if fed { status.pointee = .endOfStream; return nil }
        fed = true; status.pointee = .haveData; return source
    }
    if let error { throw error }
    let (input, feed) = AsyncStream<AnalyzerInput>.makeStream()
    let analyzer = SpeechAnalyzer(modules: [m])
    try await analyzer.start(inputSequence: input)
    let started = now()
    let reader = Task {
        var final = "", pending = "", firstPreview: Double?, previews = 0
        for try await (text, isFinal) in results(m) {
            if isFinal { final += text; pending = "" } else if !text.isEmpty {
                pending = text
                previews += 1
                if firstPreview == nil { firstPreview = now() - started }
            }
        }
        return (final, pending, firstPreview, previews)
    }
    // 100 ms buffers, like the microphone; in real time when streaming.
    let chunk = AVAudioFrameCount(format.sampleRate / 10)
    let bytes = Int(format.streamDescription.pointee.mBytesPerFrame)
    var offset: AVAudioFrameCount = 0
    while offset < converted.frameLength {
        let n = min(chunk, converted.frameLength - offset)
        let piece = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n)!
        piece.frameLength = n
        memcpy(piece.audioBufferList.pointee.mBuffers.mData!,
               converted.audioBufferList.pointee.mBuffers.mData! + Int(offset) * bytes, Int(n) * bytes)
        feed.yield(AnalyzerInput(buffer: piece))
        offset += n
        if live { try await Task.sleep(for: .milliseconds(100)) }
    }
    let stop = now()
    feed.finish()
    try await analyzer.finalizeAndFinishThroughEndOfInput()
    let (text, pending, firstPreview, previews) = try await reader.value
    let done = now()
    print("text: \(text.trimmingCharacters(in: .whitespacesAndNewlines))")
    // Words previewed but never finalized: lost if the app keeps only final text.
    if !pending.isEmpty { print("never finalized: \(pending.trimmingCharacters(in: .whitespacesAndNewlines))") }
    var timing = "timing: audio \(fmt(duration)) s, final text \(fmt(done - stop)) s after Stop"
    if live { timing += ", first preview \(firstPreview.map(fmt) ?? "none") s after audio began, \(previews) previews" }
    print(timing)

default:
    fail("usage: probe status | install | record OUT.caf | trim IN.wav OUT.wav | batch FILE | stream FILE")
}
