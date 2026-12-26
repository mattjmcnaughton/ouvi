import Foundation

@main
enum Helper {
    static func main() async {
        umask(0o077)
        let args = Array(CommandLine.arguments.dropFirst())
        let store = Settings(environment: ProcessInfo.processInfo.environment)
        do { try await run(args, store) }
        catch {
            let code = (error as? Failure)?.code ?? "external_failed"
            // A person at a terminal gets a sentence; the app, reading a pipe, gets the bare code.
            let message = isatty(STDERR_FILENO) == 0 ? nil : explain(code, command: args.first, store)
            FileHandle.standardError.write(Data(((message.map { "ouvi: \($0) (\(code))" } ?? code) + "\n").utf8))
            exit(code.hasPrefix("config") || code == "invalid_audio" ? 2 : 1)
        }
    }

    static func input(limit: Int) throws -> Data {
        let data = FileHandle.standardInput.readData(ofLength: limit + 1)
        guard data.count <= limit else { throw Failure("input_too_large") }
        return data
    }

    static func printJSON(_ value: some Encodable) throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        print(String(decoding: try encoder.encode(value), as: UTF8.self))
    }

    static var help: String {
        """
        ouvi transcribe FILE  (uploads to the saved Speech provider; WAV, M4A or other audio at 16, 44.1 or 48 kHz, up to \(maxSeconds / 60) minutes)
        ouvi settings show | settings set [--replace]  (JSON on stdin)
        ouvi postprocess [--mode ID]  (transcript on stdin; requires post-processing on)
        ouvi key set|remove openai|openrouter|custom [--post-processing]  (set asks for the key, or reads it from stdin)
        ouvi key none custom [--post-processing]  (the saved Custom address takes no key)
        \(transcriptsUsage)
        \(instructionsUsage)
        \(modesUsage)
        \(usageUsage)
        \(updateUsage)
        ouvi uninstall --yes  (deletes settings, logs, default transcripts and keys)
        ouvi --help | --version
        """
    }

    static func run(_ args: [String], _ store: Settings) async throws {
        let helpFlags: Set = ["-h", "--help", "help"]
        let groups = ["transcripts": transcriptsUsage, "instructions": instructionsUsage, "modes": modesUsage,
                      "usage": usageUsage, "update": updateUsage]
        if args.count == 2, helpFlags.contains(args[1]), let text = groups[args[0]] { return print(text) }
        switch args {
        case ["streaming-models"]:
            let settings = try store.load()
            guard settings.provider == "openrouter", try input(limit: 32) == settings.fingerprint(),
                  let key = try store.credential(settings.speech).read() else { throw Failure("configuration") }
            for model in try await streamingModels(settings, key: key) { print(model) }
        case _ where args.first == "postprocess":
            // `--checked` (the app's) then `--mode ID`; without a mode, the selected one.
            var options = args.dropFirst()
            let checked = options.first == "--checked"
            if checked { options = options.dropFirst() }
            let named = options.count == 2 && options.first == "--mode" ? options.last : nil
            guard options.isEmpty || named != nil else { usageError(help) }
            guard let settings = try? store.load(), settings.postprocess else { throw Failure("configuration") }
            if checked, try FileHandle.standardInput.readData(ofLength: 32) != settings.fingerprint() {
                throw Failure("configuration")
            }
            guard let text = String(data: try input(limit: 65536), encoding: .utf8), !text.allSatisfy(\.isWhitespace)
            else { throw Failure("invalid_transcript") }
            let mode = named ?? settings.mode
            // Verbatim sends nothing: the transcript comes back as it went in.
            let result = mode == Modes.verbatim ? text
                : try await postprocess(text, instructions: store.instructions(settings, mode: mode), settings: settings,
                                        key: store.credential(settings.cleanup).read())
            if checked { try printJSON(result) } else { print(result, terminator: result.hasSuffix("\n") ? "" : "\n") }
        case ["stream"]:
            guard let settings = try? store.load(), settings.useStreaming,
                  try FileHandle.standardInput.readData(ofLength: 32) == settings.fingerprint() else { throw Failure("configuration") }
            let key = try store.credential(settings.speech).read()
            try printJSON(try await stream(settings, key: key))
        case ["settings", "show"]:
            struct Shown: Encodable {
                let path: String, exists: Bool, settings: StoredSettings?, logsDir: String
                let apiKeys: [String: Bool]
                let cleanupKey: Bool
                /// The saved Speech and Post-processing addresses' `Credential.status`.
                let keyStatus: String?
                let cleanupKeyStatus: String?
                let presets = StoredSettings.presets
            }
            let settings = try? store.load()
            let keys = Dictionary(uniqueKeysWithValues: Credential.providers.map { provider in
                let target = settings?.speech.provider == provider ? settings?.speech : nil
                return (provider, store.credential(target ?? Destination(provider: provider)).saved)
            })
            try printJSON(Shown(path: store.file.path, exists: store.exists, settings: settings,
                                logsDir: store.state.appendingPathComponent("logs").path, apiKeys: keys,
                                cleanupKey: settings.map { store.credential($0.cleanup).saved } ?? false,
                                keyStatus: settings.map { store.credential($0.speech).status },
                                cleanupKeyStatus: settings.map { store.credential($0.cleanup).status }))
        case ["settings", "set"], ["settings", "set", "--replace"]:
            do { try store.save(input(limit: 1 << 20), replace: args.last == "--replace") }
            catch let error as Failure { throw error }
            catch { throw Failure("config_write_failed") }
        case ["uninstall", "--yes"]: try store.uninstall()
        case _ where args.first == "transcripts": try transcripts(Array(args.dropFirst()), store)
        case _ where args.first == "instructions": try instructions(Array(args.dropFirst()), store)
        case _ where args.first == "modes": try modes(Array(args.dropFirst()), store)
        case _ where args.first == "usage": try usage(Array(args.dropFirst()), store)
        case _ where args.first == "update": try await update(Array(args.dropFirst()), store)
        case [], ["-h"], ["--help"], ["help"]: print(help)
        case ["--version"], ["version"]: print(Homebrew.version(of: Homebrew.app))
        default:
            if (3...5).contains(args.count), args[0] == "key", Credential.providers.contains(args[2]) {
                let settings = try? store.load()
                var options = args.dropFirst(3)
                // `--cleanup` is the flag’s name from before 1.1; keep it working.
                let cleanup = ["--post-processing", "--cleanup"].contains(options.first)
                if cleanup { options = options.dropFirst() }
                let target = cleanup ? settings?.cleanup : settings?.speech
                let destination = target.flatMap { $0.provider == args[2] ? $0 : nil } ?? Destination(provider: args[2])
                guard !cleanup || target == destination else { throw Failure("configuration") }
                if options == ["--checked"] {
                    guard let settings, target == destination,
                          try FileHandle.standardInput.readData(ofLength: 32) == settings.fingerprint()
                    else { throw Failure("configuration") }
                } else if !options.isEmpty { usageError(help) }
                _ = try destination.url()
                let item = store.credential(destination)
                if args[1] == "remove" { return try item.remove() }
                if args[1] == "none", destination.provider == "custom" { return try item.save(nil) }
                if args[1] == "set" {
                    return try item.save(isatty(STDIN_FILENO) == 0 ? input(limit: 4098) : promptKey(for: destination))
                }
            }
            let cli = args.count == 2 && args[0] == "transcribe"
            guard cli || args == ["check"] || args == ["upload"] else { usageError(help) }
            guard let settings = try? store.load() else { throw Failure("configuration") }
            let pcm: Data
            if cli {
                guard !settings.streamOnly else { throw Failure("configuration") }
                guard let data = try? readAudio(args[1]) else { throw Failure("invalid_audio") }
                pcm = data
            } else {
                let data = try input(limit: maxPCM + 36)
                guard try data.prefix(32) == settings.fingerprint() else { throw Failure("configuration") }
                if args == ["check"] {
                    guard store.credential(settings.speech).status != "required" else {
                        throw Failure("credential_unavailable")
                    }
                    return
                }
                guard data.count >= 36,
                      data.withUnsafeBytes({ $0.loadUnaligned(fromByteOffset: 32, as: UInt32.self) }) == data.count - 36
                else { throw Failure("invalid_audio") }
                pcm = data.dropFirst(36)
            }
            let key = try store.credential(settings.speech).read()
            let text = try await transcribe(pcm, settings: settings, endpoint: settings.speech.url().appendingPathComponent("audio/transcriptions"), key: key)
            if cli { if !text.isEmpty { print(text) } }
            else { try printJSON(text) }
        }
    }
}
