import Foundation

extension Helper {
    /// Prints `text` to stderr and exits 2, as every command does for arguments it can't use.
    static func usageError(_ text: String) -> Never {
        FileHandle.standardError.write(Data((text + "\n").utf8))
        exit(2)
    }

    /// What a failure code means to a person at a terminal, and what to do about it.
    /// The app reads stderr through a pipe and gets only the code, so these
    /// sentences are free to change; the codes are not.
    static func explain(_ code: String, command: String?, _ store: Settings) -> String? {
        let updateLog = store.state.appendingPathComponent("logs/update.log").path
        if code.hasPrefix("config_invalid: ") {
            return "Those settings aren't valid: \(code.dropFirst("config_invalid: ".count))."
        }
        switch code {
        case "configuration":
            switch command {
            case "transcribe":
                return "Save a Speech provider in ouvi's Settings first. A model that only streams can't transcribe a file."
            case "postprocess":
                return "Turn on post-processing in Settings › Post-processing first. It's off while Stream audio is on."
            case "key":
                return "With --post-processing, name the provider saved for post-processing. For custom, save a Custom address in Settings first."
            case "instructions", "modes":
                return "Open ouvi and save its settings first."
            default:
                return "ouvi's settings don't allow this. Check them in ouvi's Settings or with `ouvi settings show`."
            }
        case "config_unloadable":
            return "ouvi can't read \(store.file.path). It must be yours with mode 0600, in a folder that is yours with mode 0700."
        case "config_write_failed": return "ouvi couldn't save its settings."
        case "invalid_audio":
            return "ouvi can't use that audio. It needs a readable audio file, such as WAV or M4A, at 16, 44.1 or 48 kHz, mono or stereo, at most \(maxSeconds / 60) minutes long."
        case "credential_unavailable":
            return "There's no usable API key for this provider and address. Save one in Settings or with `ouvi key set PROVIDER`."
        case "credential_write_failed":
            return "ouvi couldn't change the key in your login Keychain. Check that the Keychain is unlocked."
        case "api_key_invalid": return "That isn't a valid key: it must be 1 to 4096 printable characters, without spaces."
        case "input_too_large": return "The input is too large."
        case "invalid_transcript": return "There's no text: it's empty or isn't UTF-8."
        case "external_unreachable": return "ouvi couldn't reach the provider. Check your connection and the provider's address."
        case "external_unauthorized": return "The provider rejected the API key. Save a new one with `ouvi key set PROVIDER`."
        case "external_rejected": return "The provider refused the request. Check the model and the address in Settings."
        case "external_failed": return "The request to the provider failed."
        case "result_too_large": return "The provider's reply was too large."
        case "instructions_too_large": return "The instructions file is larger than 16 KB."
        case "instructions_missing":
            return "Replace is on, but your instructions file is missing or blank. Write it with `ouvi instructions edit`."
        case "instructions_unavailable": return "ouvi couldn't read the post-processing instructions."
        case "mode_missing": return "There's no such mode, or its file is missing or blank. `ouvi modes` lists them."
        case "transcripts_unavailable": return "ouvi couldn't read the transcripts folder. It must be yours, with mode 0700."
        case "transcript_not_found": return "There's no transcript with that number. `ouvi transcripts list` numbers them."
        case "editor_failed": return "The editor couldn't start or exited with an error."
        case "usage_unavailable": return "ouvi couldn't read or write the usage log or your prices file."
        case "not_homebrew":
            return "This copy wasn't installed with `brew install --cask \(Homebrew.cask)`, so it can't update itself."
        case "update_unreachable": return "ouvi couldn't read the latest version from its Homebrew tap on GitHub."
        case "update_failed": return "Homebrew's upgrade failed. Its output is in \(updateLog)."
        case "update_not_installed":
            return "Homebrew finished, but the installed version didn't change. Its output is in \(updateLog)."
        case "uninstall_failed": return "ouvi couldn't remove one of its folders."
        case "invalid_command": return "No key applies only to a Custom address. Save the address in Settings first."
        default: return nil
        }
    }

    /// Reads an API key from the terminal without echoing it.
    static func promptKey(for destination: Destination) throws -> Data {
        let name = ["openai": "OpenAI", "openrouter": "OpenRouter"][destination.provider] ?? "the Custom address"
        var buffer = [CChar](repeating: 0, count: 4098)
        defer { buffer.withUnsafeMutableBytes { _ = memset_s($0.baseAddress, $0.count, 0, $0.count) } }
        guard readpassphrase("API key for \(name) (it won't show as you type): ", &buffer, buffer.count,
                             RPP_REQUIRE_TTY) != nil else { throw Failure("api_key_invalid") }
        return Data(String(cString: buffer).utf8)
    }
}
