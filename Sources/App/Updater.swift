import Foundation
import os

/// Finds and installs a newer ouvi through the helper's `update` commands,
/// which work only for a copy installed with the Homebrew cask.
@MainActor
final class Updater: ObservableObject {
    enum State: Equatable {
        case idle, checking
        case upToDate(String)
        case available(current: String, latest: String)
        /// This copy didn't come from the cask, so ouvi can't update it.
        case notHomebrew
        case installing(String)
        /// What went wrong, for the user.
        case failed(String)
    }

    @Published private(set) var state = State.idle
    private let run: HelperRun?
    private let log: AppLog
    private var timer: Timer?
    static let interval: TimeInterval = 24 * 60 * 60

    init(run: HelperRun?, log: AppLog = .inert) {
        self.run = run
        self.log = log
    }

    /// The newer version found, until it is installed.
    var latest: String? {
        if case .available(_, let latest) = state { return latest }
        return nil
    }

    /// Checks now and then once a day while `on`, as the setting says.
    func schedule(_ on: Bool) {
        guard on != (timer != nil) else { return }
        timer?.invalidate()
        timer = nil
        guard on else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.check() }
        }
        Task { await check() }
    }

    func check() async {
        guard let run, state != .checking else { return }
        if case .installing = state { return }
        state = .checking
        struct Reply: Decodable { let current: String, latest: String?, homebrew: Bool }
        let output = OSAllocatedUnfairLock(initialState: "")
        let exit = await run(["update", "check"], nil) { line in output.withLock { $0 = line } }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard exit.status == 0, let reply = try? decoder.decode(Reply.self, from: Data(output.withLock { $0 }.utf8)) else {
            state = .failed(Self.explain(exit.error))
            return
        }
        if !reply.homebrew { state = .notHomebrew }
        else if let latest = reply.latest, Self.newer(latest, than: reply.current) {
            state = .available(current: reply.current, latest: latest)
        } else { state = .upToDate(reply.current) }
    }

    /// Runs the cask upgrade. True once Homebrew has replaced the app, which
    /// should then reopen.
    func install() async -> Bool {
        guard let run, case .available(_, let latest) = state else { return false }
        state = .installing(latest)
        let exit = await run(["update", "install"], nil) { _ in }
        guard exit.status == 0 else {
            log.record(.updateFailed, AppLogFields(code: exit.error ?? "update_failed"))
            state = .failed(Self.explain(exit.error))
            return false
        }
        log.record(.updateInstalled)
        return true
    }

    /// Compares dotted version numbers; anything else is never newer.
    static func newer(_ candidate: String, than current: String) -> Bool {
        func parts(_ version: String) -> [Int]? {
            let numbers = version.split(separator: ".").map { Int($0) }
            return numbers.isEmpty || numbers.contains(nil) ? nil : numbers.compactMap { $0 }
        }
        guard let new = parts(candidate), let old = parts(current) else { return false }
        for index in 0..<max(new.count, old.count) {
            let (a, b) = (index < new.count ? new[index] : 0, index < old.count ? old[index] : 0)
            if a != b { return a > b }
        }
        return false
    }

    static func explain(_ code: String?) -> String {
        switch code {
        case "update_unreachable": return "Couldn’t reach ouvi’s Homebrew tap on GitHub. Check your connection and try again."
        case "not_homebrew": return "This copy of ouvi wasn’t installed with Homebrew, so ouvi can’t update it."
        case "update_not_installed": return "Homebrew finished without installing a newer ouvi."
        default: return "Homebrew couldn’t upgrade ouvi. Its output is in update.log in ouvi’s logs folder."
        }
    }
}
