import SwiftUI

/// Where each part of Ovo is for one moment: what the stage, the newest voice
/// level and the clock make of it. Lengths are in Ovo's 100-unit square.
/// Under Reduce Motion nothing moves, turns or scales: the voice shows only in
/// the cheeks' and sound lines' opacity, and each stage holds one still pose.
struct OvoPose: Equatable {
    /// Degrees about the egg's base; positive leans toward the sound lines.
    var tilt: Double = 0
    var stretch = CGSize(width: 1, height: 1)
    /// Upward, for the hop once the text is in.
    var lift: Double = 0
    /// 1 open, near 0 mid-blink; `closed` draws them as lines.
    var eyeOpen: Double = 1
    var eyesClosed = false
    var eyesWide = false
    /// 0 looks ahead, 1 up and to the side, thinking.
    var look: Double = 0
    var happy = false
    var mouth: Double = 2.2
    var cheeks: Double = 0
    var hearing: Double = 0
    /// How far the crack has run across the shell, 0...1.
    var crack: Double = 0
    var lidOpen = false
    var dimmed = false
    /// An SF Symbol beside the egg, for an ending that is not a paste.
    var badge: String?

    /// `elapsed`: seconds since the stage's glyph last changed.
    init(glyph: IndicatorContent.Glyph, level: Float, time: TimeInterval, elapsed: TimeInterval, reduceMotion: Bool) {
        let level = Double(level.isFinite ? min(max(level, 0), 1) : 0)
        let moving = !reduceMotion
        switch glyph {
        case .starting:
            dimmed = true
            if moving { breathe(time) }
        case .recording:
            eyesWide = true
            cheeks = 0.35 + 0.65 * level
            hearing = min(1, level * 1.3)
            if moving {
                tilt = 4 + 7 * level
                stretch = CGSize(width: 1 + 0.07 * level, height: 1 - 0.06 * level)
                mouth = 2.2 + 3.2 * level
            } else {
                mouth = 3.2
            }
        case .working:
            look = 1
            mouth = 1.6
            crack = moving ? min(1, max(0, elapsed) / 1.4) : 1
            if moving { tilt = 8 * sin(time * 10) }
        case .done:
            crack = 1
            lidOpen = true
            happy = true
            if moving { lift = 7 * sin(.pi * min(1, max(0, elapsed) / 0.4)) }
        case .symbol(let name):
            eyesClosed = true
            mouth = 1.6
            badge = name
        }
        if moving, !happy, !eyesClosed, time.truncatingRemainder(dividingBy: 4.3) < 0.13 { eyeOpen = 0.12 }
    }

    private mutating func breathe(_ time: TimeInterval) {
        let scale = 1 + 0.02 * sin(time * 2.2)
        stretch = CGSize(width: scale, height: scale)
    }
}

/// Ovo, the egg that listens ("ovo" is egg, "ouvi" is I heard): an opt-in
/// indicator style, drawn as the chosen `OvoStyle` (see EggStyles.swift for
/// all but the classic egg described here). It leans toward the voice while recording, wobbles while
/// a crack runs across it as the provider works, and pops its top once the
/// text is in. Drawn in the system's ink and the theme's colors, so it follows Dark Mode.
struct OvoGlyph: View {
    let glyph: IndicatorContent.Glyph
    var levels: [Float] = []
    var style = OvoStyle.classic
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// When the glyph last changed, for the crack and the hop.
    @State private var since: (glyph: IndicatorContent.Glyph, date: Date)?

    var body: some View {
        let level = levels.last ?? 0
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let elapsed = since?.glyph == glyph ? timeline.date.timeIntervalSince(since?.date ?? timeline.date) : 0
            let time = timeline.date.timeIntervalSinceReferenceDate
            GeometryReader { proxy in
                let unit = min(proxy.size.width, proxy.size.height) / 100
                if style == .classic {
                    OvoDrawing(pose: OvoPose(glyph: glyph, level: level, time: time, elapsed: elapsed, reduceMotion: reduceMotion),
                               unit: unit)
                } else {
                    EggDrawing(style: style, glyph: glyph, unit: unit,
                               pose: EggPose(style: style, glyph: glyph, levels: levels, time: time, elapsed: elapsed,
                                             reduceMotion: reduceMotion))
                }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: level)
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: glyph)
        .onChange(of: glyph, initial: true) { since = (glyph, Date()) }
        .accessibilityHidden(true)
    }
}

extension OvoSize {
    /// The mascot's square, in points; an egg fills about four fifths of its height.
    var points: CGFloat {
        switch self {
        case .small: 40
        case .medium: 52
        case .large: 72
        }
    }
}

/// The egg's outline, its crack and the two halves it splits into, in a
/// 100-unit square.
enum OvoGeometry {
    static let crackPoints: [CGPoint] = [(18, 52), (26, 47), (34, 55), (42, 47), (50, 55), (58, 47), (66, 55), (74, 47), (82, 52)]
        .map { CGPoint(x: $0.0, y: $0.1) }

    static let egg: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 50, y: 14))
        path.addCurve(to: CGPoint(x: 82, y: 62), control1: CGPoint(x: 72, y: 14), control2: CGPoint(x: 82, y: 48))
        path.addCurve(to: CGPoint(x: 50, y: 92), control1: CGPoint(x: 82, y: 80), control2: CGPoint(x: 68, y: 92))
        path.addCurve(to: CGPoint(x: 18, y: 62), control1: CGPoint(x: 32, y: 92), control2: CGPoint(x: 18, y: 80))
        path.addCurve(to: CGPoint(x: 50, y: 14), control1: CGPoint(x: 18, y: 48), control2: CGPoint(x: 28, y: 14))
        path.closeSubpath()
        return path
    }()

    static let crack: Path = {
        var path = Path()
        path.addLines(crackPoints)
        return path
    }()

    /// Everything above the crack, or below it.
    static func side(top: Bool) -> Path {
        var path = Path()
        let edge: CGFloat = top ? 0 : 100
        path.addLines([CGPoint(x: 0, y: edge), CGPoint(x: 100, y: edge), CGPoint(x: 100, y: 52)] + crackPoints.reversed()
            + [CGPoint(x: 0, y: 52)])
        path.closeSubpath()
        return path
    }

    static let topSide = side(top: true), bottomSide = side(top: false)
    static let lid = egg.intersection(topSide), base = egg.intersection(bottomSide)

    static func curve(_ start: CGPoint, _ control: CGPoint, _ end: CGPoint) -> Path {
        var path = Path()
        path.move(to: start)
        path.addQuadCurve(to: end, control: control)
        return path
    }

    static let hearing: Path = curve(CGPoint(x: 89, y: 52), CGPoint(x: 94, y: 59), CGPoint(x: 89, y: 66))
        + curve(CGPoint(x: 95, y: 46), CGPoint(x: 103, y: 59), CGPoint(x: 95, y: 72))
    static let happyEyes: Path = curve(CGPoint(x: 37, y: 64), CGPoint(x: 41, y: 59), CGPoint(x: 45, y: 64))
        + curve(CGPoint(x: 55, y: 64), CGPoint(x: 59, y: 59), CGPoint(x: 63, y: 64))
    static let check: Path = {
        var path = Path()
        path.addLines([CGPoint(x: 42, y: 38), CGPoint(x: 48, y: 44), CGPoint(x: 59, y: 32)])
        return path
    }()
}

extension Path {
    static func + (lhs: Path, rhs: Path) -> Path {
        var path = lhs
        path.addPath(rhs)
        return path
    }
}

/// A path in Ovo's 100-unit square, scaled to its frame.
struct UnitShape: Shape {
    let path: Path
    init(_ path: Path) { self.path = path }

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 100
        return path.applying(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: rect.minX, ty: rect.minY))
    }
}

private struct OvoDrawing: View {
    let pose: OvoPose
    let unit: CGFloat
    @Environment(\.theme) private var theme

    private var line: StrokeStyle { StrokeStyle(lineWidth: 3.5 * unit, lineCap: .round, lineJoin: .round) }
    private let shell = Color(nsColor: .textBackgroundColor)
    /// The base of the egg, as a unit point, which it leans and squashes about.
    private let base = UnitPoint(x: 0.5, y: 0.92)

    var body: some View {
        ZStack {
            UnitShape(OvoGeometry.hearing).stroke(.primary, style: line).opacity(pose.hearing)
            UnitShape(OvoGeometry.check).stroke(theme.done, style: StrokeStyle(lineWidth: 6 * unit, lineCap: .round, lineJoin: .round))
                .scaleEffect(pose.lidOpen ? 1 : 0.2, anchor: UnitPoint(x: 0.5, y: 0.38))
                .opacity(pose.lidOpen ? 1 : 0)
            egg
                .scaleEffect(x: pose.stretch.width, y: pose.stretch.height, anchor: base)
                .rotationEffect(.degrees(pose.tilt), anchor: base)
                .offset(y: -pose.lift * unit)
            if let badge = pose.badge {
                Image(systemName: badge).font(.system(size: 20 * unit, weight: .bold)).foregroundStyle(.secondary)
                    .position(at(86, 24))
            }
        }
        .frame(width: 100 * unit, height: 100 * unit)
        .opacity(pose.dimmed ? 0.45 : 1)
    }

    private var egg: some View {
        ZStack {
            // One fill while the lid is on, so no seam shows where the halves meet.
            UnitShape(OvoGeometry.egg).fill(shell).opacity(pose.lidOpen ? 0 : 1)
            ZStack {
                UnitShape(OvoGeometry.lid).fill(shell)
                UnitShape(OvoGeometry.egg).stroke(.primary, style: line).clipShape(UnitShape(OvoGeometry.topSide))
                UnitShape(OvoGeometry.crack).stroke(.primary, style: line).opacity(pose.lidOpen ? 1 : 0)
                if theme.festive { SantaHat(unit: unit, top: 16) }
            }
            .rotationEffect(.degrees(pose.lidOpen ? -18 : 0), anchor: UnitPoint(x: 0.18, y: 0.52))
            .offset(x: pose.lidOpen ? -2 * unit : 0, y: pose.lidOpen ? -11 * unit : 0)
            UnitShape(OvoGeometry.base).fill(shell)
            UnitShape(OvoGeometry.egg).stroke(.primary, style: line).clipShape(UnitShape(OvoGeometry.bottomSide))
            UnitShape(OvoGeometry.crack).trim(from: 0, to: pose.crack).stroke(.primary, style: line)
                .opacity(pose.crack > 0 ? 1 : 0)
            ForEach([31.0, 69.0], id: \.self) { x in
                Ellipse().fill(theme.recording).frame(width: 10 * unit, height: 6 * unit).position(at(x, 71))
                    .opacity(pose.cheeks * theme.wash)
            }
            eyes
            Circle().fill(.primary).frame(width: 2 * pose.mouth * unit, height: 2 * pose.mouth * unit).position(at(50, 75))
        }
    }

    @ViewBuilder private var eyes: some View {
        if pose.happy {
            UnitShape(OvoGeometry.happyEyes).stroke(.primary, style: line)
        } else {
            ForEach([41.0, 59.0], id: \.self) { x in
                let center = at(x + 2 * pose.look, 63 - 2.5 * pose.look)
                if pose.eyesClosed {
                    Capsule().fill(.primary).frame(width: 8 * unit, height: 3 * unit).position(center)
                } else {
                    Ellipse().fill(.primary)
                        .frame(width: 6.4 * unit, height: (pose.eyesWide ? 8.8 : 7.2) * unit * pose.eyeOpen)
                        .position(center)
                }
            }
        }
    }

    private func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * unit, y: y * unit) }
}
