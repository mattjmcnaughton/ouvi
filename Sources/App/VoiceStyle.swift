import SwiftUI

private let iris = Color(red: 0.32, green: 0.28, blue: 0.86)
private let spectrum: [Color] = [.cyan, .blue, iris, .purple, .pink]
let voiceGradient = LinearGradient(colors: spectrum, startPoint: .leading, endPoint: .trailing)

struct Brand: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "waveform").foregroundStyle(voiceGradient).accessibilityHidden(true)
            Text(Preferences.appName).tracking(-0.6)
        }.font(.system(size: 20, weight: .heavy, design: .rounded))
    }
}

/// Static illustration for the idle state, deliberately distinct from the live meter.
struct SoundRibbon: View {
    var body: some View {
        Canvas { context, size in
            let stroke = GraphicsContext.Shading.linearGradient(Gradient(colors: spectrum),
                startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
            for strand in 0...32 {
                let phase = Double(strand) / 32
                var path = Path()
                for step in 0...240 {
                    let x = Double(step) / 240
                    let envelope = pow(sin(x * .pi), 2)
                    let wave = sin(x * 17 - phase * 3.8) * 0.65 + sin(x * 29 + phase * 2) * 0.35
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
    @ViewBuilder func ouviButton(primary: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            if primary { buttonStyle(.glassProminent).tint(iris) }
            else { buttonStyle(.glass) }
        } else { buttonStyle(MaterialButton(primary: primary)) }
        #else
        buttonStyle(MaterialButton(primary: primary))
        #endif
    }
}

private struct MaterialButton: ButtonStyle {
    let primary: Bool
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(5)
            .foregroundStyle(primary ? Color.white : Color.primary)
            .background {
                if primary { Capsule().fill(iris.gradient) }
                else { Capsule().fill(.regularMaterial) }
            }
            .contentShape(Capsule())
            .contentShape(.focusEffect, Capsule())
            .overlay(Capsule().strokeBorder(.primary.opacity(0.12)))
            .brightness(configuration.isPressed ? -0.12 : 0)
            .opacity(enabled ? 1 : 0.46)
    }
}
