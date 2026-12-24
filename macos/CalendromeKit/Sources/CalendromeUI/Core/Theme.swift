// Replaces theme.css and hooks/useTheme.ts on the view side: Kit's design
// tokens as SwiftUI colours, fonts and shadows, carried in the Environment.

import SwiftUI
import CalendromeKit

/// The resolved palette for the scheme being drawn. Read it with
/// `@Environment(\.theme)`; never hard-code a colour.
public struct Theme: Sendable, Hashable {
    public var palette: ThemePalette
    public var scheme: ThemeScheme { palette.scheme }
    public var isDark: Bool { palette.scheme == .dark }

    public init(_ palette: ThemePalette) {
        self.palette = palette
    }

    public init(scheme: ThemeScheme) {
        palette = .palette(for: scheme)
    }

    public static let light = Theme(.light)
    public static let dark = Theme(.dark)

    /// `var(--token)`
    public func color(_ token: ColorToken) -> Color {
        Color(palette.color(token))
    }

    /// A `color-mix(...)` from the stylesheets (`DerivedColor`).
    public func color(_ mix: ColorMix) -> Color {
        Color(mix.resolve(in: palette))
    }

    /// A project's colour: the server's hex string (`meta.color(of:)`).
    public func color(hex: String?) -> Color {
        Color(hex.flatMap(RGBA.init(hex:)) ?? RGBA(hex: ProjectPalette.unassigned) ?? .clear)
    }

    /// An envelope state's colour (`--st-<state>`).
    public func color(_ state: EnvState) -> Color {
        color(state.colorToken)
    }

    public func font(_ style: TextStyleToken) -> Font {
        Font.system(size: style.size, weight: Self.weight(style.weight), design: style.monospaced ? .monospaced : .default)
    }

    /// CSS weights to the system's nearest: 550 is medium, 650 semibold.
    public static func weight(_ css: Int) -> Font.Weight {
        switch css {
        case ..<350: .light
        case ..<500: .regular
        case ..<600: .medium
        case ..<700: .semibold
        case ..<800: .bold
        default: .heavy
        }
    }

    public var shadowCard: ShadowToken { palette.shadowCard }
    public var shadowPop: ShadowToken { palette.shadowPop }
}

extension Color {
    public init(_ rgba: RGBA) {
        self.init(.sRGB, red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: rgba.alpha)
    }
}

extension EdgeInsets {
    public init(_ token: EdgeInsetsToken) {
        self.init(top: token.top, leading: token.leading, bottom: token.bottom, trailing: token.trailing)
    }
}

extension EnvironmentValues {
    @Entry public var theme: Theme = .light
}

extension View {
    /// One of Kit's `TextStyles`: font, tracking, case and colour.
    /// `color` overrides the style's own token.
    public func textStyle(_ style: TextStyleToken, color: ColorToken? = nil) -> some View {
        modifier(TextStyleModifier(style: style, color: color))
    }

    /// `box-shadow: var(--shadow-card)` / `var(--shadow-pop)`.
    public func themeShadow(_ shadow: ShadowToken) -> some View {
        self.shadow(color: Color(shadow.color), radius: shadow.blur / 2, x: shadow.x, y: shadow.y)
    }

    /// Puts the theme in the Environment for everything below: the
    /// system appearance, unless the pref pins one. Apply once per window.
    public func themed(_ pref: ThemePref) -> some View {
        modifier(ThemeRoot(pref: pref))
    }
}

struct TextStyleModifier: ViewModifier {
    @Environment(\.theme) private var theme
    let style: TextStyleToken
    let color: ColorToken?

    func body(content: Content) -> some View {
        content
            .font(theme.font(style))
            .tracking(style.tracking * style.size)
            .textCase(style.uppercase ? .uppercase : nil)
            .foregroundStyle(theme.color(color ?? style.color))
    }
}

struct ThemeRoot: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let pref: ThemePref

    func body(content: Content) -> some View {
        let theme = Theme(scheme: pref.resolved(systemIsDark: colorScheme == .dark))
        content
            .environment(\.theme, theme)
            .tint(theme.color(.accent))
            .preferredColorScheme(pref.pinnedScheme.map { $0 == .dark ? .dark : .light })
    }
}
