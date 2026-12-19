import Foundation

/// One provider request, as metadata only: never audio, transcript text,
/// vocabulary, keys or addresses. The helper appends one per request the
/// provider answered with 200, when `track_usage` is on.
struct UsageRecord: Codable, Equatable {
    enum Stage: String, Codable { case transcription, postProcessing = "post_processing" }
    var time: Date
    var stage: Stage
    /// `batch` (one upload) or `stream` (a live session).
    var mode: String
    var provider: String
    var model: String
    /// Seconds of audio sent; nil for post-processing.
    var audioSeconds: Double?
    /// Bytes of the request bodies or WebSocket messages, both ways.
    var bytesSent: Int
    var bytesReceived: Int
    /// Tokens, when the provider's reply reports them.
    var inputTokens: Int?
    var outputTokens: Int?
    /// The cost the provider reported for this request, in USD (OpenRouter does).
    var reportedCost: Double?
    var durationMs: Int
}

/// What a model costs: per minute of audio, per million input tokens and per
/// million output tokens. A rate is nil when the model is not billed that way.
struct ModelPrice: Codable, Equatable {
    var perMinute: Double?
    var inputPerMillion: Double?
    var outputPerMillion: Double?

    enum CodingKeys: String, CodingKey {
        case perMinute = "per_minute", inputPerMillion = "input_per_million", outputPerMillion = "output_per_million"
    }

    init(perMinute: Double? = nil, inputPerMillion: Double? = nil, outputPerMillion: Double? = nil) {
        self.perMinute = perMinute; self.inputPerMillion = inputPerMillion; self.outputPerMillion = outputPerMillion
    }

    var valid: Bool {
        let rates = [perMinute, inputPerMillion, outputPerMillion].compactMap { $0 }
        return !rates.isEmpty && rates.allSatisfy { $0.isFinite && $0 >= 0 && $0 < 1_000_000 }
    }

    /// Nil when the record lacks a quantity this price needs, such as tokens
    /// from a provider that did not report them.
    func cost(_ record: UsageRecord) -> Double? {
        var total = 0.0
        if let perMinute, perMinute > 0 {
            guard let seconds = record.audioSeconds else { return nil }
            total += seconds / 60 * perMinute
        }
        if let rate = inputPerMillion, rate > 0 {
            guard let tokens = record.inputTokens else { return nil }
            total += Double(tokens) * rate / 1_000_000
        }
        if let rate = outputPerMillion, rate > 0 {
            guard let tokens = record.outputTokens else { return nil }
            total += Double(tokens) * rate / 1_000_000
        }
        return total
    }
}

/// Prices baked into the build from the providers' own data (`PriceTable.swift`,
/// written by `just prices`). Nothing here is fetched at run time.
enum Prices {
    static let builtIn: [String: ModelPrice] = {
        guard let table = try? JSONDecoder().decode([String: [Double?]].self, from: Data(json.utf8)) else { return [:] }
        return table.compactMapValues { $0.count == 3 ? ModelPrice(perMinute: $0[0], inputPerMillion: $0[1], outputPerMillion: $0[2]) : nil }
    }()

    static func key(provider: String, model: String) -> String { "\(provider):\(model)" }

    static func builtIn(provider: String, model: String) -> ModelPrice? { builtIn[key(provider: provider, model: model)] }
}

/// `$XDG_*_HOME/ouvi`, as the helper computes it; relative values are ignored.
func ouviFolder(_ variable: String, fallback: String, environment: [String: String]) -> URL {
    let root = environment[variable].flatMap { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : nil }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(fallback)
    return root.appendingPathComponent("ouvi", isDirectory: true)
}

/// Prices the user entered for models the build has no price for, or to
/// correct one: `prices.json` beside `config.json`, `0600`.
struct CustomPrices {
    let file: URL

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        file = ouviFolder("XDG_CONFIG_HOME", fallback: ".config", environment: environment)
            .appendingPathComponent("prices.json")
    }

    /// Empty when the file is missing; refuses a file others could change.
    func load() throws -> [String: ModelPrice] {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { return [:] }
            throw POSIXError(.EACCES)
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_mode & 0o022 == 0, let data = try handle.read(upToCount: 1 << 20) else { throw POSIXError(.EACCES) }
        // Plain coders: a key strategy would rewrite the model names used as keys.
        return try JSONDecoder().decode([String: ModelPrice].self, from: data).filter { $0.value.valid }
    }

    /// Sets (or with nil, removes) one model's price.
    func set(_ price: ModelPrice?, provider: String, model: String) throws {
        var prices = try load()
        prices[Prices.key(provider: provider, model: model)] = price
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try writePrivately(encoder.encode(prices), to: file)
    }

    /// The price used for a model: the user's, else the build's.
    static func price(_ custom: [String: ModelPrice], provider: String, model: String) -> ModelPrice? {
        custom[Prices.key(provider: provider, model: model)] ?? Prices.builtIn(provider: provider, model: model)
    }
}

/// Writes through a `0600` temporary file in the same folder, then renames it.
private func writePrivately(_ data: Data, to file: URL) throws {
    let temporary = file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).\(UUID().uuidString)")
    let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw POSIXError(.EIO) }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    do {
        try handle.write(contentsOf: data)
        try handle.close()
        guard rename(temporary.path, file.path) == 0 else { throw POSIXError(.EIO) }
    } catch {
        unlink(temporary.path)
        throw error
    }
}

extension JSONEncoder {
    static var usage: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        return encoder
    }
}

extension JSONDecoder {
    static var usage: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// The opt-in usage log: one JSON line per provider request in
/// `$XDG_STATE_HOME/ouvi/usage/usage.jsonl`, `0600` in a `0700` folder,
/// moving to `usage.jsonl.1` past 4 MiB so about two files' worth is kept.
struct UsageLog {
    let folder: URL
    static let limit = 4 << 20
    var file: URL { folder.appendingPathComponent("usage.jsonl") }
    var previous: URL { folder.appendingPathComponent("usage.jsonl.1") }

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        folder = ouviFolder("XDG_STATE_HOME", fallback: ".local/state", environment: environment)
            .appendingPathComponent("usage", isDirectory: true)
    }

    private func checkFolder() throws {
        var info = stat()
        guard lstat(folder.path, &info) == 0, info.st_uid == getuid(), info.st_mode == S_IFDIR | 0o700
        else { throw POSIXError(.EACCES) }
    }

    func append(_ record: UsageRecord) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try checkFolder()
        var line = try JSONEncoder.usage.encode(record)
        line.append(10)
        var info = stat()
        if lstat(file.path, &info) == 0, info.st_size + off_t(line.count) > Self.limit {
            guard rename(file.path, previous.path) == 0 else { throw POSIXError(.EIO) }
        }
        // One write per line with O_APPEND, so helpers finishing together never interleave.
        let fd = open(file.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        defer { close(fd) }
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode == S_IFREG | 0o600, info.st_nlink == 1,
              line.withUnsafeBytes({ write(fd, $0.baseAddress, $0.count) }) == line.count
        else { throw POSIXError(.EIO) }
    }

    /// Oldest first. Skips lines it cannot read rather than losing the rest.
    func records() throws -> [UsageRecord] {
        var info = stat()
        guard lstat(folder.path, &info) == 0 else { return [] }
        try checkFolder()
        return try [previous, file].flatMap { url -> [UsageRecord] in
            let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else {
                if errno == ENOENT { return [] }
                throw POSIXError(.EACCES)
            }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode == S_IFREG | 0o600,
                  let data = try handle.read(upToCount: Self.limit * 2) else { throw POSIXError(.EACCES) }
            return data.split(separator: 10).compactMap { try? JSONDecoder.usage.decode(UsageRecord.self, from: $0) }
        }
    }

    /// Deletes both files; the folder stays.
    func clear() throws {
        for url in [file, previous] where unlink(url.path) != 0 && errno != ENOENT { throw POSIXError(.EIO) }
    }
}

/// USD in cents, or to four places below a cent so small costs still show.
func dollars(_ value: Double) -> String {
    value > 0 && value < 0.01 ? String(format: "$%.4f", value) : String(format: "$%.2f", value)
}

/// Totals for one model, or for everything, over a period.
struct UsageTotals: Equatable {
    var requests = 0
    var audioSeconds = 0.0
    var bytesSent = 0
    var bytesReceived = 0
    var tokens = 0
    /// The cost of the requests that have one: reported, else priced.
    var cost = 0.0
    /// Requests with no reported cost and no usable price.
    var unpriced = 0
    /// Requests whose cost the provider reported.
    var reported = 0

    mutating func add(_ record: UsageRecord, price: ModelPrice?) {
        requests += 1
        audioSeconds += record.audioSeconds ?? 0
        bytesSent += record.bytesSent
        bytesReceived += record.bytesReceived
        tokens += (record.inputTokens ?? 0) + (record.outputTokens ?? 0)
        if let reportedCost = record.reportedCost {
            cost += reportedCost
            reported += 1
        } else if let priced = price?.cost(record) {
            cost += priced
        } else {
            unpriced += 1
        }
    }
}

/// The usage log grouped by model for the cost view and `ouvi usage`.
struct UsageSummary: Equatable {
    struct Model: Equatable, Identifiable {
        let stage: UsageRecord.Stage
        let provider: String
        let model: String
        var totals = UsageTotals()
        var id: String { "\(stage.rawValue) \(Prices.key(provider: provider, model: model))" }
    }

    var total = UsageTotals()
    var models: [Model] = []

    /// Records at or after `since` (all when nil). `also` lists models to show
    /// even without records, such as the ones configured now, so they can be priced.
    init(_ records: [UsageRecord], since: Date?, custom: [String: ModelPrice],
         also: [(UsageRecord.Stage, String, String)] = []) {
        var byID: [String: Model] = [:]
        for (stage, provider, model) in also {
            let entry = Model(stage: stage, provider: provider, model: model)
            byID[entry.id] = entry
        }
        for record in records where since.map({ record.time >= $0 }) ?? true {
            let price = CustomPrices.price(custom, provider: record.provider, model: record.model)
            var entry = Model(stage: record.stage, provider: record.provider, model: record.model)
            entry = byID[entry.id] ?? entry
            entry.totals.add(record, price: price)
            byID[entry.id] = entry
            total.add(record, price: price)
        }
        models = byID.values.sorted {
            ($0.totals.requests, $1.stage.rawValue, $1.model) > ($1.totals.requests, $0.stage.rawValue, $0.model)
        }
    }
}
