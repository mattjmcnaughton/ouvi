import SwiftUI

struct Brand: View {
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "waveform").foregroundStyle(theme.voice).accessibilityHidden(true)
            Text(Preferences.appName).tracking(-0.6)
        }.font(.system(size: 20, weight: .heavy, design: .rounded))
    }
}

/// Illustration for the idle state, deliberately distinct from the live meter.
/// It drifts slowly while on screen, and holds still with Reduce Motion.
struct SoundRibbon: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.theme) private var theme

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            // Both waves repeat every 10π of drift, so the wrap is seamless.
            strands(drift: reduceMotion ? 0
                    : (timeline.date.timeIntervalSinceReferenceDate * 0.35).truncatingRemainder(dividingBy: 10 * .pi))
        }
    }

    private func strands(drift: Double) -> some View {
        Canvas { context, size in
            let stroke = GraphicsContext.Shading.linearGradient(Gradient(colors: theme.spectrum),
                startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
            for strand in 0...32 {
                let phase = Double(strand) / 32
                var path = Path()
                for step in 0...240 {
                    let x = Double(step) / 240
                    let envelope = pow(sin(x * .pi), 2)
                    let wave = sin(x * 17 - phase * 3.8 - drift) * 0.65 + sin(x * 29 + phase * 2 + drift * 0.6) * 0.35
                    let point = CGPoint(x: size.width * x, y: size.height * (0.5 + envelope * wave * 0.5))
                    if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                context.opacity = strand.isMultiple(of: 32) ? 0.8 : 0.38
                context.stroke(path, with: stroke, lineWidth: 0.9)
            }
        }
        .mask(LinearGradient(colors: [.clear, .black, .black, .black, .black, .black, .clear],
                             startPoint: .leading, endPoint: .trailing))
    }
}

@MainActor
func action(_ title: String, icon: String? = nil, primary: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        HStack(spacing: 7) {
            if let icon { Image(systemName: icon).accessibilityHidden(true) }
            Text(title)
        }
        .font(.system(size: 14, weight: .semibold))
        .frame(maxWidth: .infinity, minHeight: 30)
        .contentShape(Capsule())
    }
    .controlSize(.large).ouviButton(primary: primary)
}

extension View {
    func ouviButton(primary: Bool = false) -> some View { modifier(OuviButton(primary: primary)) }
}

/// Liquid Glass where macOS has it, the system material before; a primary
/// button wears the theme's accent either way.
private struct OuviButton: ViewModifier {
    let primary: Bool
    @Environment(\.theme) private var theme

    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            // Prominent glass draws its label as light, so a dark label needs its own tinted glass.
            if primary, theme.label != .white { content.buttonStyle(TintedGlassButton()) }
            else if primary { content.buttonStyle(.glassProminent).tint(theme.accent) }
            else { content.buttonStyle(.glass).tint(nil) }
        } else { content.buttonStyle(MaterialButton(primary: primary)) }
        #else
        content.buttonStyle(MaterialButton(primary: primary))
        #endif
    }
}

#if compiler(>=6.2)
@available(macOS 26, *)
private struct TintedGlassButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(5)
            .foregroundStyle(theme.label)
            .contentShape(Capsule())
            .contentShape(.focusEffect, Capsule())
            .glassEffect(.regular.tint(theme.accent).interactive(), in: Capsule())
            .brightness(configuration.isPressed ? -0.08 : 0)
            .opacity(enabled ? 1 : 0.46)
    }
}
#endif

private struct MaterialButton: ButtonStyle {
    let primary: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.theme) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(5)
            .foregroundStyle(primary ? theme.label : Color.primary)
            .background {
                if primary { Capsule().fill(theme.accent.gradient) }
                else { Capsule().fill(.regularMaterial) }
            }
            .contentShape(Capsule())
            .contentShape(.focusEffect, Capsule())
            .overlay(Capsule().strokeBorder(.primary.opacity(0.12)))
            .brightness(configuration.isPressed ? -0.12 : 0)
            .opacity(enabled ? 1 : 0.46)
    }
}

/// The live meter: each bar is one capture chunk's loudness (0...1, oldest
/// first). Slots not yet filled stay dots until audio arrives.
struct LevelTrace: View {
    let levels: [Float]
    var height: CGFloat = 60
    @Environment(\.theme) private var theme

    var body: some View {
        let empty = max(Presentation.levelCount - levels.count, 0)
        theme.voice.frame(height: height).mask {
            HStack(spacing: 0) {
                ForEach(0..<Presentation.levelCount, id: \.self) { index in
                    let level = index < empty ? 0 : CGFloat(levels[index - empty])
                    Capsule().frame(width: 4, height: 4 + level * (height - 4))
                        .opacity(index < empty ? 0.25 : 1).frame(maxWidth: .infinity)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A shortcut drawn as keys, one cap per modifier and one for the key:
/// `⌃⌥Space` becomes ⌃ ⌥ Space.
struct Keycaps: View {
    let shortcut: String
    var large = false

    /// The caps for a `Shortcut.display` string: its modifiers, then its key.
    nonisolated static func caps(_ shortcut: String) -> [String] {
        let modifiers = shortcut.prefix { "⌃⌥⇧⌘".contains($0) }
        let key = String(shortcut.dropFirst(modifiers.count))
        return modifiers.map(String.init) + (key.isEmpty ? [] : [key])
    }

    var body: some View {
        HStack(spacing: large ? 6 : 3) {
            ForEach(Array(Self.caps(shortcut).enumerated()), id: \.offset) { _, key in
                Text(key).lineLimit(1).fixedSize()
                    .font(.system(size: large ? 17 : 12, weight: .medium, design: .rounded))
                    .padding(.horizontal, large ? 10 : 5)
                    .frame(minWidth: large ? 38 : 22, minHeight: large ? 36 : 21)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: large ? 9 : 5, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: large ? 9 : 5, style: .continuous)
                        .strokeBorder(.primary.opacity(0.16)))
            }
        }
        .accessibilityElement().accessibilityLabel(shortcut)
    }
}

func title(_ text: String) -> some View {
    Text(text).font(.system(size: 23, weight: .bold, design: .rounded)).accessibilityAddTraits(.isHeader)
}

func caption(_ text: String) -> some View {
    Text(text).font(.callout).lineSpacing(2).multilineTextAlignment(.center)
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
}
