import SwiftUI

/// The mascots beyond the eggs: a raccoon, a ghost, an owl, a bunny, a yeti
/// and a hippo, each with ears or a face made for an app named "I heard". They share the eggs'
/// `EggPose`, opaque shell and colors: whatever listens takes the recording
/// color and perks up with the voice (under Reduce Motion it only brightens),
/// and each shows the check or badge in the corner when it is done.
extension EggDrawing {
    // MARK: Raccoon

    var raccoon: some View {
        ZStack {
            ZStack {
                ForEach([29.0, 71.0], id: \.self) { x in
                    ZStack {
                        UnitShape(MascotGeometry.circle(x, 31, 11)).fill(shell)
                        UnitShape(MascotGeometry.circle(x, 31, 11)).stroke(.primary, style: pen(5))
                        UnitShape(MascotGeometry.circle(x, 31, 5.5)).fill(accent).opacity(pose.cupOpacity)
                    }
                    .scaleEffect(1 + 0.25 * pose.perk, anchor: UnitPoint(x: x / 100, y: 0.4))
                }
                UnitShape(Path(ellipseIn: CGRect(x: 18, y: 28, width: 64, height: 58))).fill(shell)
                UnitShape(Path(ellipseIn: CGRect(x: 18, y: 28, width: 64, height: 58))).stroke(.primary, style: pen(5))
                // The mask, with the eyes in the shell color inside it.
                UnitShape(Path(roundedRect: CGRect(x: 23, y: 45, width: 54, height: 18), cornerRadius: 9)).fill(.primary)
                switch glyph {
                case .done: UnitShape(EggGeometry.eyes(x: [34, 56], y: 56, width: 10, rise: -6)).stroke(shell, style: pen(3.5))
                case .symbol: UnitShape(EggGeometry.dashes(x: [35, 57], y: 54, width: 8)).stroke(shell, style: pen(3.5))
                default:
                    ForEach([39.0, 61.0], id: \.self) { x in
                        Ellipse().fill(shell)
                            .frame(width: 7 * unit, height: (glyph == .recording ? 9.5 : 8) * unit * pose.eyeOpen)
                            .position(at(x + pose.glance * 0.6, 54))
                    }
                }
                Ellipse().fill(.primary).frame(width: 9 * unit, height: 6 * unit).position(at(50, 69))
                mouth(y: 76)
                if theme.festive { SantaHat(unit: unit, top: 30, width: 30) }
            }
            .carried(pose, unit)
            corner
        }
        .opacity(pose.ink)
    }

    // MARK: Ghost

    var ghost: some View {
        ZStack {
            ZStack {
                UnitShape(MascotGeometry.ghost).fill(shell)
                UnitShape(MascotGeometry.ghost).stroke(.primary, style: pen(5))
                ForEach([32.0, 68.0], id: \.self) { x in
                    Ellipse().fill(theme.recording).frame(width: 9 * unit, height: 5 * unit).position(at(x, 61))
                        .opacity(pose.blush * 2 * theme.wash)
                }
                switch glyph {
                case .done: UnitShape(EggGeometry.eyes(x: [36, 54], y: 52, width: 10, rise: -7)).stroke(.primary, style: pen(4.5))
                case .symbol: UnitShape(EggGeometry.dashes(x: [36, 55], y: 50, width: 9)).stroke(.primary, style: pen(4.5))
                default:
                    let look = glyph == .working ? 1.0 : 0
                    ForEach([41.0, 59.0], id: \.self) { x in
                        Ellipse().fill(.primary)
                            .frame(width: 8 * unit, height: (glyph == .recording ? 12.5 : 11) * unit * pose.eyeOpen)
                            .position(at(x + 2 * look, 49 - 3 * look))
                    }
                }
                // It says "ooh" while it listens.
                switch glyph {
                case .recording:
                    Ellipse().fill(accent).opacity(pose.cupOpacity)
                        .frame(width: (6 + 5 * pose.perk) * unit, height: (6 + 9 * pose.perk) * unit).position(at(50, 67))
                case .done: UnitShape(OvoGeometry.curve(CGPoint(x: 44, y: 64), CGPoint(x: 50, y: 71), CGPoint(x: 56, y: 64)))
                    .stroke(.primary, style: pen(4))
                case .symbol: UnitShape(EggGeometry.dashes(x: [46], y: 66, width: 8)).stroke(.primary, style: pen(4))
                default: Circle().fill(.primary).frame(width: 4.5 * unit, height: 4.5 * unit).position(at(50, 66))
                }
                if theme.festive { SantaHat(unit: unit, top: 18) }
            }
            .offset(y: pose.bob * unit)
            .carried(pose, unit)
            corner
        }
        .opacity(pose.ink)
    }

    // MARK: Owl

    var owl: some View {
        ZStack {
            ZStack {
                ZStack {
                    UnitShape(MascotGeometry.tufts).fill(accent).opacity(pose.cupOpacity)
                    UnitShape(MascotGeometry.tufts).stroke(.primary, style: pen(3.5))
                }
                .offset(y: -4 * pose.perk * unit)
                UnitShape(OvoGeometry.egg).fill(shell)
                UnitShape(OvoGeometry.egg).stroke(.primary, style: pen(5))
                ForEach([38.0, 62.0], id: \.self) { x in
                    UnitShape(MascotGeometry.circle(x, 47, 11)).stroke(.primary, style: pen(3.5))
                }
                switch glyph {
                case .done: UnitShape(EggGeometry.eyes(x: [32, 56], y: 50, width: 12, rise: -8)).stroke(.primary, style: pen(4))
                case .symbol: UnitShape(EggGeometry.dashes(x: [33, 57], y: 47, width: 10)).stroke(.primary, style: pen(4))
                default:
                    let size = (glyph == .recording ? 12.0 : 10) * unit
                    ForEach([38.0, 62.0], id: \.self) { x in
                        Ellipse().fill(.primary).frame(width: size, height: size * pose.eyeOpen)
                            .position(at(x + pose.glance * 0.7, 47))
                    }
                }
                UnitShape(MascotGeometry.beak).fill(.primary)
                // Three feathers on its chest.
                UnitShape(EggGeometry.eyes(x: [38, 46, 54], y: 74, width: 8, rise: 4)).stroke(.primary.opacity(0.5), style: pen(2.5))
                if theme.festive { SantaHat(unit: unit, top: 16, width: 30) }
            }
            .carried(pose, unit)
            corner
        }
        .opacity(pose.ink)
    }

    // MARK: Bunny

    var bunny: some View {
        // Its ears stand straighter with the voice and flop while it works.
        let lean = 12 - 9 * pose.perk
        let flop = 60 * pose.swing
        return ZStack {
            ZStack {
                ForEach([(39.0, -1.0), (61.0, 1.0)], id: \.0) { x, side in
                    ZStack {
                        UnitShape(MascotGeometry.ear(x)).fill(shell)
                        UnitShape(MascotGeometry.ear(x)).stroke(.primary, style: pen(4.5))
                        UnitShape(Path(roundedRect: CGRect(x: x - 3, y: 16, width: 6, height: 28), cornerRadius: 3))
                            .fill(accent).opacity(pose.cupOpacity * (glyph == .recording || glyph == .done ? 1 : 0.35))
                    }
                    .scaleEffect(x: 1, y: 1 + 0.12 * pose.perk, anchor: UnitPoint(x: x / 100, y: 0.5))
                    .rotationEffect(.degrees(side * lean - flop), anchor: UnitPoint(x: x / 100, y: 0.5))
                }
                UnitShape(MascotGeometry.circle(50, 64, 26)).fill(shell)
                UnitShape(MascotGeometry.circle(50, 64, 26)).stroke(.primary, style: pen(5))
                ForEach([35.0, 65.0], id: \.self) { x in
                    Ellipse().fill(theme.recording).frame(width: 8 * unit, height: 5 * unit).position(at(x, 71))
                        .opacity(pose.blush * 2 * theme.wash)
                }
                switch glyph {
                case .done: UnitShape(EggGeometry.eyes(x: [37, 55], y: 63, width: 8, rise: -6)).stroke(.primary, style: pen(4))
                case .symbol: UnitShape(EggGeometry.dashes(x: [37, 56], y: 62, width: 7)).stroke(.primary, style: pen(4))
                default:
                    ForEach([41.0, 59.0], id: \.self) { x in
                        Ellipse().fill(.primary)
                            .frame(width: 6 * unit, height: (glyph == .recording ? 9 : 7.5) * unit * pose.eyeOpen)
                            .position(at(x + pose.glance * 0.5, 61))
                    }
                }
                Ellipse().fill(accent).frame(width: 7 * unit, height: 4.5 * unit).position(at(50, 70))
                UnitShape(EggGeometry.eyes(x: [44, 50], y: 74, width: 6, rise: 4)).stroke(.primary, style: pen(2.5))
                if theme.festive { SantaHat(unit: unit, top: 40, width: 26) }
            }
            .carried(pose, unit)
            corner
        }
        .opacity(pose.ink)
    }

    // MARK: Yeti

    var yeti: some View {
        ZStack {
            ZStack {
                ForEach([15.0, 85.0], id: \.self) { x in
                    ZStack {
                        UnitShape(MascotGeometry.circle(x, 52, 8)).fill(shell)
                        UnitShape(MascotGeometry.circle(x, 52, 8)).stroke(.primary, style: pen(4))
                        UnitShape(MascotGeometry.circle(x, 52, 3.5)).fill(accent).opacity(pose.cupOpacity)
                    }
                    .scaleEffect(1 + 0.3 * pose.perk, anchor: UnitPoint(x: x < 50 ? 0.24 : 0.76, y: 0.52))
                }
                UnitShape(MascotGeometry.shaggy).fill(shell)
                UnitShape(MascotGeometry.shaggy).stroke(.primary, style: pen(4.5))
                UnitShape(Path(roundedRect: CGRect(x: 31, y: 42, width: 38, height: 36), cornerRadius: 17)).fill(.primary.opacity(0.13))
                ForEach([32.0, 68.0], id: \.self) { x in
                    Ellipse().fill(theme.recording).frame(width: 7 * unit, height: 4.5 * unit).position(at(x, 66))
                        .opacity(pose.blush * 2 * theme.wash)
                }
                switch glyph {
                case .done: UnitShape(EggGeometry.eyes(x: [37, 55], y: 56, width: 8, rise: -6)).stroke(.primary, style: pen(4))
                case .symbol: UnitShape(EggGeometry.dashes(x: [38, 55], y: 55, width: 7)).stroke(.primary, style: pen(4))
                default:
                    ForEach([42.0, 58.0], id: \.self) { x in
                        Ellipse().fill(.primary)
                            .frame(width: 6 * unit, height: (glyph == .recording ? 8.5 : 7) * unit * pose.eyeOpen)
                            .position(at(x + pose.glance * 0.5, 54))
                    }
                }
                Ellipse().fill(.primary).frame(width: 7 * unit, height: 4.5 * unit).position(at(50, 63))
                mouth(y: 71)
                if theme.festive { SantaHat(unit: unit, top: 22, width: 32) }
            }
            .carried(pose, unit)
            corner
        }
        .opacity(pose.ink)
    }

    // MARK: Hippo

    var hippo: some View {
        let wiggle = 90 * pose.swing
        return ZStack {
            ZStack {
                ForEach([(31.0, -1.0), (69.0, 1.0)], id: \.0) { x, side in
                    ZStack {
                        UnitShape(MascotGeometry.circle(x, 25, 7)).fill(shell)
                        UnitShape(MascotGeometry.circle(x, 25, 7)).stroke(.primary, style: pen(4))
                        UnitShape(MascotGeometry.circle(x, 25, 3)).fill(accent).opacity(pose.cupOpacity)
                    }
                    .scaleEffect(1 + 0.3 * pose.perk, anchor: UnitPoint(x: x / 100, y: 0.3))
                    .rotationEffect(.degrees(side * wiggle), anchor: UnitPoint(x: x / 100, y: 0.3))
                }
                UnitShape(Path(ellipseIn: CGRect(x: 24, y: 22, width: 52, height: 44))).fill(shell)
                UnitShape(Path(ellipseIn: CGRect(x: 24, y: 22, width: 52, height: 44))).stroke(.primary, style: pen(4.5))
                switch glyph {
                case .done: UnitShape(EggGeometry.eyes(x: [35, 57], y: 41, width: 8, rise: -6)).stroke(.primary, style: pen(4))
                case .symbol: UnitShape(EggGeometry.dashes(x: [36, 57], y: 40, width: 7)).stroke(.primary, style: pen(4))
                default:
                    ForEach([39.0, 61.0], id: \.self) { x in
                        Ellipse().fill(.primary)
                            .frame(width: 6 * unit, height: (glyph == .recording ? 8.5 : 7) * unit * pose.eyeOpen)
                            .position(at(x + pose.glance * 0.5, 39))
                    }
                }
                // The muzzle, which opens with the voice.
                UnitShape(Path(ellipseIn: CGRect(x: 15, y: 50, width: 70, height: 40))).fill(shell)
                UnitShape(Path(ellipseIn: CGRect(x: 15, y: 50, width: 70, height: 40))).stroke(.primary, style: pen(4.5))
                ForEach([39.0, 61.0], id: \.self) { x in
                    Ellipse().fill(.primary).frame(width: 5 * unit, height: 6.5 * unit).position(at(x, 61))
                }
                ForEach([24.0, 76.0], id: \.self) { x in
                    Ellipse().fill(theme.recording).frame(width: 7 * unit, height: 4.5 * unit).position(at(x, 66))
                        .opacity(pose.blush * 2 * theme.wash)
                }
                switch glyph {
                case .recording:
                    UnitShape(EggGeometry.openMouth(drop: 2 + 4 * pose.perk).offsetBy(dx: 0, dy: 13)).fill(accent)
                        .opacity(pose.cupOpacity)
                case .done: UnitShape(OvoGeometry.curve(CGPoint(x: 36, y: 74), CGPoint(x: 50, y: 84), CGPoint(x: 64, y: 74)))
                    .stroke(.primary, style: pen(4))
                case .symbol: UnitShape(EggGeometry.dashes(x: [42], y: 77, width: 16)).stroke(.primary, style: pen(4))
                default: UnitShape(EggGeometry.dashes(x: [40], y: 76, width: 20)).stroke(.primary, style: pen(3.5))
                }
                if theme.festive { SantaHat(unit: unit, top: 24, width: 30) }
            }
            .carried(pose, unit)
            corner
        }
        .opacity(pose.ink)
    }

    /// A small open mouth with the voice, or a smile once the text is in.
    @ViewBuilder private func mouth(y: CGFloat) -> some View {
        switch glyph {
        case .recording:
            Ellipse().fill(accent).opacity(pose.cupOpacity)
                .frame(width: (6 + 4 * pose.perk) * unit, height: (3 + 6 * pose.perk) * unit).position(at(50, y))
        case .done:
            UnitShape(OvoGeometry.curve(CGPoint(x: 43, y: y - 2), CGPoint(x: 50, y: y + 4), CGPoint(x: 57, y: y - 2)))
                .stroke(.primary, style: pen(3.5))
        default: EmptyView()
        }
    }
}

/// The Holiday scheme's Santa hat, on a head whose top is at (`x`, `top`) in
/// the 100-unit square, tipped toward the right.
struct SantaHat: View {
    let unit: CGFloat
    var x: CGFloat = 50
    var top: CGFloat
    var width: CGFloat = 36

    private var cone: Path {
        let w = width
        var path = Path()
        path.move(to: CGPoint(x: x - w * 0.42, y: top + 1))
        path.addCurve(to: CGPoint(x: x + w * 0.55, y: top - w * 0.3),
                      control1: CGPoint(x: x - w * 0.3, y: top - w * 0.5), control2: CGPoint(x: x + w * 0.25, y: top - w * 0.55))
        path.addQuadCurve(to: CGPoint(x: x + w * 0.42, y: top + 1), control: CGPoint(x: x + w * 0.4, y: top - w * 0.12))
        path.closeSubpath()
        return path
    }

    var body: some View {
        let line = StrokeStyle(lineWidth: 2.5 * unit, lineCap: .round, lineJoin: .round)
        let brim = Path(roundedRect: CGRect(x: x - width / 2, y: top - 3, width: width, height: 8), cornerRadius: 4)
        let pom = MascotGeometry.circle(x + width * 0.55, top - width * 0.3, 4.5)
        ZStack {
            UnitShape(cone).fill(Color.red)
            UnitShape(cone).stroke(.primary, style: line)
            UnitShape(brim).fill(Color.white)
            UnitShape(brim).stroke(.primary, style: line)
            UnitShape(pom).fill(Color.white)
            UnitShape(pom).stroke(.primary, style: line)
        }
    }
}

/// The mascots' paths, in the 100-unit square.
enum MascotGeometry {
    static func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
    }

    /// A dome with three scallops along its hem.
    static let ghost: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 24, y: 84))
        path.addLine(to: CGPoint(x: 24, y: 46))
        path.addCurve(to: CGPoint(x: 50, y: 16), control1: CGPoint(x: 24, y: 28), control2: CGPoint(x: 36, y: 16))
        path.addCurve(to: CGPoint(x: 76, y: 46), control1: CGPoint(x: 64, y: 16), control2: CGPoint(x: 76, y: 28))
        path.addLine(to: CGPoint(x: 76, y: 84))
        let width: CGFloat = 52 / 3
        for index in 1...3 {
            let end = 76 - width * CGFloat(index)
            path.addQuadCurve(to: CGPoint(x: end, y: 84), control: CGPoint(x: end + width / 2, y: 95))
        }
        path.closeSubpath()
        return path
    }()

    static let tufts: Path = {
        var path = Path()
        path.addLines([CGPoint(x: 25, y: 36), CGPoint(x: 23, y: 9), CGPoint(x: 43, y: 22)])
        path.closeSubpath()
        path.move(to: CGPoint(x: 75, y: 36))
        path.addLines([CGPoint(x: 75, y: 36), CGPoint(x: 77, y: 9), CGPoint(x: 57, y: 22)])
        path.closeSubpath()
        return path
    }()

    static let beak: Path = {
        var path = Path()
        path.addLines([CGPoint(x: 45, y: 57), CGPoint(x: 55, y: 57), CGPoint(x: 50, y: 66)])
        path.closeSubpath()
        return path
    }()

    /// A shaggy round head: a circle fringed with tufts of fur.
    static let shaggy: Path = {
        let (center, radius, tufts) = (CGPoint(x: 50, y: 58), 32.0, 14)
        func point(_ angle: Double, _ r: Double) -> CGPoint {
            CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle))
        }
        var path = Path()
        path.move(to: point(0, radius))
        for index in 0..<tufts {
            let step = 2 * Double.pi / Double(tufts)
            path.addQuadCurve(to: point(step * Double(index + 1), radius), control: point(step * (Double(index) + 0.5), radius + 7))
        }
        path.closeSubpath()
        return path
    }()

    /// A bunny ear standing on (`x`, 50).
    static func ear(_ x: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: x - 7, y: 10, width: 14, height: 42), cornerRadius: 7)
    }
}
