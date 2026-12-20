import CryptoKit
import Foundation
import Security

struct Settings {
    let directory: URL
    let state: URL
    var file: URL { directory.appendingPathComponent("config.json") }
    var exists: Bool { FileManager.default.fileExists(atPath: file.path) }

    init(environment: [String: String]) {
        func root(_ name: String, _ fallback: String) -> URL {
            let base = environment[name].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(fallback)
            return base.appendingPathComponent("ouvi")
        }
        directory = root("XDG_CONFIG_HOME", ".config")
        state = root("XDG_STATE_HOME", ".local/state")
    }

    // Keep independent XDG profiles (including disposable tests) from using
    // one another's credentials, especially on a keyless custom endpoint.
    func credential(_ destination: Destination) -> Credential {
        let profile = Data(SHA256.hash(data: Data(directory.path.utf8))).base64EncodedString()
        return Credential(account: "\(destination.provider):\(profile)", destination: destination)
    }

    private func checkDirectory() throws {
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_uid == getuid(),
              info.st_mode == S_IFDIR | 0o700 else { throw Failure("config_unloadable") }
    }

    func load() throws -> StoredSettings {
        try checkDirectory()
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw Failure("config_unloadable") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode == S_IFREG | 0o600,
              let data = try handle.read(upToCount: 1_048_577) else { throw Failure("config_unloadable") }
        // A file from before streaming and post-processing excluded each other may have both on.
        return try decode(data).exclusive
    }

    func save(_ data: Data, replace: Bool) throws {
        if exists && !replace && (try? load()) == nil { throw Failure("config_unloadable") }
        let value = try decode(data)
        // New settings choose one: a file is never written with both on.
        guard !(value.useStreaming && value.postprocess) else {
            throw Failure("config_invalid: streaming with post-processing")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try checkDirectory()
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        try encoder.encode(value).write(to: file, options: .atomic)
    }

    private func decode(_ data: Data) throws -> StoredSettings {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard data.count <= 1 << 20, let value = try? decoder.decode(StoredSettings.self, from: data),
              value.external, value.modelId == nil, ["standard", "vim"].contains(value.editorMode),
              PostProcessingInstructions.Mode(rawValue: value.postProcessingInstructions) != nil,
              Set(value.allShortcuts.compactMap(Shortcut.init)).count == value.allShortcuts.count,
              IndicatorStyle(rawValue: value.indicatorStyle) != nil,
              IndicatorPosition(rawValue: value.indicatorPosition) != nil, value.indicatorOffset?.valid != false,
              OvoSize(rawValue: value.ovoSize) != nil, OvoStyle(rawValue: value.ovoStyle) != nil, AppTheme(rawValue: value.theme) != nil
        else { throw Failure("config_invalid: settings") }
        for model in [value.model, value.cleanupModelID] {
            guard model.range(of: #"\A[A-Za-z0-9][A-Za-z0-9._:/@+-]{0,127}\z"#, options: .regularExpression) != nil
            else { throw Failure("config_invalid: model") }
        }
        let path = value.transcriptsDir
        guard path.isEmpty || (path.hasPrefix("/") && path != "/" && path.utf8.count < PATH_MAX &&
            path.rangeOfCharacter(from: .controlCharacters) == nil &&
            !path.split(separator: "/").contains("..")) else { throw Failure("config_invalid: transcripts folder") }
        guard value.vocabulary.count <= 200, value.vocabulary.joined().utf8.count <= 16384,
              value.vocabulary.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.count <= 100 &&
                  $0.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil }) else {
            throw Failure("config_invalid: vocabulary")
        }
        guard Modes.valid(value.mode), Modes.valid(value.modeApps) else { throw Failure("config_invalid: modes") }
        guard value.useStreaming ? value.presetStreaming != false : !value.streamOnly else {
            throw Failure("config_invalid: streaming")
        }
        _ = try value.speech.url()
        _ = try value.cleanup.url()
        return value
    }

    func uninstall() throws {
        for provider in Credential.providers { try credential(Destination(provider: provider)).removeAll() }
        for folder in [directory, state] where FileManager.default.fileExists(atPath: folder.path) {
            var info = stat()
            guard lstat(folder.path, &info) == 0, info.st_uid == getuid(),
                  info.st_mode & S_IFMT == S_IFDIR else { throw Failure("uninstall_failed") }
            try FileManager.default.removeItem(at: folder)
        }
    }
}

extension Destination {
    func url() throws -> URL {
        let invalid = Failure("config_invalid: provider or base URL")
        let base = address
        guard Credential.providers.contains(provider), base.utf8.count <= 2048, let parts = URLComponents(string: base),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, let url = parts.url, url.absoluteString == base,
              parts.scheme == "https" || (parts.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
        else { throw invalid }
        return url
    }
}

struct Credential {
    static let providers = ["openai", "openrouter", "custom"]
    let account: String
    let destination: Destination
    // Keep the original account for stock endpoints and pre-upgrade Custom keys.
    // Group all overrides by profile so uninstall can remove even retired addresses.
    private var overrides: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.mattjmcnaughton.ouvi.api-key.\(account)"]
    }

    private var legacy: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.mattjmcnaughton.ouvi.api-key",
         kSecAttrAccount as String: account]
    }

    private var query: [String: Any] {
        guard let base = destination.override else { return legacy }
        var query = overrides
        query[kSecAttrAccount as String] = Data(SHA256.hash(data: Data(base.utf8))).base64EncodedString()
        return query
    }

    var saved: Bool { status == "saved" }

    /// `saved`, `none` (Custom chose No key for this address), `optional` (Custom
    /// with nothing saved for any address), or `required`. Never the key itself.
    var status: String {
        guard destination.provider == "custom" else {
            return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess ? "saved" : "required"
        }
        do {
            guard let secret = try stored() else { return "optional" }
            return secret.key == nil ? "none" : "saved"
        } catch { return "required" }
    }

    func read() throws -> String? {
        if let secret = try stored() { return secret.key }
        if destination.provider == "custom" { return nil }
        throw Failure("credential_unavailable")
    }

    /// This address's item. Custom with no item here falls back to no key only
    /// when no Custom address in this profile has a key or a No key choice:
    /// never silently turn an authenticated Custom setup into a keyless upload.
    private func stored() throws -> Secret? {
        if let secret = try read(query) { return secret }
        guard destination.provider == "custom" else { return nil }
        if let secret = try read(legacy) { return secret }
        if SecItemCopyMatching(overrides as CFDictionary, nil) == errSecItemNotFound { return nil }
        throw Failure("credential_unavailable")
    }

    private func read(_ query: [String: Any]) throws -> Secret? {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data,
              let secret = try? JSONDecoder().decode(Secret.self, from: bytes), secret.baseURL == destination.override,
              secret.key != nil || destination.provider == "custom"
        else { throw Failure("credential_unavailable") }
        return secret
    }

    // A custom provider changing address must never inherit the former key.
    // A nil key records an explicit No key for this one Custom address.
    private struct Secret: Codable {
        let key: String?
        let baseURL: String?
    }

    /// Saves a key, or with nil input, No key for this Custom address.
    func save(_ input: Data?) throws {
        var key: String?
        if let input {
            key = String(decoding: input, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let key, (1...4096).contains(key.utf8.count), key.utf8.allSatisfy({ (33...126).contains($0) })
            else { throw Failure("api_key_invalid") }
        } else {
            guard destination.provider == "custom", destination.override != nil else { throw Failure("invalid_command") }
            // A pre-upgrade key bound to this address would otherwise linger unused.
            if (try? read(legacy)) != nil { try remove(legacy) }
        }
        let value = [kSecValueData as String: try JSONEncoder().encode(Secret(key: key, baseURL: destination.override))]
        var status = SecItemAdd(query.merging(value) { _, new in new } as CFDictionary, nil)
        if status == errSecDuplicateItem { status = SecItemUpdate(query as CFDictionary, value as CFDictionary) }
        guard status == errSecSuccess else { throw Failure("credential_write_failed") }
    }

    func remove() throws {
        if destination.provider == "custom", (try? read(legacy)) != nil { try remove(legacy) }
        try remove(query)
    }

    func removeAll() throws {
        try remove(legacy)
        // The macOS file-based Keychain otherwise deletes only the first match.
        var all = overrides
        all[kSecMatchLimit as String] = kSecMatchLimitAll
        try remove(all)
    }

    private func remove(_ query: [String: Any]) throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure("credential_write_failed") }
    }
}
