import Observation
import SwiftUI

/// What the window's colours come from.
enum ThemeChoice: Hashable {
    /// The Mac's own, with the accent colour chosen in System Settings.
    case system
    case palette(PaletteName)

    static let all = [.system] + PaletteName.allCases.map(ThemeChoice.palette)

    /// How it is kept in the defaults.
    var name: String {
        switch self {
        case .system: "system"
        case .palette(let palette): palette.rawValue
        }
    }

    /// One a newer version wrote is not known here: the system's stands in.
    init(name: String?) {
        self = name.flatMap(PaletteName.init(rawValue:)).map(ThemeChoice.palette) ?? .system
    }

    var title: LocalizedStringKey {
        switch self {
        case .system: "System"
        case .palette(.tide): "Tide"
        case .palette(.ember): "Ember"
        case .palette(.ink): "Ink"
        case .palette(.plum): "Plum"
        case .palette(.moss): "Moss"
        case .palette(.graphite): "Graphite"
        }
    }

    func palette(dark: Bool) -> Palette? {
        if case .palette(let name) = self { dark ? name.dark : name.light } else { nil }
    }
}

/// How Sonic looks on this Mac: the theme, how much shows through the window, a black page in
/// dark mode, and lists of episodes with lower rows. Kept in `UserDefaults`; nothing of it syncs.
@MainActor
@Observable
final class Appearance {
    var theme: ThemeChoice { didSet { defaults.set(theme.name, forKey: Key.theme) } }
    /// How much of what is behind the window shows through its pages: 0 for solid ones, up to 1.
    var transparency: Double { didSet { defaults.set(transparency, forKey: Key.transparency) } }
    var trueBlack: Bool { didSet { defaults.set(trueBlack, forKey: Key.trueBlack) } }
    var compactLists: Bool { didSet { defaults.set(compactLists, forKey: Key.compactLists) } }

    private let defaults: UserDefaults

    private enum Key {
        static let theme = "look.theme"
        static let transparency = "look.transparency"
        static let trueBlack = "look.trueBlack"
        static let compactLists = "look.compactLists"
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        theme = ThemeChoice(name: defaults.string(forKey: Key.theme))
        transparency = (defaults.object(forKey: Key.transparency) as? Double).map { min(max($0, 0), 1) } ?? 0.5
        trueBlack = defaults.bool(forKey: Key.trueBlack)
        compactLists = defaults.bool(forKey: Key.compactLists)
    }

    /// How solid the page's colour still is at the clearest: with less of it, text in dark mode
    /// could not be read over a white window (4.5 to 1, `ThemeTests`).
    static let clearestPage = 0.45

    /// How solid the page's colour is over what is behind the window; 1 when nothing shows through.
    func pageOpacity(dark: Bool, reducesTransparency: Bool) -> Double {
        // Black with something behind it is not black.
        if reducesTransparency || isBlack(dark: dark) { return 1 }
        // Exact at both ends: a page is solid at 1 and not just below it.
        return (1 - transparency) + transparency * Self.clearestPage
    }

    func isBlack(dark: Bool) -> Bool { dark && trueBlack }

    /// The page's own colour; nil leaves it to the system.
    func background(dark: Bool) -> Color? {
        if isBlack(dark: dark) { return .black }
        return theme.palette(dark: dark).map { Color(hex: $0.background) }
    }

    func accent(dark: Bool) -> Color? { theme.palette(dark: dark).map { Color(hex: $0.accent) } }
}

extension Color {
    /// 0xRRGGBB, in sRGB as the plan gives them.
    init(hex: UInt32) {
        self.init(
            .sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}

extension EnvironmentValues {
    /// Whether lists of episodes have lower rows.
    @Entry var compactLists = false
    /// Links: the system's blue, or a palette's accent.
    @Entry var linkColor = Color(nsColor: .linkColor)
    /// Whether a click on a row of the list around selects it, rather than opening something.
    @Entry var clicksSelectRows = false
}

extension View {
    /// The chosen accent and row height, for everything in a window.
    func themedWindow(_ appearance: Appearance) -> some View { modifier(ThemedWindow(appearance: appearance)) }

    /// The chosen page colour, behind what scrolls in a page of the detail pane.
    func themedPage(_ appearance: Appearance) -> some View { modifier(ThemedPage(appearance: appearance)) }
}

private struct ThemedWindow: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let appearance: Appearance

    func body(content: Content) -> some View {
        let accent = appearance.accent(dark: colorScheme == .dark)
        content
            .tint(accent)
            .environment(\.linkColor, accent ?? Color(nsColor: .linkColor))
            .environment(\.compactLists, appearance.compactLists)
    }
}

/// The system's own background stays when no other is chosen. A page that lets something
/// through has none: its colour is in the `WindowBackdrop` then.
private struct ThemedPage: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reducesTransparency
    let appearance: Appearance

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        let isSolid = appearance.pageOpacity(dark: isDark, reducesTransparency: reducesTransparency) == 1
        let background = appearance.background(dark: isDark)
        content
            .scrollContentBackground(isSolid && background == nil ? .automatic : .hidden)
            .background(isSolid ? background ?? .clear : .clear)
    }
}

/// A button or a link that looks like a link. The system's own style is blue in
/// every theme.
struct ThemedLinkStyle: ButtonStyle {
    @Environment(\.linkColor) private var linkColor
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? AnyShapeStyle(linkColor) : AnyShapeStyle(.tertiary))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(.rect)
            .pointerStyle(isEnabled ? .link : nil)
    }
}

extension ButtonStyle where Self == ThemedLinkStyle {
    static var themedLink: ThemedLinkStyle { ThemedLinkStyle() }
}

/// A title or a name that leads to its page, as Spotify's do: text like any other
/// until the pointer is on it, then underlined, with the hand of a link.
struct QuietLinkStyle: PrimitiveButtonStyle {
    /// Its colour while the pointer is elsewhere.
    let rest: HierarchicalShapeStyle

    func makeBody(configuration: Configuration) -> some View {
        QuietLink(configuration: configuration, rest: rest)
    }

    /// A view of its own, since a style has no state.
    private struct QuietLink: View {
        @Environment(\.clicksSelectRows) private var clicksSelectRows
        let configuration: Configuration
        let rest: HierarchicalShapeStyle
        @State private var isPointedAt = false

        var body: some View {
            Group {
                if clicksSelectRows {
                    // A button keeps the click to itself, and the row could no longer be selected
                    // or dragged by its title. A tap leaves the list its share.
                    configuration.label
                        .contentShape(.rect)
                        .onTapGesture { configuration.trigger() }
                } else {
                    Button(configuration)
                        .buttonStyle(.plain)
                }
            }
            .underline(isPointedAt)
            .foregroundStyle(isPointedAt ? .primary : rest)
            .pointerStyle(.link)
            .onHover { isPointedAt = $0 }
        }
    }
}

extension PrimitiveButtonStyle where Self == QuietLinkStyle {
    static func quietLink(_ rest: HierarchicalShapeStyle = .primary) -> QuietLinkStyle { QuietLinkStyle(rest: rest) }
}

/// Settings' Appearance section.
struct AppearanceSection: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reducesTransparency
    @Bindable var appearance: Appearance

    var body: some View {
        Section {
            LabeledContent("Theme") {
                HStack(spacing: 6) {
                    ForEach(ThemeChoice.all, id: \.self) { swatch($0) }
                }
            }
            Slider(value: $appearance.transparency, in: 0...1) {
                Text("Transparency")
            } minimumValueLabel: {
                Text("Solid")
            } maximumValueLabel: {
                Text("Clear")
            }
            .disabled(reducesTransparency || appearance.isBlack(dark: colorScheme == .dark))
            Toggle("True black in dark mode", isOn: $appearance.trueBlack)
            Toggle("Compact lists", isOn: $appearance.compactLists)
        } footer: {
            Text(transparencyNote)
                .foregroundStyle(.secondary)
        }
    }

    /// What the slider does, or why it does nothing now.
    private var transparencyNote: LocalizedStringKey {
        if reducesTransparency {
            "The window stays solid: Reduce Transparency is on in System Settings, Accessibility."
        } else if appearance.isBlack(dark: colorScheme == .dark) {
            "With true black the window stays solid in dark mode."
        } else {
            "Transparency is how much of what is behind the window shows through it."
        }
    }

    /// A theme as a sample of its colours, in the mode the Mac is in.
    private func swatch(_ choice: ThemeChoice) -> some View {
        let isDark = colorScheme == .dark
        let isCurrent = appearance.theme == choice
        let palette = choice.palette(dark: isDark)
        return Button {
            appearance.theme = choice
        } label: {
            Circle()
                .fill(palette.map { Color(hex: $0.raised) } ?? Color(nsColor: .underPageBackgroundColor))
                .overlay {
                    Circle()
                        .fill(palette.map { Color(hex: $0.accent) } ?? Color(nsColor: .controlAccentColor))
                        .padding(6)
                }
                .frame(width: 24, height: 24)
                .padding(3)
                .overlay { Circle().strokeBorder(.primary, lineWidth: isCurrent ? 2 : 0) }
        }
        .buttonStyle(.plain)
        .help(choice.title)
        .accessibilityLabel(choice.title)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
