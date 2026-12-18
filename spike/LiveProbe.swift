import AVFoundation
import Foundation

// Spike-only: the app's real HelperRequest against the saved settings, fed a
// WAV file in 100 ms chunks at real-time speed, like the microphone would.
// usage: LiveProbe HELPER FILE.wav [cancel]
@main
enum LiveProbe {
    @MainActor static func main() async throws {
        let helper = URL(fileURLWithPath: CommandLine.arguments[1])
        let preferences = Preferences(run: Preferences.helper(helper))
        preferences.loadSettings()
        while preferences.settingsRevision == 0 { try await Task.sleep(for: .milliseconds(10)) }
        let clock = ContinuousClock(), start = clock.now
        func at() -> String { String(format: "%5.2f", Double((clock.now - start).components.attoseconds) / 1e18 + Double((clock.now - start).components.seconds)) }
        let request = HelperRequest(settings: preferences.settings, helper: helper) { print("\(at()) ~ \($0)") }
        _ = try await request.reserve()
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: CommandLine.arguments[2]))
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096)!
        var pcm = Data()
        let recording = try PCMRecording(format: file.processingFormat) { pcm.append($0) }
        while file.framePosition < file.length {
            try file.read(into: buffer)
            try recording.append(buffer)
        }
        _ = recording.finish()
        let outcome = Task { try await request.result() }
        for offset in stride(from: 0, to: pcm.count, by: 6400) {
            request.sink(pcm[offset..<min(offset + 6400, pcm.count)])
            try await Task.sleep(for: .milliseconds(100))
        }
        if CommandLine.arguments.count > 3 {
            request.cancel()
            do { _ = try await outcome.value; fatalError("delivered cancelled request") }
            catch { print("\(at()) cancelled: nothing delivered"); return }
        }
        let stop = clock.now
        request.finish()
        let text = try await outcome.value
        print("\(at()) final (\(clock.now - stop) after Stop): \(text)")
    }
}
