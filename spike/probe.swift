// Probe for Apple's on-device SpeechTranscriber (macOS 26+).
// usage: probe status | install | batch FILE | stream FILE [realtime]
import AVFoundation
import Foundation
import Speech

let locale = Locale(identifier: "en-US")
func now() -> Double { ProcessInfo.processInfo.systemUptime }
func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

let args = Array(CommandLine.arguments.dropFirst())
let t0 = now()
// MODULE=dictation uses DictationTranscriber, the fallback for Macs without SpeechTranscriber.
let dictationMode = ProcessInfo.processInfo.environment["MODULE"] == "dictation"
func makeModule(streaming: Bool) -> any SpeechModule {
    if dictationMode {
        return DictationTranscriber(locale: locale, preset: streaming ? .progressiveShortDictation : .shortDictation)
    }
    return streaming
        ? SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        : SpeechTranscriber(locale: locale, preset: .transcription)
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
let module = makeModule(streaming: false)
switch args.first {
case "status":
    print("isAvailable:", SpeechTranscriber.isAvailable)
    let supported = await SpeechTranscriber.supportedLocales
    print("supported:", supported.count, supported.map(\.identifier).sorted().joined(separator: ","))
    print("installed:", await SpeechTranscriber.installedLocales.map(\.identifier))
    print("equivalent en-US:", await SpeechTranscriber.supportedLocale(equivalentTo: locale)?.identifier ?? "nil")
    print("status en-US:", await AssetInventory.status(forModules: [module]))
    print("reserved:", await AssetInventory.reservedLocales.map(\.identifier), "max:", AssetInventory.maximumReservedLocales)
    print("best format:", await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) as Any)
    print("speech auth:", SFSpeechRecognizer.authorizationStatus().rawValue)
    let dictation = DictationTranscriber(locale: locale, preset: .shortDictation)
    print("dictation supported:", await DictationTranscriber.supportedLocales.count,
          "installed:", await DictationTranscriber.installedLocales.map(\.identifier),
          "status:", await AssetInventory.status(forModules: [dictation]))
    let legacy = SFSpeechRecognizer(locale: locale)
    print("SFSpeechRecognizer available:", legacy?.isAvailable as Any, "on-device:", legacy?.supportsOnDeviceRecognition as Any)
case "install":
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
        let watch = Task { while !Task.isCancelled { log("progress \(request.progress.fractionCompleted)"); try? await Task.sleep(for: .seconds(2)) } }
        try await request.downloadAndInstall()
        watch.cancel()
        print("installed in \(String(format: "%.1f", now() - t0)) s")
    } else { print("nothing to install") }
    print("status:", await AssetInventory.status(forModules: [module]))
case "batch", "stream":
    let streaming = args[0] == "stream"
    let realtime = args.count > 2
    let transcriber = makeModule(streaming: streaming)
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: args[1]))
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { log("no format"); exit(2) }
    let duration = Double(file.length) / file.processingFormat.sampleRate
    // Read the whole file, convert to the analyzer format, feed in 100 ms buffers.
    let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: source)
    let converter = AVAudioConverter(from: file.processingFormat, to: format)!
    let outCap = AVAudioFrameCount(Double(source.frameLength) * format.sampleRate / file.processingFormat.sampleRate) + 1024
    let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: outCap)!
    var fed = false
    var err: NSError?
    converter.convert(to: converted, error: &err) { _, status in
        if fed { status.pointee = .endOfStream; return nil }
        fed = true; status.pointee = .haveData; return source
    }
    if let err { throw err }
    let (input, cont) = AsyncStream<AnalyzerInput>.makeStream()
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    let setup = now()
    try await analyzer.start(inputSequence: input)
    log("start: \(String(format: "%.3f", now() - setup)) s")
    let reader = Task {
        var final = ""
        var firstPartial: Double?
        for try await (text, isFinal) in results(transcriber) {
            if isFinal { final += text } else {
                if firstPartial == nil { firstPartial = now() }
                log(String(format: "~ %.2f %@", now() - setup, final + text))
            }
        }
        return (final, firstPartial)
    }
    let chunk = AVAudioFrameCount(format.sampleRate / 10)
    var offset: AVAudioFrameCount = 0
    let feedStart = now()
    while offset < converted.frameLength {
        let n = min(chunk, converted.frameLength - offset)
        let piece = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n)!
        piece.frameLength = n
        let bytes = Int(format.streamDescription.pointee.mBytesPerFrame)
        memcpy(piece.audioBufferList.pointee.mBuffers.mData!, converted.audioBufferList.pointee.mBuffers.mData! + Int(offset) * bytes, Int(n) * bytes)
        cont.yield(AnalyzerInput(buffer: piece))
        offset += n
        if realtime { try await Task.sleep(for: .milliseconds(100)) }
    }
    let stop = now()
    cont.finish()
    try await analyzer.finalizeAndFinishThroughEndOfInput()
    let (text, firstPartial) = try await reader.value
    let done = now()
    print(text.trimmingCharacters(in: .whitespaces))
    log(String(format: "audio %.2f s, feed %.2f s, stop->final %.3f s, total %.3f s%@", duration, stop - feedStart, done - stop, done - setup,
               firstPartial.map { String(format: ", first partial at %.2f s", $0 - feedStart) } ?? ""))
default:
    log("usage: probe status | install | batch FILE | stream FILE [realtime]")
}
