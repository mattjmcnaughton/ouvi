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

    /// Streaming and post-processing exclude each other: a transcript ouvi
    /// showed or typed live is delivered as transcribed, so it runs one or the
    /// other. A settings file from before that rule may have both on. Streaming
    /// then stays on and post-processing reads as off: that is valid for every
    /// model, including the ones that only stream, and it sends the transcript
    /// to no second provider. Nothing else about post-processing changes.
    var exclusive: StoredSettings {
        var settings = self
        if useStreaming { settings.postprocess = false }
        return settings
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

/// The longest dictation, in seconds. It stays under OpenAI's 1,500-second
/// limit per transcription request, and its 32 kbps M4A (about 4.8 MB) under
/// the 25 MB file limit. Custom's 16-bit WAV reaches 38.4 MB.
let maxSeconds = 1_200
/// Recording warns this many seconds before `maxSeconds`.
let warningSeconds = 60
let maxPCM = maxSeconds * 16_000 * MemoryLayout<Float>.size
