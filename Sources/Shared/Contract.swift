import Foundation
import CryptoKit

// The shell and the helper independently check the same settings snapshot.
// A change during recording must never redirect an already recorded utterance.
extension StoredSettings {
    static let presets = [
        "openai": ProviderPreset(baseUrl: "https://api.openai.com/v1", model: "gpt-transcribe", models: [
            PresetModel(id: "gpt-transcribe", name: "GPT Transcribe", vocabulary: "used", streaming: true),
            PresetModel(id: "gpt-live-transcribe", name: "GPT Live Transcribe", vocabulary: "used", streaming: true)
        ]),
        "openrouter": ProviderPreset(baseUrl: "https://openrouter.ai/api/v1", model: "openai/whisper-large-v3-turbo", models: [
            PresetModel(id: "openai/whisper-large-v3-turbo", name: "Whisper large-v3 turbo", vocabulary: "some_providers", streaming: false),
            PresetModel(id: "openai/gpt-transcribe", name: "GPT Transcribe", vocabulary: "used", streaming: false),
            PresetModel(id: "microsoft/mai-transcribe-2.5", name: "MAI-Transcribe 2.5", vocabulary: "ignored", streaming: false),
            PresetModel(id: "mistralai/voxtral-mini-transcribe-3-0", name: "Voxtral Mini Transcribe 3", vocabulary: "ignored", streaming: false),
            PresetModel(id: "elevenlabs/scribe-v2-realtime", name: "Scribe v2 Realtime", vocabulary: "ignored", streaming: true)
        ])
    ]

    var model: String { provider == "apple" ? "speech-transcriber" : externalModel ?? Self.presets[provider]?.model ?? "" }

    /// Apple's SpeechTranscriber on this Mac: no key, no network.
    var onDevice: Bool { provider == "apple" }

    var streamOnly: Bool {
        (provider == "openai" && model == "gpt-live-transcribe") ||
        (provider == "openrouter" && ["elevenlabs/scribe-v2-realtime", "elevenlabs/scribe-v3-live"].contains(model))
    }

    var presetStreaming: Bool? {
        Self.presets[provider]?.models.first { $0.id == model }?.streaming
    }

    func fingerprint() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return Data(SHA256.hash(data: try encoder.encode(self)))
    }
}

let maxPCM = 300 * 16_000 * MemoryLayout<Float>.size
