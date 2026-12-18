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

    var model: String { externalModel ?? Self.presets[provider]?.model ?? "" }

    static func cleanupDefault(_ provider: String) -> String {
        switch provider {
        case "openai": return "gpt-4.1-mini"
        case "openrouter": return "openai/gpt-4.1-mini"
        default: return ""
        }
    }

    var cleanupModelID: String { cleanupModel ?? Self.cleanupDefault(cleanupProvider) }
    var speech: Destination { Destination(provider: provider, override: baseUrl) }
    var cleanup: Destination { Destination(provider: cleanupProvider, override: cleanupBaseUrl) }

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

enum BatchAudioFormat: Equatable {
    case m4a, wav

    var filename: String { self == .m4a ? "audio.m4a" : "audio.wav" }
    var contentType: String { self == .m4a ? "audio/mp4" : "audio/wav" }
}

struct Destination: Equatable {
    let provider: String
    let override: String?

    init(provider: String, override: String? = nil) {
        self.provider = provider
        self.override = override == "" || override == StoredSettings.presets[provider]?.baseUrl ? nil : override
    }

    var address: String { override ?? StoredSettings.presets[provider]?.baseUrl ?? "" }
    var host: String { URL(string: address)?.host ?? "your endpoint" }

    /// OpenAI and OpenRouter presets (including regional or gateway endpoint overrides)
    /// upload compressed M4A audio; Custom stays on raw WAV for local and minimal servers.
    var batchAudioFormat: BatchAudioFormat {
        StoredSettings.presets[provider] != nil ? .m4a : .wav
    }
}

let maxPCM = 300 * 16_000 * MemoryLayout<Float>.size
