import Foundation

/// Token counts and cost as providers report them: OpenAI transcription
/// (`input_tokens`, `output_tokens`), chat completions (`prompt_tokens`,
/// `completion_tokens`), and OpenRouter (`cost`, in USD, on both).
private struct ReportedUsage: Decodable {
    let input_tokens: Int?, output_tokens: Int?, prompt_tokens: Int?, completion_tokens: Int?
    let cost: Double?
}

/// When `track_usage` is on, appends one metadata record for a request the
/// provider answered. `reply` is the reply body, or a realtime event's
/// `usage` object, read only for token counts and cost. Never fails the request.
func recordUsage(_ settings: StoredSettings, stage: UsageRecord.Stage, mode: String, audioBytes: Int? = nil,
                 sent: Int, received: Int, reply: Data?, started: Date) {
    guard settings.trackUsage else { return }
    struct Body: Decodable { let usage: ReportedUsage? }
    let usage = reply.flatMap { data in
        (try? JSONDecoder().decode(Body.self, from: data))?.usage ?? (try? JSONDecoder().decode(ReportedUsage.self, from: data))
    }
    let speech = stage == .transcription
    let record = UsageRecord(
        time: Date(), stage: stage, mode: mode,
        provider: speech ? settings.provider : settings.cleanupProvider,
        model: speech ? settings.model : settings.cleanupModelID,
        // Canonical PCM is 16 kHz mono Float32: 64,000 bytes a second.
        audioSeconds: audioBytes.map { (Double($0) / 64_000 * 100).rounded() / 100 },
        bytesSent: sent, bytesReceived: received,
        inputTokens: usage?.input_tokens ?? usage?.prompt_tokens,
        outputTokens: usage?.output_tokens ?? usage?.completion_tokens,
        reportedCost: usage?.cost.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil },
        durationMs: Int(Date().timeIntervalSince(started) * 1000))
    try? UsageLog().append(record)
}

extension Helper {
    static let usageUsage = """
    ouvi usage [--days N]  (requests, audio, data and tokens per model from the usage log)
    ouvi usage price openai|openrouter|custom MODEL --per-minute USD | --per-million IN OUT | --remove
    ouvi usage clear --yes  (deletes the usage log)
    """

    static func usage(_ args: [String], _ store: Settings) throws {
        func usageError() -> Never {
            FileHandle.standardError.write(Data((usageUsage + "\n").utf8))
            exit(2)
        }
        if [["-h"], ["--help"], ["help"]].contains(args) { return print(usageUsage) }
        let log = UsageLog()
        let prices = CustomPrices()
        switch args.first {
        case "clear":
            guard args == ["clear", "--yes"] else { usageError() }
            do { try log.clear() } catch { throw Failure("usage_unavailable") }
        case "price":
            guard args.count >= 4, Credential.providers.contains(args[1]),
                  args[2].range(of: #"\A[A-Za-z0-9][A-Za-z0-9._:/@+-]{0,127}\z"#, options: .regularExpression) != nil
            else { usageError() }
            func number(_ text: String) -> Double? { Double(text).flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } }
            let options = Array(args.dropFirst(3))
            var price: ModelPrice?
            switch options.first {
            case "--remove" where options.count == 1: price = nil
            case "--per-minute" where options.count == 2:
                guard let rate = number(options[1]) else { usageError() }
                price = ModelPrice(perMinute: rate)
            case "--per-million" where options.count == 3:
                guard let input = number(options[1]), let output = number(options[2]) else { usageError() }
                price = ModelPrice(inputPerMillion: input, outputPerMillion: output)
            default: usageError()
            }
            guard price?.valid ?? true else { usageError() }
            do { try prices.set(price, provider: args[1], model: args[2]) } catch { throw Failure("usage_unavailable") }
        case nil, "--days":
            var days: Int?
            if !args.isEmpty {
                guard args.count == 2, let value = Int(args[1]), value >= 1 else { usageError() }
                days = value
            }
            let settings = store.exists ? try store.load() : nil
            guard let records = try? log.records(), let custom = try? prices.load() else { throw Failure("usage_unavailable") }
            let since = days.map { Calendar.current.date(byAdding: .day, value: -$0, to: Date())! }
            let summary = UsageSummary(records, since: since, custom: custom)
            if settings?.trackUsage != true {
                print("The usage log is off. Turn on Keep a usage log in Settings > General.")
            }
            let costs = settings?.showCosts == true
            let total = summary.total
            print("\(days.map { "Last \($0) days" } ?? "All time"): \(total.requests) requests, " +
                  "\(minutes(total.audioSeconds)) of audio, \(bytes(total.bytesSent)) sent, " +
                  "\(bytes(total.bytesReceived)) received, \(total.tokens.formatted()) tokens")
            if costs && total.requests > 0 {
                var line = "Estimated cost: \(dollars(total.cost))"
                if total.unpriced > 0 { line += " (\(total.unpriced) without a price, not counted)" }
                print(line)
            }
            let rows = summary.models.map { entry in
                let t = entry.totals
                var columns = [entry.stage == .transcription ? "speech" : "post-processing", entry.provider,
                               clean(entry.model), "\(t.requests)",
                               entry.stage == .transcription ? minutes(t.audioSeconds) : "\(t.tokens.formatted()) tokens",
                               bytes(t.bytesSent)]
                if costs { columns.append(t.unpriced == t.requests ? "no price" : dollars(t.cost)) }
                return columns
            }
            let widths = rows.first.map { $0.indices.map { i in rows.map { $0[i].count }.max() ?? 0 } } ?? []
            for columns in rows {
                // Names left, numbers right.
                print("  " + columns.indices.map { i in
                    let pad = String(repeating: " ", count: widths[i] - columns[i].count)
                    return i < 3 ? columns[i] + pad : pad + columns[i]
                }.joined(separator: "  "))
            }
            if costs, let missing = summary.models.first(where: { $0.totals.unpriced > 0 && $0.totals.reported == 0 }) {
                let flag = missing.stage == .transcription ? "--per-minute USD" : "--per-million IN OUT"
                print("Set a price: ouvi usage price \(missing.provider) \(clean(missing.model)) \(flag)")
            }
            if !costs { print("Costs are off. Turn on Show estimated costs in Settings > General to see them.") }
        default: usageError()
        }
    }

    /// Never let a stored name send escape sequences to the terminal.
    private static func clean(_ text: String) -> String {
        String(text.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : Character($0) })
    }

    private static func minutes(_ seconds: Double) -> String { String(format: "%.1f min", seconds / 60) }
    private static func bytes(_ count: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file)
    }
}
