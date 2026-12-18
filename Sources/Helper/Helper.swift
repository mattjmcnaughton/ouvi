import Foundation

@main
enum Helper {
    static func main() async {
        umask(0o077)
        do { try await run(Array(CommandLine.arguments.dropFirst()), Settings(environment: ProcessInfo.processInfo.environment)) }
        catch {
            let code = (error as? Failure)?.code ?? "external_failed"
            FileHandle.standardError.write(Data((code + "\n").utf8))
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

    static func run(_ args: [String], _ store: Settings) async throws {
        switch args {
        case ["streaming-models"]:
            guard let key = try store.credential("openrouter").read(baseURL: nil) else { throw Failure("credential_unavailable") }
            for model in try await streamingModels(key: key) { print(model) }
        case ["stream"]:
            guard let settings = try? store.load(), settings.useStreaming,
                  try FileHandle.standardInput.readData(ofLength: 32) == settings.fingerprint() else { throw Failure("configuration") }
            if settings.onDevice { return try printJSON(try await OnDevice.stream(vocabulary: settings.vocabulary, frame: readFrame)) }
            let key = try store.credential(settings.provider).read(baseURL: settings.baseUrl)
            guard settings.provider == "custom" || key != nil else { throw Failure("credential_unavailable") }
            try printJSON(try await stream(settings, key: key))
        case ["settings", "show"]:
            struct Shown: Encodable {
                let path: String, exists: Bool, settings: StoredSettings?, logsDir: String
                let apiKeys: [String: Bool]
                let presets = StoredSettings.presets
                let onDevice: String
            }
            let keys = Dictionary(uniqueKeysWithValues: Credential.providers.map { ($0, store.credential($0).saved) })
            try printJSON(Shown(path: store.file.path, exists: store.exists, settings: try? store.load(),
                                logsDir: store.state.appendingPathComponent("logs").path, apiKeys: keys,
                                onDevice: await OnDevice.status()))
        case ["settings", "set"], ["settings", "set", "--replace"]:
            do { try store.save(input(limit: 1 << 20), replace: args.last == "--replace") }
            catch let error as Failure { throw error }
            catch { throw Failure("config_write_failed") }
        case ["uninstall", "--yes"]: try store.uninstall()
        case ["on-device", "status"]: print(await OnDevice.status())
        case ["on-device", "install"]: try await OnDevice.install()
        case ["--help"], []:
            print("""
            ouvi transcribe FILE.wav  (uploads to the saved external provider)
            ouvi settings show | settings set [--replace]  (JSON on stdin)
            ouvi key set|remove openai|openrouter|custom  (key on stdin)
            ouvi on-device status|install  (Apple's on-device model, macOS 26 and later)
            ouvi uninstall --yes  (deletes this profile's settings, logs and keys)
            """)
        default:
            if args.count == 3, args[0] == "key", Credential.providers.contains(args[2]) {
                let item = store.credential(args[2])
                if args[1] == "remove" { return try item.remove() }
                if args[1] == "set", isatty(STDIN_FILENO) == 0 {
                    let base = args[2] == "custom" ? try store.load().baseUrl : nil
                    guard args[2] != "custom" || base != nil else { throw Failure("configuration") }
                    return try item.save(input(limit: 4098), baseURL: base)
                }
            }
            let cli = args.count == 2 && args[0] == "transcribe"
            guard cli || args == ["check"] || args == ["upload"] else { throw Failure("invalid_command") }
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
                    if settings.onDevice {
                        switch await OnDevice.status() {
                        case "installed": return
                        case "not_installed": throw Failure("on_device_model_missing")
                        default: throw Failure("on_device_unavailable")
                        }
                    }
                    guard settings.provider == "custom" || store.credential(settings.provider).saved else {
                        throw Failure("credential_unavailable")
                    }
                    return
                }
                guard data.count >= 36,
                      data.withUnsafeBytes({ $0.loadUnaligned(fromByteOffset: 32, as: UInt32.self) }) == data.count - 36
                else { throw Failure("invalid_audio") }
                pcm = data.dropFirst(36)
            }
            if settings.onDevice {
                let text = try await OnDevice.transcribe(pcm, vocabulary: settings.vocabulary)
                if cli { if !text.isEmpty { print(text) } } else { try printJSON(text) }
                return
            }
            let key = try store.credential(settings.provider).read(baseURL: settings.baseUrl)
            guard settings.provider == "custom" || key != nil else { throw Failure("credential_unavailable") }
            let text = try await transcribe(pcm, settings: settings, endpoint: settings.endpoint(), key: key)
            if cli { if !text.isEmpty { print(text) } }
            else { try printJSON(text) }
        }
    }
}
