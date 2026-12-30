import LuthierCore
import SwiftUI

/// Colours of the page and everything around it.
struct Theme: Equatable {
    enum Name: String, CaseIterable, Identifiable {
        case paper, white, night, black
        var id: Self { self }
        var theme: Theme { switch self { case .paper: .paper; case .white: .white; case .night: .night; case .black: .black } }
        var isDark: Bool { theme.dark }
        var title: LocalizedStringKey { switch self { case .paper: "Paper"; case .white: "White"; case .night: "Night"; case .black: "Black" } }
    }

    var paper, ink, muted, surface, accent, onAccent: Color
    var dark = false
    var fill: Color { ink.opacity(dark ? 0.1 : 0.07) }
    var line: Color { ink.opacity(dark ? 0.13 : 0.14) }
    /// Line under passages you highlighted.
    var marker: Color { dark ? Self.rgb(0xC08A2E) : Self.rgb(0xE8A93A) }
    var danger: Color { dark ? Self.rgb(0xE58074) : Self.rgb(0xB93A2B) }

    static let paper = Theme(paper: rgb(0xF8F1E2), ink: rgb(0x2B2822), muted: rgb(0x756A56), surface: rgb(0xFCF7EC), accent: rgb(0x3F3527), onAccent: rgb(0xFBF6EA))
    static let white = Theme(paper: rgb(0xFFFFFF), ink: rgb(0x1D1D1F), muted: rgb(0x6E6E73), surface: rgb(0xFBFBFB), accent: rgb(0x1D1D1F), onAccent: .white)
    /// Warm and low in contrast, for long reading in the dark.
    static let night = Theme(paper: rgb(0x1E1C19), ink: rgb(0xCFC7B8), muted: rgb(0x988F80), surface: rgb(0x292622), accent: rgb(0xD9CFBC), onAccent: rgb(0x1E1C19), dark: true)
    /// For OLED screens and dark rooms.
    static let black = Theme(paper: rgb(0x000000), ink: rgb(0xB8B5AF), muted: rgb(0x8A8780), surface: rgb(0x1A1A1A), accent: rgb(0xCFCBC3), onAccent: .black, dark: true)

    /// Highlight behind a word in the text; nil means none.
    func highlight(_ status: Status?) -> Color? {
        switch status {
        case nil: dark ? Self.rgb(0x1F4648) : Self.rgb(0xD2F6F4)
        case .known, .ignored: nil
        case let s?: (dark ? Self.learningDark : Self.learning)[s.rawValue - 1]
        }
    }

    /// Solid colour for a status in buttons, dots and bars.
    func color(_ status: Status) -> Color {
        switch status {
        case .known: dark ? Self.rgb(0x5C9E69) : Self.rgb(0x7DD18D)
        case .ignored: fill
        default: dark ? Self.learningMuted[status.rawValue - 1] : Self.learning[status.rawValue - 1]
        }
    }
    var barUnknown: Color { dark ? Self.rgb(0x3E8B8C) : Self.rgb(0x9DF0EE) }
    var barKnown: Color { dark ? Self.rgb(0x4B8A58) : Self.rgb(0x57E56E) }

    private static let learning = [0xF2A2A9, 0xF2D35D, 0xA7D287, 0xA5BBE2, 0xC7B1DD].map(rgb)
    private static let learningDark = [0x6A3A40, 0x625020, 0x3E562E, 0x374C6E, 0x53416A].map(rgb)
    private static let learningMuted = [0xB9727A, 0xB99C3C, 0x7D9F62, 0x7A90B8, 0x9A84B2].map(rgb)

    static func rgb(_ hex: Int) -> Color {
        Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

private struct ThemeKey: EnvironmentKey { static let defaultValue = Theme.paper }
extension EnvironmentValues {
    var theme: Theme { get { self[ThemeKey.self] } set { self[ThemeKey.self] = newValue } }
}

/// A light and a dark theme, switched by the system or by hand.
struct ThemeSettings: DynamicProperty {
    @AppStorage("lightTheme") var light = Theme.Name.paper
    @AppStorage("darkTheme") var dark = Theme.Name.night
    @AppStorage("followSystem") var followsSystem = true
    @AppStorage("prefersDark") var prefersDark = false
    @Environment(\.colorScheme) private var scheme

    var isDark: Bool { followsSystem ? scheme == .dark : prefersDark }
    var name: Theme.Name { isDark ? dark : light }
    var forced: ColorScheme? { followsSystem ? nil : prefersDark ? .dark : .light }

    func choose(_ name: Theme.Name) {
        if name.isDark { dark = name } else { light = name }
        // Picking the other kind means wanting it now.
        if name.isDark != isDark { followsSystem = false }
        prefersDark = name.isDark
    }
}

/// How the text is set, on top of what Typography chooses for the window.
struct TextStyle: Equatable {
    var font = "Georgia", preference = Typography.Preference(), justified = false, highlights = true
}

struct TextSettings: DynamicProperty {
    @AppStorage("font") var font = "Georgia"
    @AppStorage("textSize") var size = 1.0
    @AppStorage("lineSpacing") var spacing = 1.0
    @AppStorage("margins") var margins = 1.0
    @AppStorage("columns") var columns = Typography.Columns.auto
    @AppStorage("justified") var justified = false
    @AppStorage("highlights") var highlights = true
    var style: TextStyle { TextStyle(font: font, preference: .init(size: size, spacing: spacing, margins: margins, columns: columns), justified: justified, highlights: highlights) }

    static let fonts = ["Georgia", "New York", "Charter", "Palatino", "Baskerville", "Times New Roman", "San Francisco", "Avenir Next"]
    static let sizes = [0.7, 0.8, 0.9, 1, 1.1, 1.2, 1.35, 1.5, 1.75, 2]

    static func changeSize(by step: Int) {
        let now = UserDefaults.standard.object(forKey: "textSize") as? Double ?? 1
        let i = sizes.indices.min { abs(sizes[$0] - now) < abs(sizes[$1] - now) }!
        UserDefaults.standard.set(step == 0 ? 1 : sizes[min(max(i + step, 0), sizes.count - 1)], forKey: "textSize")
    }
}

struct PillButton: ButtonStyle {
    @Environment(\.theme) private var theme
    @Environment(\.isEnabled) private var enabled
    var prominent = false, small = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: small ? 12.5 : 14, weight: .medium)).padding(.horizontal, small ? 13 : 18).padding(.vertical, small ? 6 : 9)
            .foregroundStyle(prominent ? theme.onAccent : theme.ink)
            .background(prominent ? theme.accent : theme.fill, in: .capsule)
            .contentShape(.capsule).opacity(configuration.isPressed ? 0.7 : enabled ? 1 : 0.4)
    }
}

extension View {
    /// Outside a list, a plain button on an iPad or iPhone looks like any other text.
    @ViewBuilder func pillOnTouch() -> some View {
        if Device.isTouch { buttonStyle(PillButton()) } else { self }
    }
}

extension EnvironmentValues {
    /// Whether the window is as narrow as a phone.
    var isNarrow: Bool { get { self[NarrowKey.self] } set { self[NarrowKey.self] = newValue } }
}
private struct NarrowKey: EnvironmentKey { static let defaultValue = false }

/// A round button with a symbol.
struct IconButton: View {
    let name: LocalizedStringKey, icon: String
    var active = false
    let action: () -> Void
    @Environment(\.theme) private var theme
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .semibold)).frame(width: Device.isTouch ? 34 : 28, height: Device.isTouch ? 34 : 28)
                .foregroundStyle(active ? theme.onAccent : theme.ink).background(active ? theme.accent : theme.fill, in: .circle).contentShape(.circle)
        }.buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
}
