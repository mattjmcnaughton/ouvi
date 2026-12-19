import Foundation

extension Helper {
    static let updateUsage = """
    ouvi update check  (the installed and the tap's latest version, as JSON)
    ouvi update install  (brew update, then brew upgrade --cask mattjmcnaughton/tap/ouvi)
    """

    /// Updates come only through the Homebrew cask that installed this copy.
    static func update(_ args: [String], _ settings: Settings) async throws {
        struct Check: Encodable { let current: String, latest: String?, homebrew: Bool }
        let cask = Homebrew.find()
        switch args {
        case ["check"]:
            // A copy Homebrew didn't install never asks the network.
            try printJSON(Check(current: Homebrew.version(of: Homebrew.app), latest: cask == nil ? nil : try await latestVersion(),
                                homebrew: cask != nil))
        case ["install"]:
            guard let cask else { throw Failure("not_homebrew") }
            try cask.upgrade(log: settings.state.appendingPathComponent("logs/update.log"))
            try printJSON(Homebrew.version(of: Homebrew.app))
        default:
            FileHandle.standardError.write(Data((updateUsage + "\n").utf8))
            exit(2)
        }
    }

    /// The version in the tap's cask, which is what `brew upgrade` installs.
    static func latestVersion() async throws -> String {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForResource = 30
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let cask = URL(string: "https://raw.githubusercontent.com/mattjmcnaughton/homebrew-tap/HEAD/Casks/ouvi.rb")!
        guard let (data, response) = try? await session.data(from: cask), (response as? HTTPURLResponse)?.statusCode == 200,
              data.count < 65536, let text = String(data: data, encoding: .utf8),
              let match = text.firstMatch(of: #/(?m)^\s*version\s+"(\d+(?:\.\d+){0,3})"/#)
        else { throw Failure("update_unreachable") }
        return String(match.1)
    }
}

/// The Homebrew installation that put this copy of ouvi where it is.
struct Homebrew {
    let brew: URL
    static let cask = "mattjmcnaughton/tap/ouvi"

    /// This executable, `ouvi.app/Contents/Helpers/ouvi`, with symlinks resolved.
    static var helper: URL { URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]).resolvingSymlinksInPath() }
    static var app: URL { helper.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }

    static func version(of app: URL) -> String {
        // Read the file each time: `Bundle` caches what it first read, and the upgrade replaces it.
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
            ?? "unknown"
    }

    /// The cask's `binary` stanza links `<prefix>/bin/ouvi` to the helper of
    /// the app it installed, so that link pointing here proves Homebrew
    /// installed this copy. Apple silicon uses /opt/homebrew; /usr/local is
    /// Homebrew's Intel prefix, which some Macs keep after migrating.
    static func find() -> Homebrew? {
        let files = FileManager.default
        for prefix in ["/opt/homebrew", "/usr/local"] {
            let brew = URL(fileURLWithPath: prefix + "/bin/brew")
            let link = URL(fileURLWithPath: prefix + "/bin/ouvi")
            guard (try? files.destinationOfSymbolicLink(atPath: link.path)) != nil,
                  link.resolvingSymlinksInPath().path == helper.path, helper.path.hasSuffix(".app/Contents/Helpers/ouvi"),
                  files.isExecutableFile(atPath: brew.path),
                  files.fileExists(atPath: prefix + "/Caskroom/ouvi") else { continue }
            return Homebrew(brew: brew)
        }
        return nil
    }

    /// Refreshes the taps, then upgrades the cask in place. `--no-quit` keeps
    /// Homebrew from quitting and reopening ouvi: ouvi isn't notarized, so the
    /// new copy arrives quarantined and a reopen from Homebrew would stop at
    /// Gatekeeper. Homebrew checks the download against the cask's sha256;
    /// ouvi then clears the quarantine as the cask's caveats tell people to,
    /// and the app reopens itself. brew's output goes to `update.log`.
    func upgrade(log: URL) throws {
        let before = Homebrew.version(of: Homebrew.app)
        try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let fd = open(log.path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Failure("update_failed") }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let prefix = brew.deletingLastPathComponent().deletingLastPathComponent().path
        var environment = ProcessInfo.processInfo.environment
        // A GUI app's PATH lacks Homebrew; brew finds the rest itself.
        environment["PATH"] = "\(prefix)/bin:\(prefix)/sbin:/usr/bin:/bin:/usr/sbin:/sbin"
        environment["USER"] = NSUserName()
        environment["LOGNAME"] = NSUserName()
        for arguments in [["update", "--quiet"], ["upgrade", "--cask", "--no-quit", Homebrew.cask]] {
            let process = Process()
            process.executableURL = brew
            process.arguments = arguments
            process.environment = environment
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = output
            output.write(Data("$ brew \(arguments.joined(separator: " "))\n".utf8))
            guard (try? process.run()) != nil else { throw Failure("update_failed") }
            process.waitUntilExit()
            guard process.terminationReason == .exit, process.terminationStatus == 0 else { throw Failure("update_failed") }
        }
        guard Homebrew.version(of: Homebrew.app) != before else { throw Failure("update_not_installed") }
        Homebrew.release(Homebrew.app)
    }

    /// Removes `com.apple.quarantine` from the bundle and everything in it.
    static func release(_ app: URL) {
        removexattr(app.path, "com.apple.quarantine", XATTR_NOFOLLOW)
        let items = FileManager.default.enumerator(atPath: app.path)
        while let item = items?.nextObject() as? String {
            removexattr(app.appendingPathComponent(item).path, "com.apple.quarantine", XATTR_NOFOLLOW)
        }
    }
}
