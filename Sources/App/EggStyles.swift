import SwiftUI

/// Where each part of the bars, headphones, nest and smiling eggs is for one
/// moment, in Ovo's 100-unit square. The body leans, squashes and hops as
/// `OvoPose` does. Under Reduce Motion nothing moves, turns or scales: the
/// voice shows only in opacity, and each stage holds one still pose.
struct EggPose: Equatable {
    var tilt = 0.0
    var stretch = CGSize(width: 1, height: 1)
    /// Upward, for the hop once the text is in.
    var lift = 0.0
    /// The opacity of the egg's ink: low while starting.
    var ink = 1.0
    /// 1 open, near 0 mid-blink.
    var eyeOpen = 1.0
    /// An SF Symbol beside the egg, for an ending that is not a paste.
    var badge: String?

    /// Voice bars: each strip's height, as a fraction of the whole egg, and opacity.
    var strips = RingBars.profile.map { 0.45 + 0.4 * Double($0) }
    var stripOpacity = [Double](repeating: 1, count: 5)
    /// How far the gaps between the strips have closed, once the text is in.
    var closed = 0.0

    /// Headphones: the left and right cups' scale, and their opacity.
    var cups = [CGSize(width: 1, height: 1), CGSize(width: 1, height: 1)]
    var cupOpacity = 1.0

    /// Nest: how far the egg sits below its full height in the ring.
    var sink = 0.0
    /// Sideways, for glancing about while the provider works.
    var glance = 0.0
    var ring = 1.0
    /// Where the working arc has turned to, in turns; nil when it is not shown.
    var arc: Double?

    /// Mascots: how far ears or tufts perk up with the voice, 0...1; how far
    /// the body floats, downward; and a working sway of ears, -1...1-ish.
    var perk = 0.0
    var bob = 0.0
    var swing = 0.0

    /// Smiling egg: how far the open mouth drops, the blush, and the hum's phase.
    var mouth = 11.0
    var blush = 0.0
    var hum = 0.0

    /// `elapsed`: seconds since the stage's glyph last changed.
    init(style: OvoStyle, glyph: IndicatorContent.Glyph, levels: [Float], time: TimeInterval, elapsed: TimeInterval,
         reduceMotion: Bool) {
        let clamp = { (value: Float) in Double(value.isFinite ? min(max(value, 0), 1) : 0) }
        let level = clamp(levels.last ?? 0)
        let moving = !reduceMotion
        let body = OvoPose(glyph: glyph, level: levels.last ?? 0, time: time, elapsed: elapsed, reduceMotion: reduceMotion)
        (tilt, stretch, lift) = (body.tilt, body.stretch, body.lift)
        let hop = moving ? sin(.pi * min(1, max(0, elapsed) / 0.4)) : 0
        switch glyph {
        case .starting:
            ink = 0.45
            sink = 20 + (moving ? 1.5 * sin(time * 2.2) : 0)
            if moving { bob = 1.5 * sin(time * 2.2) }
            ring = 0.45
        case .recording:
            // As the menu bar's bars: the newest level in the middle strip,
            // older ones beside it, a third of the height in silence.
            let recent = levels.suffix(3).reversed().map(clamp)
            let heard = (0..<5).map { index -> Double in
                let age = abs(index - 2)
                let heardLevel: Double = age < recent.count ? recent[age] : 0
                return (0.3 + 0.85 * heardLevel) / 1.15
            }
            blush = 0.1 + 0.28 * level
            if moving {
                strips = heard.map { 0.4 + 0.6 * $0 }
                let cup = CGSize(width: 1 + 0.35 * level, height: 1 + 0.15 * level)
                cups = [cup, cup]
                sink = -4 * level
                mouth = 5 + 11 * level
                perk = level
                bob = -3 * level
            } else {
                strips = [Double](repeating: 1, count: 5)
                stripOpacity = heard.map { 0.35 + 0.65 * $0 }
                cupOpacity = 0.35 + 0.65 * level
                ring = 0.45 + 0.55 * level
            }
        case .working:
            ring = 0.25
            arc = moving ? time.truncatingRemainder(dividingBy: 1) : -130.0 / 360
            if moving {
                strips = (0..<5).map { 0.66 + 0.26 * sin(time * 7 - Double($0) * 0.95) }
                swing = 0.14 * sin(time * 6)
                cups = [CGSize(width: 1 + swing, height: 1 + swing), CGSize(width: 1 - swing, height: 1 - swing)]
                bob = 2 * sin(time * 3)
                glance = 4 * tanh(4 * sin(time * 2.6))
                hum = time * 8
            } else if style == .bars {
                ink = 0.6
            }
            // The bars' ripple is their working motion, so they do not sway as well.
            if style == .bars { tilt = 0 }
        case .done:
            strips = [Double](repeating: 1, count: 5)
            closed = moving ? min(1, max(0, elapsed) / 0.25) : 1
            sink = -8 * hop
        case .symbol(let name):
            badge = name
            sink = 20
            ring = 0.45
            if style == .bars { ink = 0.45 }
        }
        if style == .nest {
            // The nest's egg bobs and leans inside the ring, which stays put.
            (tilt, stretch, lift) = (glyph == .recording && moving ? 3 + 5 * level : 0, CGSize(width: 1, height: 1), 0)
        }
        let blinking: Bool
        switch glyph {
        case .done, .symbol: blinking = false
        default: blinking = style == .nest || glyph == .working
        }
        if moving, blinking, time.truncatingRemainder(dividingBy: style == .nest ? 3.7 : 4.3) < 0.13 { eyeOpen = 0.12 }
    }
}

/// The voice bars, headphones, nest and smiling eggs from the app icon's
/// family. Like Ovo, every part is a path in a 100-unit square, drawn in the
/// system's ink and an opaque shell so it reads on any wallpaper, and the
/// theme's recording and done colors.
struct EggDrawing: View {
    let style: OvoStyle
    let glyph: IndicatorContent.Glyph
    let unit: CGFloat
    let pose: EggPose
    @Environment(\.theme) var theme

    let shell = Color(nsColor: .textBackgroundColor)

    var body: some View {
        ZStack {
            switch style {
            case .classic, .bars: bars
            case .headphones: headphones
            case .nest: nest
            case .smile: smile
            case .raccoon: raccoon
            case .ghost: ghost
            case .owl: owl
            case .bunny: bunny
            case .yeti: yeti
            case .hippo: hippo
            }
        }
        .frame(width: 100 * unit, height: 100 * unit)
    }

    /// What reacts to the voice: the recording color while recording, the
    /// done color once the text is in, the ink otherwise.
    var accent: Color {
        switch glyph {
        case .recording: theme.recording
        case .done: theme.done
        default: .primary
        }
    }

    // MARK: Voice bars

    private var bars: some View {
        ZStack {
            ZStack {
                UnitShape(OvoGeometry.egg).fill(shell)
                UnitShape(OvoGeometry.egg).stroke(shell, style: pen(6))
                Rectangle().fill(meter).mask { strips }.opacity(pose.ink)
                if theme.festive { SantaHat(unit: unit, top: 16) }
                if glyph == .done {
                    UnitShape(EggGeometry.barsCheck).stroke(shell, style: pen(8)).opacity(pose.closed)
                }
            }
            .carried(pose, unit)
            badge(88, 20)
        }
    }

    private var meter: AnyShapeStyle {
        switch glyph {
        case .recording: AnyShapeStyle(LinearGradient(colors: theme.spectrum, startPoint: UnitPoint(x: 0.18, y: 0.5),
                                                      endPoint: UnitPoint(x: 0.82, y: 0.5)))
        case .done: AnyShapeStyle(theme.done)
        default: AnyShapeStyle(.primary)
        }
    }

    private var strips: some View {
        ZStack {
            ForEach(0..<5, id: \.self) { index in
                UnitShape(OvoGeometry.egg).fill(.black)
                    .clipShape(UnitShape(EggGeometry.strip(index, closed: pose.closed)))
                    .scaleEffect(x: 1, y: pose.strips[index], anchor: UnitPoint(x: 0.5, y: 0.58))
                    .opacity(pose.stripOpacity[index])
            }
        }
    }

    // MARK: Headphones

    private var headphones: some View {
        ZStack {
            ZStack {
                UnitShape(OvoGeometry.egg).fill(shell)
                UnitShape(OvoGeometry.egg).stroke(.primary, style: pen(7))
                ForEach(0..<2, id: \.self) { side in
                    Capsule().fill(accent).frame(width: 13 * unit, height: 30 * unit)
                        .scaleEffect(x: pose.cups[side].width, y: pose.cups[side].height)
                        .opacity(pose.cupOpacity)
                        .position(at(side == 0 ? 14 : 86, 64))
                }
                switch glyph {
                case .working:
                    ForEach([43.0, 61.0], id: \.self) { x in
                        Ellipse().fill(.primary).frame(width: 7.2 * unit, height: 8.8 * unit * pose.eyeOpen).position(at(x, 56.5))
                    }
                case .done: UnitShape(EggGeometry.eyes(x: [35, 53], y: 61, width: 12, rise: -8)).stroke(.primary, style: pen(5))
                case .symbol: UnitShape(EggGeometry.dashes(x: [36, 54], y: 60, width: 10)).stroke(.primary, style: pen(5))
                default: UnitShape(EggGeometry.eyes(x: [35, 53], y: 58, width: 12, rise: 8)).stroke(.primary, style: pen(5))
                }
                if theme.festive { SantaHat(unit: unit, top: 15) }
            }
            .carried(pose, unit)
            corner
        }
        .opacity(pose.ink)
    }

    // MARK: Nest

    private var nest: some View {
        ZStack {
            UnitShape(EggGeometry.circle(42)).fill(shell)
            ZStack {
                UnitShape(EggGeometry.nestEgg).fill(.primary)
                switch glyph {
                case .done: UnitShape(EggGeometry.eyes(x: [33, 54], y: 56, width: 13, rise: -8)).stroke(shell, style: pen(5))
                case .symbol: UnitShape(EggGeometry.dashes(x: [34, 55], y: 53, width: 11)).stroke(shell, style: pen(4.5))
                default:
                    ForEach([39.5, 60.5], id: \.self) { x in
                        Ellipse().fill(shell)
                            .frame(width: 11.2 * unit, height: (glyph == .recording ? 16.4 : 14.4) * unit * pose.eyeOpen)
                            .position(at(x + pose.glance, 53))
                    }
                }
                if theme.festive { SantaHat(unit: unit, top: 28, width: 26) }
            }
            .rotationEffect(.degrees(pose.tilt), anchor: UnitPoint(x: 0.5, y: 0.92))
            .offset(y: pose.sink * unit)
            .clipShape(UnitShape(EggGeometry.circle(45)))
            .opacity(pose.ink)
            UnitShape(EggGeometry.circle(40)).stroke(accent, lineWidth: 11 * unit).opacity(pose.ring)
            if let arc = pose.arc {
                UnitShape(EggGeometry.circle(40)).trim(from: 0, to: 0.22).stroke(accent, style: pen(11))
                    .rotationEffect(.degrees(arc * 360))
            }
            badge(50, 36)
        }
    }

    // MARK: Smiling egg

    private var smile: some View {
        ZStack {
            ZStack {
                UnitShape(OvoGeometry.egg).fill(shell)
                UnitShape(OvoGeometry.egg).fill(theme.recording).opacity(pose.blush * theme.wash)
                UnitShape(OvoGeometry.egg).stroke(.primary, style: pen(7.5))
                switch glyph {
                case .recording:
                    let mouth = EggGeometry.openMouth(drop: pose.mouth)
                    UnitShape(mouth).fill(accent)
                    UnitShape(mouth).stroke(accent, style: pen(5))
                case .working: UnitShape(EggGeometry.hum(phase: pose.hum)).stroke(accent, style: pen(5.5))
                case .done: UnitShape(OvoGeometry.curve(CGPoint(x: 36, y: 59), CGPoint(x: 50, y: 78), CGPoint(x: 64, y: 59)))
                    .stroke(accent, style: pen(7))
                case .symbol: UnitShape(EggGeometry.dashes(x: [41], y: 66, width: 18)).stroke(accent, style: pen(6.5))
                default: UnitShape(OvoGeometry.curve(CGPoint(x: 39, y: 61), CGPoint(x: 50, y: 74), CGPoint(x: 61, y: 61)))
                    .stroke(accent, style: pen(6.5))
                }
                if theme.festive { SantaHat(unit: unit, top: 14) }
            }
            .carried(pose, unit)
            corner
        }
        .opacity(pose.ink)
    }

    // MARK: Shared

    /// The check once the text is in, or the badge, at the top right.
    @ViewBuilder var corner: some View {
        if glyph == .done {
            UnitShape(EggGeometry.cornerCheck).stroke(theme.done, style: pen(6))
        }
        badge(86, 22)
    }

    @ViewBuilder func badge(_ x: CGFloat, _ y: CGFloat) -> some View {
        if let badge = pose.badge {
            Image(systemName: badge).font(.system(size: 20 * unit, weight: .bold)).foregroundStyle(.secondary).position(at(x, y))
        }
    }

    func pen(_ width: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: width * unit, lineCap: .round, lineJoin: .round)
    }

    func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * unit, y: y * unit) }
}

extension View {
    /// Leans, squashes and lifts an egg about its base as `pose` says.
    func carried(_ pose: EggPose, _ unit: CGFloat) -> some View {
        let base = UnitPoint(x: 0.5, y: 0.92)
        return scaleEffect(x: pose.stretch.width, y: pose.stretch.height, anchor: base)
            .rotationEffect(.degrees(pose.tilt), anchor: base)
            .offset(y: -pose.lift * unit)
    }
}

/// The new styles' paths, in Ovo's 100-unit square.
enum EggGeometry {
    /// One of the five voice-bar strips, with gaps that close as `closed` reaches 1.
    static func strip(_ index: Int, closed: Double) -> Path {
        let gap = 4.4 * (1 - closed), width = (64 - 4 * gap) / 5
        // Once closed, the strips overlap a little so no hairline shows between them.
        let pad = closed >= 1 ? 0.2 : 0
        return Path(CGRect(x: 18 + Double(index) * (width + gap) - pad, y: 10, width: width + 2 * pad, height: 86))
    }

    static func circle(_ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: 50 - radius, y: 50 - radius, width: 2 * radius, height: 2 * radius))
    }

    /// The nest's filled egg, reaching below the ring so it can rise into it.
    static let nestEgg: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 50, y: 25))
        path.addCurve(to: CGPoint(x: 78, y: 75), control1: CGPoint(x: 65.6, y: 25), control2: CGPoint(x: 78, y: 56))
        path.addLine(to: CGPoint(x: 78, y: 130))
        path.addLine(to: CGPoint(x: 22, y: 130))
        path.addLine(to: CGPoint(x: 22, y: 75))
        path.addCurve(to: CGPoint(x: 50, y: 25), control1: CGPoint(x: 22, y: 56), control2: CGPoint(x: 34.4, y: 25))
        path.closeSubpath()
        return path
    }()

    /// Arcs starting at each `x`: closed eyes for a positive `rise`, smiling ones for a negative one.
    static func eyes(x: [CGFloat], y: CGFloat, width: CGFloat, rise: CGFloat) -> Path {
        x.reduce(Path()) {
            $0 + OvoGeometry.curve(CGPoint(x: $1, y: y), CGPoint(x: $1 + width / 2, y: y + rise), CGPoint(x: $1 + width, y: y))
        }
    }

    static func dashes(x: [CGFloat], y: CGFloat, width: CGFloat) -> Path {
        x.reduce(into: Path()) { path, start in
            path.move(to: CGPoint(x: start, y: y))
            path.addLine(to: CGPoint(x: start + width, y: y))
        }
    }

    static func line(_ points: [(Double, Double)]) -> Path {
        var path = Path()
        path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        return path
    }

    static let barsCheck = line([(37, 59), (46, 68), (63, 49)])
    static let cornerCheck = line([(78, 20), (84, 26), (95, 14)])

    static func openMouth(drop: Double) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 39, y: 61))
        path.addLine(to: CGPoint(x: 61, y: 61))
        path.addQuadCurve(to: CGPoint(x: 39, y: 61), control: CGPoint(x: 50, y: 61 + 2 * drop))
        path.closeSubpath()
        return path
    }

    /// Two periods of a wave across the mouth, shifted by `phase`.
    static func hum(phase: Double) -> Path {
        line(stride(from: 39.0, through: 61, by: 2).map { ($0, 65 + 3 * sin(($0 - 39) / 22 * 4 * .pi - phase)) })
    }
}
