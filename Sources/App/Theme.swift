import AppKit
import SwiftUI

/// The colors one `AppTheme` paints the whole app with: the panel, Settings,
/// setup, the transcripts browser, the indicators and the menu bar ring.
/// Backgrounds, text and materials stay the system's, so every theme keeps
/// light and dark mode, Increase Contrast, Reduce Transparency and Liquid
/// Glass. Every color is a system color, or ouvi's iris.
struct Theme: Equatable {
    /// Primary buttons.
    var accent: Color
    /// Switches, segmented controls and pickers, whose labels macOS draws in
    /// white: deeper than the accent where white would be faint on it.
    var controls: Color
    /// The voice: the meter, the logo mark, the idle ribbon and setup's icons.
    var spectrum: [Color]
    /// Recording: the listening dot, and the filled ring in the menu bar, pill and orb.
    var recording: Color
    /// The menu bar ring's recording fill; nil draws it in the menu bar's own ink.
    var recordingRing: NSColor?
    /// The text is in: the pill's and orb's check, and Ovo's.
    var done: Color
    /// How strongly the recording color washes a surface, such as Ovo's
    /// cheeks or the smiling egg's blush: softer where it is the ink itself.
    var wash = 1.0
    /// A primary button's label, dark where white would be faint on the accent.
    var label = Color.white
    /// Warnings: the system orange, or red where orange is the theme's own color.
    var warning = Color.orange
    /// The Holiday scheme: every mascot wears a Santa hat.
    var festive = false

    init(_ theme: AppTheme) {
        switch theme {
        case .classic:
            accent = Color(red: 0.32, green: 0.28, blue: 0.86)
            controls = accent
            spectrum = [.cyan, .blue, accent, .purple, .pink]
            (recording, recordingRing, done) = (.red, .systemRed, .green)
        case .monochrome:
            // Gray, not the label color, so a prominent button keeps its white
            // label in dark mode too.
            accent = .gray
            controls = accent
            spectrum = [.primary, .primary]
            (recording, recordingRing, done) = (.primary, nil, .primary)
            wash = 0.35
        case .system:
            accent = .accentColor
            controls = accent
            spectrum = [.accentColor, .accentColor]
            (recording, recordingRing, done) = (.red, .systemRed, .green)
        case .lagoon:
            accent = .teal
            spectrum = [.mint, .teal, .blue]
            (recording, recordingRing, done) = (.teal, .systemTeal, .teal)
            label = .black
            controls = Color.teal.mix(with: .black, by: 0.35)
        case .yolk:
            accent = .orange
            spectrum = [.yellow, .orange]
            (recording, recordingRing, done) = (.orange, .systemOrange, .orange)
            label = .black
            controls = Color.orange.mix(with: .black, by: 0.4)
            warning = .red
        case .holiday:
            // A deeper red than the system's, so the white label reads on it.
            accent = Color.red.mix(with: .black, by: 0.22)
            controls = accent
            spectrum = [.red, .yellow, .green]
            (recording, recordingRing, done) = (.red, .systemRed, .green)
            festive = true
        }
    }

    var voice: LinearGradient { LinearGradient(colors: spectrum, startPoint: .leading, endPoint: .trailing) }
}

extension StoredSettings {
    var appTheme: AppTheme { AppTheme(rawValue: theme) ?? .classic }
}

extension EnvironmentValues {
    @Entry var theme = Theme(.classic)
}

extension View {
    /// Paints this view and everything in it with `theme`.
    func themed(_ theme: AppTheme) -> some View {
        let colors = Theme(theme)
        return environment(\.theme, colors).tint(colors.controls)
    }
}
