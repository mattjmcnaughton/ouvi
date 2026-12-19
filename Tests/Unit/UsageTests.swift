import XCTest

final class UsageTests: XCTestCase {
    private func record(_ stage: UsageRecord.Stage = .transcription, provider: String = "openai", model: String = "gpt-transcribe",
                        seconds: Double? = 90, input: Int? = nil, output: Int? = nil, reported: Double? = nil,
                        daysAgo: Double = 0) -> UsageRecord {
        UsageRecord(time: Date(timeIntervalSince1970: (1_800_000_000 - daysAgo * 86_400).rounded()), stage: stage, mode: "batch",
                    provider: provider, model: model, audioSeconds: seconds, bytesSent: 1_000, bytesReceived: 50,
                    inputTokens: input, outputTokens: output, reportedCost: reported, durationMs: 800)
    }

    private func temporaryRoot() -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testCostsUseTheReportedCostThenTheUsersPriceThenTheBuiltInOne() throws {
        // 90 s at $0.006 a minute; tokens at $0.40 and $1.60 per million.
        XCTAssertEqual(try XCTUnwrap(ModelPrice(perMinute: 0.006).cost(record())), 0.009, accuracy: 1e-12)
        let chat = record(.postProcessing, seconds: nil, input: 2_000, output: 500)
        XCTAssertEqual(try XCTUnwrap(ModelPrice(inputPerMillion: 0.4, outputPerMillion: 1.6).cost(chat)), 0.0016, accuracy: 1e-12)
        // A token price with no reported tokens is unknown, not free.
        XCTAssertNil(ModelPrice(inputPerMillion: 0.4, outputPerMillion: 1.6).cost(record(.postProcessing, seconds: nil)))

        XCTAssertEqual(Prices.builtIn(provider: "openai", model: "gpt-transcribe"), ModelPrice(perMinute: 0.0045))
        XCTAssertNotNil(Prices.builtIn(provider: "openrouter", model: "openai/whisper-large-v3-turbo"))
        XCTAssertNil(Prices.builtIn(provider: "custom", model: "gpt-transcribe"))
        let custom = ["openai:gpt-transcribe": ModelPrice(perMinute: 0.01)]
        let records = [record(), record(reported: 0.5), record(provider: "custom", model: "local")]
        let summary = UsageSummary(records, since: nil, custom: custom)
        // 0.015 (user's price beats the built-in 0.00675) + 0.5 reported; the Custom model has no price.
        XCTAssertEqual(summary.total.cost, 0.515, accuracy: 1e-12)
        XCTAssertEqual(summary.total.unpriced, 1)
        XCTAssertEqual(summary.total.reported, 1)
        XCTAssertEqual(UsageSummary(records, since: nil, custom: [:]).total.cost, 0.50675, accuracy: 1e-12)
    }

    func testSummaryGroupsByStageAndModelWithinThePeriod() {
        let records = [record(daysAgo: 10), record(daysAgo: 1), record(daysAgo: 0.5),
                       record(.postProcessing, model: "gpt-4.1-mini", seconds: nil, input: 100, output: 20)]
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let week = UsageSummary(records, since: now.addingTimeInterval(-7 * 86_400), custom: [:],
                                also: [(.postProcessing, "custom", "unused")])
        XCTAssertEqual(week.total.requests, 3)
        XCTAssertEqual(week.total.audioSeconds, 180)
        XCTAssertEqual(week.total.tokens, 120)
        XCTAssertEqual(week.models.map(\.model), ["gpt-transcribe", "gpt-4.1-mini", "unused"])
        XCTAssertEqual(week.models.map(\.totals.requests), [2, 1, 0])
        XCTAssertEqual(UsageSummary(records, since: nil, custom: [:]).total.requests, 4)
    }

    func testLogAppendsPrivateLinesRotatesAndClears() throws {
        let root = temporaryRoot()
        let log = UsageLog(environment: ["XDG_STATE_HOME": root.path])
        XCTAssertEqual(log.folder.path, root.appendingPathComponent("ouvi/usage").path)
        XCTAssertEqual(try log.records(), [])
        let first = record(), second = record(.postProcessing, seconds: nil, input: 5, output: 1, reported: 0.0001)
        try log.append(first)
        try log.append(second)
        XCTAssertEqual(try log.records(), [first, second])
        let attributes = { (url: URL) in try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }
        XCTAssertEqual(try attributes(log.folder), 0o700)
        XCTAssertEqual(try attributes(log.file), 0o600)
        let line = try String(contentsOf: log.file, encoding: .utf8).split(separator: "\n")[1]
        XCTAssertTrue(line.contains(#""stage":"post_processing""#) && line.contains(#""reported_cost":0.0001"#), String(line))

        // Past the limit the file moves aside, and both are still read.
        let filler = FileHandle(forWritingAtPath: log.file.path)!
        filler.seekToEndOfFile()
        filler.write(Data(repeating: 32, count: UsageLog.limit))
        filler.closeFile()
        let third = record(model: "gpt-live-transcribe")
        try log.append(third)
        XCTAssertEqual(try log.records(), [first, second, third])
        XCTAssertEqual(try String(contentsOf: log.file, encoding: .utf8).split(separator: "\n").count, 1)

        try log.clear()
        XCTAssertEqual(try log.records(), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: log.previous.path))

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: log.folder.path)
        XCTAssertThrowsError(try log.append(first))
        XCTAssertThrowsError(try log.records())
    }

    func testCustomPricesKeepModelNamesAndStayPrivate() throws {
        let root = temporaryRoot()
        let prices = CustomPrices(environment: ["XDG_CONFIG_HOME": root.path])
        XCTAssertEqual(try prices.load(), [:])
        // Upper case and slashes must survive: a key strategy would rewrite them.
        try prices.set(ModelPrice(perMinute: 0.002), provider: "custom", model: "Qwen/Qwen3-ASR")
        try prices.set(ModelPrice(inputPerMillion: 1, outputPerMillion: 2), provider: "openai", model: "gpt-x")
        XCTAssertEqual(try prices.load(), ["custom:Qwen/Qwen3-ASR": ModelPrice(perMinute: 0.002),
                                           "openai:gpt-x": ModelPrice(inputPerMillion: 1, outputPerMillion: 2)])
        let mode = try FileManager.default.attributesOfItem(atPath: prices.file.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        try prices.set(nil, provider: "openai", model: "gpt-x")
        XCTAssertEqual(try prices.load().keys.sorted(), ["custom:Qwen/Qwen3-ASR"])
        XCTAssertFalse(ModelPrice(perMinute: -1).valid)
        XCTAssertFalse(ModelPrice().valid)
    }
}
