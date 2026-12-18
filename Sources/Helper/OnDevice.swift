import AVFoundation
import Foundation
#if compiler(>=6.2) // The macOS 26 SDK; Xcode 16.4 builds the helper without this provider.
import Speech
#endif

// The `apple` provider: Apple's SpeechTranscriber on macOS 26 and later. Audio,
// vocabulary and text stay on this Mac. The model is a system asset that the
// user downloads once, explicitly (`ouvi on-device install`); transcription
// never downloads it, so a missing model fails instead of going online.
enum OnDevice {
    /// `unsupported_os`, `unavailable` (this Mac or language has no model),
    /// `not_installed`, or `installed`.
    static func status() async -> String {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            guard let module = await module(live: false) else { return "unavailable" }
            return await AssetInventory.status(forModules: [module]) == .installed ? "installed" : "not_installed"
        }
        #endif
        return "unsupported_os"
    }

    /// Prints progress as `~0.42` lines, like stream previews.
    static func install() async throws {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            guard let module = await module(live: false) else { throw Failure("on_device_unavailable") }
            guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) else { return }
            let progress = Task {
                while !Task.isCancelled {
                    print(String(format: "~%.2f", request.progress.fractionCompleted))
                    fflush(stdout)
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            defer { progress.cancel() }
            do { try await request.downloadAndInstall() } catch { throw Failure("on_device_install_failed") }
            return
        }
        #endif
        throw Failure("on_device_unavailable")
    }

    /// Everything recorded, after Stop.
    static func transcribe(_ pcm: Data, vocabulary: [String]) async throws -> String {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            let session = try await Session(live: false, vocabulary: vocabulary)
            try session.append(pcm)
            return try await session.finish()
        }
        #endif
        throw Failure("on_device_unavailable")
    }

    /// Reads the same length-prefixed frames as cloud streaming and prints
    /// `~"preview"` lines while the user speaks.
    static func stream(vocabulary: [String], frame: () throws -> Data) async throws -> String {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            let first = try frame()
            guard !first.isEmpty else { throw Failure("invalid_audio") }
            let session = try await Session(live: true, vocabulary: vocabulary)
            var chunk = first, total = 0
            while !chunk.isEmpty {
                total += chunk.count
                guard total <= maxPCM else { throw Failure("invalid_audio") }
                try session.append(chunk)
                chunk = try frame()
            }
            return try await session.finish()
        }
        #endif
        throw Failure("on_device_unavailable")
    }
}

#if compiler(>=6.2)
@available(macOS 26, *)
extension OnDevice {
    /// SpeechTranscriber for the user's language, if this Mac has it. ouvi
    /// does not fall back to the older DictationTranscriber: in testing it
    /// misheard too much coding vocabulary to offer.
    static func module(live: Bool) async -> SpeechTranscriber? {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current) else { return nil }
        return SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                 reportingOptions: live ? [.volatileResults, .fastResults] : [], attributeOptions: [])
    }

    final class Session {
        private let analyzer: SpeechAnalyzer
        private let input: AsyncStream<AnalyzerInput>.Continuation
        private let converter: AVAudioConverter
        private let source = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
        private let reader: Task<String, Error>

        init(live: Bool, vocabulary: [String]) async throws {
            guard let module = await OnDevice.module(live: live) else { throw Failure("on_device_unavailable") }
            guard await AssetInventory.status(forModules: [module]) == .installed else { throw Failure("on_device_model_missing") }
            guard let target = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]),
                  let converter = AVAudioConverter(from: source, to: target) else { throw Failure("on_device_unavailable") }
            self.converter = converter
            let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
            self.input = input
            let context = AnalysisContext()
            if !vocabulary.isEmpty { context.contextualStrings[.general] = vocabulary }
            analyzer = SpeechAnalyzer(inputSequence: stream, modules: [module], analysisContext: context)
            // Collect finished phrases; show finished plus in-progress text as a preview.
            reader = Task {
                var final = ""
                for try await result in module.results {
                    let text = String(result.text.characters)
                    if result.isFinal { final += text; continue }
                    guard live else { continue }
                    var line = Data([126])
                    line.append(try JSONEncoder().encode(String((final + text).suffix(160))))
                    line.append(10)
                    try FileHandle.standardOutput.write(contentsOf: line)
                }
                return final
            }
        }

        /// 16 kHz mono Float32 samples, as microphone capture sends them.
        func append(_ pcm: Data) throws {
            guard pcm.count % 4 == 0 else { throw Failure("invalid_audio") }
            let frames = AVAudioFrameCount(pcm.count / 4)
            guard frames > 0 else { return }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: frames) else { throw Failure("invalid_audio") }
            buffer.frameLength = frames
            pcm.withUnsafeBytes { _ = memcpy(buffer.floatChannelData![0], $0.baseAddress!, pcm.count) }
            let ratio = converter.outputFormat.sampleRate / source.sampleRate
            guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat,
                                                frameCapacity: AVAudioFrameCount(Double(frames) * ratio) + 64) else { throw Failure("invalid_audio") }
            var consumed = false
            var error: NSError?
            converter.convert(to: output, error: &error) { _, status in
                if consumed { status.pointee = .noDataNow; return nil }
                consumed = true
                status.pointee = .haveData
                return buffer
            }
            guard error == nil else { throw Failure("invalid_audio") }
            if output.frameLength > 0 { input.yield(AnalyzerInput(buffer: output)) }
        }

        func finish() async throws -> String {
            input.finish()
            do {
                try await analyzer.finalizeAndFinishThroughEndOfInput()
                return try checkedTranscript(try await reader.value.trimmingCharacters(in: .whitespacesAndNewlines), terms: [])
            } catch let failure as Failure { throw failure } catch { throw Failure("on_device_failed") }
        }

        deinit { reader.cancel() }
    }
}
#endif
