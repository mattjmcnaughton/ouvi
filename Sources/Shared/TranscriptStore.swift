import Foundation

struct TranscriptStore {
    let folder: URL
    /// Records that a file was saved or deleted; never its text, name or folder.
    private let log: AppLog

    init(_ path: String, environment: [String: String] = ProcessInfo.processInfo.environment, log: AppLog = .inert) {
        self.log = log
        if path.isEmpty {
            let root = environment["XDG_STATE_HOME"].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/state")
            folder = root.appendingPathComponent("ouvi/transcripts", isDirectory: true)
        } else {
            folder = URL(fileURLWithPath: path, isDirectory: true)
        }
    }

    struct Entry: Identifiable {
        let id: String
        let date: Date
        let preview: String
        fileprivate let inode: ino_t
    }

    private func directory() throws -> Int32 {
        let fd = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode == S_IFDIR | 0o700 else {
            close(fd)
            throw POSIXError(.EACCES)
        }
        return fd
    }

    func save(_ text: String) throws {
        guard !text.allSatisfy(\.isWhitespace) else { return }
        do { try write(text) } catch {
            log.record(.transcriptSaveFailed)
            throw error
        }
        log.record(.transcriptSaved)
    }

    private func write(_ text: String) throws {
        guard text.utf8.count <= 1 << 20 else { throw POSIXError(.EFBIG) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let dir = try directory()
        defer { close(dir) }
        let stamp = Date.now.ISO8601Format(.iso8601.timeSeparator(.omitted))
        try create("ouvi-\(stamp)-\(UUID().uuidString).txt", in: dir, text: text)
    }

    private func create(_ name: String, in dir: Int32, text: String) throws {
        let fd = openat(dir, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try file.write(contentsOf: Data(text.utf8))
            try file.close()
        } catch {
            unlinkat(dir, name, 0)
            throw error
        }
    }

    // Only manage our own files. Never follow a substituted link, open a device
    // or delete a replacement that wasn't in the list the user confirmed.
    private func inspect(_ name: String, in dir: Int32) -> stat? {
        var info = stat()
        guard fstatat(dir, name, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_uid == getuid(),
              info.st_mode == S_IFREG | 0o600, info.st_nlink == 1 else { return nil }
        return info
    }

    func list() throws -> [Entry] {
        let dir: Int32
        do { dir = try directory() } catch POSIXError.ENOENT { return [] }
        defer { close(dir) }
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        return try names.compactMap { name -> Entry? in
            guard name.range(of: #"\Aouvi-\d{4}-\d{2}-\d{2}T\d{6}Z-[0-9A-F-]{36}\.txt\z"#, options: .regularExpression) != nil,
                  let info = inspect(name, in: dir) else { return nil }
            let date = Date(timeIntervalSince1970: Double(info.st_birthtimespec.tv_sec) + Double(info.st_birthtimespec.tv_nsec) / 1e9)
            let prefix = try read(name, in: dir, inode: info.st_ino, limit: 512)
            return Entry(id: name, date: date, preview: String(prefix.prefix { !$0.isNewline }), inode: info.st_ino)
        }.sorted { $0.date > $1.date }
    }

    private func read(_ name: String, in dir: Int32, inode: ino_t, limit: Int) throws -> String {
        let fd = openat(dir, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_ino == inode, info.st_size <= 1 << 20,
              inspect(name, in: dir)?.st_ino == inode else { throw POSIXError(.EACCES) }
        let data = try FileHandle(fileDescriptor: fd).read(upToCount: limit) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    func text(_ entry: Entry) throws -> String {
        let dir = try directory()
        defer { close(dir) }
        return try read(entry.id, in: dir, inode: entry.inode, limit: 1 << 20)
    }

    /// The edited text was blank; the transcript is unchanged.
    struct BlankEdit: Error {}

    /// Hands `editor` a private copy of the transcript in this folder, then
    /// writes what it leaves back into the original file in place, so the file
    /// keeps its name, mode, inode and creation date even when an editor saves
    /// by renaming. Returns whether the text changed. The copy is removed
    /// afterwards, unless writing back failed and it holds the only edited text.
    func edit(_ entry: Entry, with editor: (URL) throws -> Void) throws -> Bool {
        let dir = try directory()
        defer { close(dir) }
        let original = try read(entry.id, in: dir, inode: entry.inode, limit: 1 << 20)
        let draft = ".ouvi-edit-\(UUID().uuidString).txt"
        try create(draft, in: dir, text: original)
        var keep = false
        defer { if !keep { unlinkat(dir, draft, 0) } }
        try editor(folder.appendingPathComponent(draft))
        var text = try readDraft(draft, in: dir)
        // Most editors end a saved file with a newline that Copy never included.
        if !original.hasSuffix("\n"), text.last == "\n" { text.removeLast() }
        guard text != original else { return false }
        guard !text.allSatisfy(\.isWhitespace) else { throw BlankEdit() }
        guard text.utf8.count <= 1 << 20 else { throw POSIXError(.EFBIG) }
        let fd = openat(dir, entry.id, O_WRONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_ino == entry.inode, inspect(entry.id, in: dir)?.st_ino == entry.inode
        else { throw POSIXError(.EACCES) }
        keep = true
        try file.truncate(atOffset: 0)
        try file.write(contentsOf: Data(text.utf8))
        try file.close()
        keep = false
        return true
    }

    /// An editor that saves by renaming replaces the copy, perhaps with another
    /// mode, so accept any regular file of ours there that others can't write.
    private func readDraft(_ name: String, in dir: Int32) throws -> String {
        let fd = openat(dir, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(.ENOENT) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_mode & 0o022 == 0 else { throw POSIXError(.EACCES) }
        let data = try file.read(upToCount: (1 << 20) + 1) ?? Data()
        guard data.count <= 1 << 20 else { throw POSIXError(.EFBIG) }
        return String(decoding: data, as: UTF8.self)
    }

    func delete(_ entries: [Entry]) throws {
        let dir = try directory()
        defer { close(dir) }
        var deleted = 0
        defer { if deleted > 0 { log.record(.transcriptsDeleted, AppLogFields(count: deleted)) } }
        for entry in entries {
            guard inspect(entry.id, in: dir)?.st_ino == entry.inode, unlinkat(dir, entry.id, 0) == 0
            else { throw POSIXError(.EIO) }
            deleted += 1
        }
    }
}
