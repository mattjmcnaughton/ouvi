import SwiftUI

/// What the compact indicator says for one stage. Ready, review and issues
/// are not its to show: review and issues need buttons, so they open the panel.
struct IndicatorContent: Equatable {
    enum Glyph: Hashable {
        case starting, recording, working, done
        /// An SF Symbol inside the ring, for an ending that is not a paste.
        case symbol(String)
    }

    let glyph: Glyph
    /// Beside the ring in the pill; while recording the timer stands there.
    let label: String?
    /// Where the text is going, while recording.
    let detail: String?
    /// The request's mode by name, while recording and when modes are in use.
    let mode: String?
    /// The whole state in words, for VoiceOver.
    let spoken: String

    /// `listening`: the microphone is already open, which it is before the
    /// helper admits the request. The indicator says Recording from then.
    init?(stage: DemoStage, destination: String?, listening: Bool = false, mode: String? = nil) {
        switch stage {
        case .ready, .fallback, .issue: return nil
        case .awaitingAdmission where !listening:
            (glyph, label, detail, spoken) = (.starting, "Starting…", nil, "Preparing to record")
        case .awaitingAdmission, .recording:
            let going = destination.map { "into \($0)" } ?? "for review"
            (glyph, label, detail, spoken) = (.recording, nil, going,
                                              "Recording \(going)" + (mode.map { ", \($0) mode" } ?? ""))
        case .transcribing:
            (glyph, label, detail, spoken) = (.working, "Transcribing…", nil, "Transcribing")
        case .cleaning:
            (glyph, label, detail, spoken) = (.working, "Post-processing…", nil, "Post-processing")
        case .delivered:
            // Pasted or typed: either way the text is in the app now.
            let done = destination.map { "Inserted into \($0)" } ?? "Inserted"
            (glyph, label, detail, spoken) = (.done, done, nil, done)
        case .cancelled:
            (glyph, label, detail, spoken) = (.symbol("xmark"), "Cancelled", nil, "Recording cancelled")
        case .noSpeech:
            (glyph, label, detail, spoken) = (.symbol("waveform.slash"), "No speech detected", nil, "No speech detected")
        }
        self.mode = glyph == .recording ? mode : nil
    }
}

/// The five voice bars of the ouvi ring, shared by the indicator and the
/// menu bar icon.
enum RingBars {
    /// Bar heights as fractions of the tallest, as in Resources/AppIcon.svg.
    static let profile: [CGFloat] = [0.30, 0.68, 1.0, 0.54, 0.35]

    /// The bars while recording, as fractions of the tallest idle bar. The
    /// newest level drives the middle bar and older ones the bars beside it,
    /// so a sound ripples outward. Silence keeps a third of each bar.
    static func heights(levels: [Float]) -> [CGFloat] {
        let recent = Array(levels.suffix(3).reversed())
        return profile.enumerated().map { index, fraction in
            let age = abs(index - 2)
            let level = CGFloat(age < recent.count ? min(max(recent[age], 0), 1) : 0)
            return fraction * (0.3 + 0.85 * level)
        }
    }
}

/// The ring from the menu bar, at any size: red with the bars following the
/// voice while recording, a turning arc while the provider works, a green
/// check once the text is in the app.
struct RingGlyph: View {
    let glyph: IndicatorContent.Glyph
    var levels: [Float] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.theme) private var theme

    var body: some View {
        GeometryReader { proxy in
            // Drawn on the menu bar icon's 18-point grid.
            let unit = min(proxy.size.width, proxy.size.height) / 18
            ZStack {
                switch glyph {
                case .starting:
                    ring(unit).opacity(0.45)
                    bars(RingBars.profile, unit).opacity(0.45)
                case .recording:
                    ZStack {
                        Circle().fill(theme.recording).padding(unit)
                        // Cut out, as in the menu bar: what is behind shows through.
                        bars(reduceMotion ? RingBars.profile : RingBars.heights(levels: levels), unit)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: levels)
                case .working:
                    ring(unit).opacity(0.2)
                    TimelineView(.animation(paused: reduceMotion)) { timeline in
                        Circle().trim(from: 0, to: 0.28)
                            .stroke(style: StrokeStyle(lineWidth: 1.5 * unit, lineCap: .round))
                            .padding(1.75 * unit)
                            .rotationEffect(.degrees(reduceMotion ? -90
                                : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360))
                    }
                    bars(RingBars.profile.map { $0 * 0.55 }, unit).opacity(0.6)
                case .done:
                    ZStack {
                        Circle().fill(theme.done).padding(unit)
                        Image(systemName: "checkmark").font(.system(size: 8.5 * unit, weight: .bold))
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
                case .symbol(let name):
                    ring(unit).opacity(0.45)
                    Image(systemName: name).font(.system(size: 7.5 * unit, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .accessibilityHidden(true)
    }

    private func ring(_ unit: CGFloat) -> some View {
        Circle().strokeBorder(lineWidth: 1.5 * unit).padding(unit)
    }

    private func bars(_ heights: [CGFloat], _ unit: CGFloat) -> some View {
        HStack(spacing: 1.05 * unit) {
            ForEach(heights.indices, id: \.self) { index in
                Capsule().frame(width: 1.55 * unit, height: max(1.55 * unit, heights[index] * 8.5 * unit))
            }
        }
    }
}

/// The compact recording indicator: a pill (ring, short meter, timer and
/// where the text is going), an orb (the ring alone) or Ovo, the egg, on its
/// own. It has no buttons; the shortcuts stop and cancel, and its window lets
/// clicks through.
@MainActor
struct IndicatorView: View {
    let style: IndicatorStyle
    let content: IndicatorContent
    var levels: [Float] = []
    var started: Date?
    /// A fixed time for previews; nil follows the clock.
    var clock: Date?
    /// Opens the full panel, for VoiceOver's press on Ovo; nil in previews.
    var expand: (() -> Void)?
    /// A pointer press on Ovo, each time it moves and once more when it ends
    /// (`true`): a short one is a click, a longer one drags (`IndicatorPanel`).
    var press: ((_ ended: Bool) -> Void)?
    /// Which egg Ovo draws.
    var ovo = OvoStyle.classic
    /// How big Ovo draws.
    var size = OvoSize.medium
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if style == .ovo {
            // Drawn without a surface: the egg is the indicator. Under Reduce
            // Motion each stage fades in as one still pose.
            let ovo = OvoGlyph(glyph: content.glyph, levels: levels, style: ovo).frame(width: size.points, height: size.points)
                .id(reduceMotion ? content.glyph : nil).transition(.opacity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(content.spoken)
            if let expand, let press {
                // Only the egg takes the click or the drag; its window lets the rest through.
                ovo.contentShape(Ellipse().inset(by: size.points * 0.1))
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { _ in press(false) }
                        .onEnded { _ in press(true) })
                    .pointerStyle(.link)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Opens the full panel")
                    .accessibilityAction { expand() }
            } else {
                ovo
            }
        } else {
            compact
        }
    }

    private var compact: some View {
        HStack(spacing: 9) {
            RingGlyph(glyph: content.glyph, levels: levels).frame(width: 26, height: 26)
                .id(content.glyph).transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
            if style == .pill {
                if content.glyph == .recording {
                    meter
                    ElapsedTime(started: started, clock: clock).monospacedDigit()
                }
                if let label = content.label { Text(label).transition(.opacity) }
                if let detail = content.detail {
                    // A long app name is cut short before the mode is.
                    HStack(spacing: 4) {
                        Text(detail).truncationMode(.middle).layoutPriority(-1)
                        if let mode = content.mode { Text("· \(mode)").fixedSize() }
                    }.foregroundStyle(.secondary)
                }
            }
        }
        .font(.system(size: 13, weight: .medium))
        .lineLimit(1)
        .padding(.leading, 5).padding(.trailing, style == .pill ? 14 : 5)
        .frame(height: IndicatorPlacement.height)
        .frame(maxWidth: IndicatorPlacement.pillWidth, alignment: .leading).fixedSize()
        .indicatorSurface(strong: contrast == .increased)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.spoken)
    }

    /// The last fourteen capture chunks; slots without audio yet stay dots.
    private var meter: some View {
        let recent = Array(levels.suffix(14))
        let empty = 14 - recent.count
        return HStack(spacing: 2) {
            ForEach(0..<14, id: \.self) { index in
                let level = index < empty ? 0 : CGFloat(recent[index - empty])
                Capsule().frame(width: 2.5, height: 3 + level * 17).opacity(index < empty ? 0.3 : 1)
            }
        }
        .frame(height: 20)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: levels)
        .accessibilityHidden(true)
    }
}

private extension View {
    /// Liquid Glass where the system has it; otherwise the system material
    /// behind the window, with a hairline that Increase Contrast strengthens.
    @ViewBuilder func indicatorSurface(strong: Bool) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { glassEffect(.regular, in: Capsule()) }
        else { materialSurface(strong: strong) }
        #else
        materialSurface(strong: strong)
        #endif
    }

    func materialSurface(strong: Bool) -> some View {
        background(BehindWindowMaterial())
            .overlay(Capsule().strokeBorder(.primary.opacity(strong ? 0.5 : 0.14)))
    }
}

/// SwiftUI materials blend within their window, which is clear here. This is
/// the system material over whatever is behind the window, capsule shaped.
private struct BehindWindowMaterial: NSViewRepresentable {
    final class Capsule: NSVisualEffectView {
        override func layout() {
            super.layout()
            layer?.cornerRadius = bounds.height / 2
        }
    }

    func makeNSView(context: Context) -> Capsule {
        let view = Capsule()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: Capsule, context: Context) {}
}

/// What the indicator's window shows, set by the shell.
@MainActor
final class IndicatorModel: ObservableObject {
    @Published var style = IndicatorStyle.pill
    @Published var ovo = OvoStyle.classic
    @Published var size = OvoSize.medium
    @Published var theme = AppTheme.classic
    /// Where the indicator sits inside its clear window.
    @Published var alignment = Alignment.top
    @Published var shown = false
}

/// The indicator inside its clear, fixed-size window. The window never
/// resizes; the pill grows, shrinks and fades inside it.
@MainActor
struct IndicatorHost: View {
    @ObservedObject var presentation: Presentation
    @ObservedObject var model: IndicatorModel
    /// Opens the full panel for the same request, when Ovo is clicked.
    let expand: () -> Void
    /// Clicks or drags Ovo (`IndicatorView.press`).
    let press: (_ ended: Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The last stage the indicator had words for, kept while it fades out.
    @State private var last: IndicatorContent?

    var body: some View {
        let current = IndicatorContent(stage: presentation.stage, destination: presentation.destination,
                                       listening: presentation.recordingStarted != nil, mode: presentation.mode)
        ZStack(alignment: model.alignment) {
            Color.clear
            if model.shown, let content = current ?? last {
                IndicatorView(style: model.style, content: content, levels: presentation.levels,
                              started: presentation.recordingStarted, expand: expand, press: press,
                              ovo: model.ovo, size: model.size)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .padding(IndicatorPlacement.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.28), value: model.shown)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .snappy(duration: 0.28), value: current)
        .onChange(of: current, initial: true) { if let current { last = current } }
        .themed(model.theme)
    }
}

extension StoredSettings {
    var ovoEgg: OvoStyle { OvoStyle(rawValue: ovoStyle) ?? .classic }
    var ovoScale: OvoSize { OvoSize(rawValue: ovoSize) ?? .medium }

    /// What a shortcut dictation shows while it works. The record shortcut
    /// keeps the full panel unless the indicator was chosen for it too.
    func indicator(intoApp: Bool) -> IndicatorStyle {
        guard intoApp || indicatorForRecord else { return .panel }
        return IndicatorStyle(rawValue: indicatorStyle) ?? .pill
    }

    /// The indicator goes beside the text cursor: only for an into-app
    /// dictation, only when that is turned on, and only for a style that has
    /// a window to place. Nothing else may ask an app where its cursor is.
    func placesAtCursor(intoApp: Bool) -> Bool {
        intoApp && indicatorAtCursor && [.pill, .orb, .ovo].contains(indicator(intoApp: true))
    }
}
