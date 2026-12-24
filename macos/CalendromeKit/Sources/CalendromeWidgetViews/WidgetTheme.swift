// No React source: Kit's design tokens for the widget views. The widget
// extension cannot link CalendromeUI (SwiftTerm, AppKit), so this is the
// small part of its `Theme` a widget needs.

import SwiftUI
import CalendromeKit

struct WidgetTheme {
    var palette: ThemePalette

    init(_ scheme: ColorScheme) {
        palette = .palette(for: scheme == .dark ? .dark : .light)
    }

    func color(_ token: ColorToken) -> Color {
        Self.color(palette.color(token))
    }

    func color(_ state: EnvState) -> Color {
        color(state.colorToken)
    }

    /// A project's colour: the server's hex string.
    func color(hex: String?) -> Color {
        Self.color(hex.flatMap(RGBA.init(hex:)) ?? RGBA(hex: ProjectPalette.unassigned) ?? .clear)
    }

    static func color(_ rgba: RGBA) -> Color {
        Color(.sRGB, red: rgba.red, green: rgba.green, blue: rgba.blue, opacity: rgba.alpha)
    }
}

extension EnvironmentValues {
    /// Set by the snapshot frame, which has no WidgetKit rendering mode.
    @Entry var widgetTheme: WidgetTheme?
}

/// Resolves the theme from the colour scheme being drawn.
struct Themed<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @ViewBuilder var content: (WidgetTheme) -> Content

    var body: some View {
        content(WidgetTheme(colorScheme))
    }
}

/// The widget's own background: the app's surface colour. The extension
/// hands it to `containerBackground`; the snapshot frame draws it itself.
public struct WidgetBackground: View {
    public init() {}

    public var body: some View {
        Themed { theme in theme.color(.surface) }
    }
}

/// The points WidgetKit gives each family on a Mac, for pictures taken
/// outside the extension.
public enum WidgetCanvas {
    public static func size(_ size: WidgetSize) -> CGSize {
        switch size {
        case .small: CGSize(width: 170, height: 170)
        case .medium: CGSize(width: 364, height: 170)
        case .large: CGSize(width: 364, height: 382)
        }
    }

    public static let cornerRadius: CGFloat = 22
    public static let margin: CGFloat = 16
}

/// A widget view as the desktop shows it: sized, padded, clipped. Only
/// for snapshots and previews; WidgetKit does all of this in the extension.
public struct WidgetFrame<Content: View>: View {
    let size: WidgetSize
    let content: Content

    public init(_ size: WidgetSize, @ViewBuilder content: () -> Content) {
        self.size = size
        self.content = content()
    }

    public var body: some View {
        let canvas = WidgetCanvas.size(size)
        content
            .padding(WidgetCanvas.margin)
            .frame(width: canvas.width, height: canvas.height)
            .background(WidgetBackground())
            .clipShape(RoundedRectangle(cornerRadius: WidgetCanvas.cornerRadius, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }
}

/// A small caps label: "NOW", "UP NEXT".
struct Eyebrow: View {
    let text: String
    var color: Color

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.8)
            .foregroundStyle(color)
    }
}
