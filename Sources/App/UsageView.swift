import SwiftUI

/// The usage log by model over a period: requests, audio, bytes and tokens,
/// and with Show estimated costs on, what they cost and a place to price
/// models the build has no price for. Reads only local files.
struct UsageView: View {
    let log: UsageLog
    let prices: CustomPrices
    let showCosts: Bool
    /// Models configured now, listed even before they have records.
    let configured: [(UsageRecord.Stage, String, String)]
    let back: () -> Void
    @Environment(\.theme) private var theme
    @State private var period = Period.month
    @State private var records: [UsageRecord] = []
    @State private var custom: [String: ModelPrice] = [:]
    /// The model whose price is being edited, and the typed rates.
    @State private var editing: String?
    @State private var perMinute = ""
    @State private var inputRate = ""
    @State private var outputRate = ""
    @State private var confirming = false
    @FocusState private var rateFocused: Bool
    @State private var failure: String?

    enum Period: String, CaseIterable {
        case week = "7 days", month = "30 days", all = "All time"

        var since: Date? {
            switch self {
            case .week: return Calendar.current.date(byAdding: .day, value: -7, to: .now)
            case .month: return Calendar.current.date(byAdding: .day, value: -30, to: .now)
            case .all: return nil
            }
        }
    }

    private var summary: UsageSummary { UsageSummary(records, since: period.since, custom: custom, also: configured) }

    var body: some View {
        let summary = summary
        VStack(spacing: 14) {
            HStack {
                Button(action: back) { Label("General", systemImage: "chevron.left") }
                    .ouviButton().keyboardShortcut(.cancelAction)
                Spacer()
                Text("Usage").font(.headline).accessibilityAddTraits(.isHeader)
            }
            Picker("Period", selection: $period) {
                ForEach(Period.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().controlSize(.small)
            totals(summary.total)
            if summary.models.isEmpty {
                ContentUnavailableView(failure == nil ? "No usage yet" : "Usage log unavailable", systemImage: "chart.bar",
                                       description: Text(failure ?? "Turn on Keep a usage log in General, then dictate."))
                    .frame(height: 150)
            } else {
                ScrollViewReader { scroller in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(summary.models) { entry in
                                row(entry).id(entry.id)
                                if entry.id != summary.models.last?.id { Divider().padding(.horizontal, 12) }
                            }
                        }
                    }
                    .onChange(of: editing) {
                        guard let editing else { return }
                        withAnimation { scroller.scrollTo(editing, anchor: .bottom) }
                        rateFocused = true
                    }
                }
                .frame(maxHeight: 230).fixedSize(horizontal: false, vertical: true)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
            if let failure, !summary.models.isEmpty { Text(failure).font(.callout).foregroundStyle(theme.warning) }
            HStack(alignment: .top) {
                Text(showCosts ? "Estimates. Built-in prices are from OpenAI and OpenRouter, \(Prices.retrieved). OpenRouter’s reported cost is used when it sends one."
                     : "Turn on Show estimated costs in General to see what this cost.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Clear…", role: .destructive) { confirming = true }
                    .controlSize(.small).disabled(records.isEmpty)
            }
        }
        .onAppear(perform: reload)
        .alert("Clear the usage log?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) {
                do { try log.clear() } catch { failure = "Couldn’t clear the usage log." }
                reload()
            }
        } message: { Text("This deletes every usage record on this Mac. Your prices stay.") }
    }

    @ViewBuilder private func totals(_ total: UsageTotals) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if showCosts {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Estimated cost").font(.callout).foregroundStyle(.secondary)
                    Text(dollars(total.cost)).font(.system(size: 30, weight: .semibold)).monospacedDigit()
                        .contentTransition(.numericText())
                    if total.unpriced > 0 {
                        Text("\(total.unpriced) \(total.unpriced == 1 ? "request has" : "requests have") no price and \(total.unpriced == 1 ? "isn’t" : "aren’t") counted.")
                            .font(.caption).foregroundStyle(theme.warning)
                    }
                }
                Divider()
            }
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                GridRow {
                    stat("Requests", total.requests.formatted())
                    stat("Audio", minutes(total.audioSeconds))
                }
                GridRow {
                    stat("Sent", bytes(total.bytesSent))
                    stat("Tokens", total.tokens.formatted())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: 15, weight: .medium)).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func row(_ entry: UsageSummary.Model) -> some View {
        let t = entry.totals
        let price = CustomPrices.price(custom, provider: entry.provider, model: entry.model)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: entry.model).font(.system(size: 13, weight: .medium, design: .monospaced))
                        .lineLimit(1).truncationMode(.middle)
                    Text(details(entry)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if showCosts {
                    if t.requests > 0 && t.unpriced < t.requests {
                        Text(dollars(t.cost)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                    }
                    Button(price == nil ? "Set price" : "Price") { startEditing(entry, price: price) }
                        .controlSize(.small)
                        .accessibilityLabel("Price for \(entry.model)")
                }
            }
            if showCosts { priceNote(entry, price: price) }
            if editing == entry.id { editor(entry) }
        }
        .padding(12)
    }

    private func details(_ entry: UsageSummary.Model) -> String {
        let t = entry.totals
        var parts = [entry.stage == .transcription ? "Speech" : "Post-processing", Self.providerName(entry.provider)]
        if t.requests == 0 { parts.append("no requests yet") } else {
            parts.append("\(t.requests) \(t.requests == 1 ? "request" : "requests")")
            parts.append(entry.stage == .transcription ? minutes(t.audioSeconds) : "\(t.tokens.formatted()) tokens")
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func priceNote(_ entry: UsageSummary.Model, price: ModelPrice?) -> some View {
        let key = Prices.key(provider: entry.provider, model: entry.model)
        if entry.totals.reported > 0 && entry.totals.reported == entry.totals.requests {
            Text("Cost as \(Self.providerName(entry.provider)) reported it.").font(.caption).foregroundStyle(.secondary)
        } else if let price {
            Text("\(custom[key] == nil ? "Built-in" : "Your") price: \(Self.describe(price))")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Text("No price for this model. Set one to count it.").font(.caption).foregroundStyle(theme.warning)
        }
    }

    @ViewBuilder private func editor(_ entry: UsageSummary.Model) -> some View {
        let key = Prices.key(provider: entry.provider, model: entry.model)
        VStack(alignment: .leading, spacing: 8) {
            if entry.stage == .transcription {
                rateField("USD per minute of audio", text: $perMinute).focused($rateFocused)
            } else {
                rateField("USD per 1M input tokens", text: $inputRate).focused($rateFocused)
                rateField("USD per 1M output tokens", text: $outputRate)
            }
            HStack {
                if custom[key] != nil {
                    Button(Prices.builtIn(provider: entry.provider, model: entry.model) == nil ? "Remove price" : "Use built-in",
                           role: .destructive) { save(nil, for: entry) }
                }
                Spacer()
                Button("Cancel") { editing = nil }
                Button("Save") { save(typedPrice(entry), for: entry) }
                    .keyboardShortcut(.defaultAction).disabled(typedPrice(entry) == nil)
            }.controlSize(.small)
        }
        .padding(10).background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
    }

    private func rateField(_ label: String, text: Binding<String>) -> some View {
        HStack {
            Text(label).font(.callout)
            Spacer()
            TextField("0.00", text: text).textFieldStyle(.roundedBorder).frame(width: 90)
                .multilineTextAlignment(.trailing).accessibilityLabel(label)
        }
    }

    private func typedPrice(_ entry: UsageSummary.Model) -> ModelPrice? {
        func rate(_ text: String) -> Double? { Double(text.trimmingCharacters(in: .whitespaces)) }
        let price = entry.stage == .transcription
            ? rate(perMinute).map { ModelPrice(perMinute: $0) }
            : rate(inputRate).flatMap { input in rate(outputRate).map { ModelPrice(inputPerMillion: input, outputPerMillion: $0) } }
        return price?.valid == true ? price : nil
    }

    private func startEditing(_ entry: UsageSummary.Model, price: ModelPrice?) {
        func text(_ value: Double?) -> String { value.map { String($0) } ?? "" }
        perMinute = text(price?.perMinute)
        inputRate = text(price?.inputPerMillion)
        outputRate = text(price?.outputPerMillion)
        editing = editing == entry.id ? nil : entry.id
    }

    private func save(_ price: ModelPrice?, for entry: UsageSummary.Model) {
        do {
            try prices.set(price, provider: entry.provider, model: entry.model)
            editing = nil
            failure = nil
        } catch { failure = "Couldn’t save the price. Check the settings folder permissions." }
        custom = (try? prices.load()) ?? custom
    }

    private func reload() {
        failure = nil
        do { records = try log.records() } catch {
            records = []
            failure = "Couldn’t read the usage log. Its folder must be private to you."
        }
        custom = (try? prices.load()) ?? [:]
    }

    static func providerName(_ provider: String) -> String {
        ["openai": "OpenAI", "openrouter": "OpenRouter", "custom": "Custom"][provider] ?? provider
    }

    static func describe(_ price: ModelPrice) -> String {
        func amount(_ value: Double) -> String { "$" + value.formatted(.number.precision(.significantDigits(1...6))) }
        var parts: [String] = []
        if let rate = price.perMinute { parts.append("\(amount(rate)) a minute") }
        if let rate = price.inputPerMillion { parts.append("\(amount(rate)) per 1M input tokens") }
        if let rate = price.outputPerMillion { parts.append("\(amount(rate)) per 1M output tokens") }
        return parts.joined(separator: ", ")
    }

    private func minutes(_ seconds: Double) -> String {
        seconds < 60 ? "\(Int(seconds.rounded())) s" : String(format: "%.1f min", seconds / 60)
    }

    private func bytes(_ count: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(count), countStyle: .file) }
}
