// No React source: the terminal's own preferences (font, scrollback,
// extra arguments, restore) and its colours, built from Kit's tokens.
// The directory and the command live in `ServerEndpoint`.

import AppKit
import SwiftTerm
import CalendromeKit

public struct TerminalSettings: Sendable, Hashable {
    public enum Key {
        public static let extraArguments = "calendrome-terminal-extra-args"
        public static let fontName = "calendrome-terminal-font"
        public static let fontSize = "calendrome-terminal-font-size"
        public static let scrollback = "calendrome-terminal-scrollback"
        public static let restore = "calendrome-terminal-restore"
        public static let newTabKind = "calendrome-terminal-new-tab"
        public static let sessions = "calendrome-terminal-sessions"
        public static let detached = "calendrome-terminal-detached"
        public static let windowFrame = "calendrome-terminal-window-frame"
    }

    public static let fontSizeRange: ClosedRange<Double> = 9...28
    public static let defaultFontSize: Double = 12
    public static let scrollbackRange: ClosedRange<Int> = 500...200_000
    public static let defaultScrollback = 10_000

    /// Added after the command of every Claude session (a shell fragment).
    public var extraArguments = ""
    /// A fixed-pitch font's PostScript or family name; nil is the system's.
    public var fontName: String?
    public var fontSize = TerminalSettings.defaultFontSize
    public var scrollback = TerminalSettings.defaultScrollback
    /// Reopen the tabs of the last run; Claude tabs continue their conversation.
    public var restoreSessions = false
    /// What the + button and an empty pane start.
    public var newTabKind: TerminalSession.Kind = .claude

    public init() {}

    @MainActor
    public init(prefs: Prefs) {
        extraArguments = prefs.string(Key.extraArguments) ?? ""
        fontName = prefs.string(Key.fontName).flatMap { $0.isEmpty ? nil : $0 }
        fontSize = Self.clampFont(prefs.double(Key.fontSize) ?? Self.defaultFontSize)
        scrollback = Self.clampScrollback(prefs.int(Key.scrollback) ?? Self.defaultScrollback)
        restoreSessions = prefs.bool(Key.restore)
        newTabKind = prefs.string(Key.newTabKind).flatMap(TerminalSession.Kind.init(rawValue:)) == .shell ? .shell : .claude
    }

    @MainActor
    public func save(to prefs: Prefs) {
        prefs.set(extraArguments.isEmpty ? nil : extraArguments, for: Key.extraArguments)
        prefs.set(fontName, for: Key.fontName)
        prefs.set(fontSize, for: Key.fontSize)
        prefs.set(scrollback, for: Key.scrollback)
        prefs.set(restoreSessions, for: Key.restore)
        prefs.set(newTabKind.rawValue, for: Key.newTabKind)
    }

    public static func clampFont(_ size: Double) -> Double {
        min(fontSizeRange.upperBound, max(fontSizeRange.lowerBound, size.rounded()))
    }

    public static func clampScrollback(_ lines: Int) -> Int {
        min(scrollbackRange.upperBound, max(scrollbackRange.lowerBound, lines))
    }

    /// The font sessions draw with: the named one when it is installed
    /// and fixed-pitch, else the system monospaced font.
    @MainActor
    public var font: NSFont {
        let size = CGFloat(fontSize)
        if let fontName, let font = NSFont(name: fontName, size: size)
            ?? NSFontManager.shared.font(withFamily: fontName, traits: [], weight: 5, size: size),
           font.isFixedPitch {
            return font
        }
        return .monospacedSystemFont(ofSize: size, weight: .regular)
    }

    /// Installed fixed-pitch families, for the font picker.
    @MainActor
    public static var fixedPitchFamilies: [String] {
        let manager = NSFontManager.shared
        return manager.availableFontFamilies.filter { family in
            guard !family.hasPrefix("."), let font = manager.font(withFamily: family, traits: [], weight: 5, size: 12) else { return false }
            return font.isFixedPitch
        }
    }
}

/// The terminal's colours for one scheme. Surfaces, ink, cursor, selection
/// and the hues that have a token come from Kit's palette; the ANSI hues
/// the stylesheet has no token for (magenta, cyan, the bright row) are
/// tuned here to sit beside them.
public struct TerminalPalette: Sendable, Hashable {
    public var background: RGBA
    public var foreground: RGBA
    public var cursor: RGBA
    public var cursorText: RGBA
    public var selection: RGBA
    public var link: RGBA
    /// The sixteen ANSI colours: black…white, then the bright row.
    public var ansi: [RGBA]

    public init(_ palette: ThemePalette) {
        let dark = palette.scheme == .dark
        func token(_ token: ColorToken) -> RGBA { palette.color(token) }
        func hex(_ value: String) -> RGBA { RGBA(hex: value) ?? .clear }
        background = token(dark ? .surface2 : .surface)
        foreground = token(.text)
        cursor = token(.accent)
        cursorText = background
        selection = token(.accent).mixed(dark ? 0.38 : 0.24, with: background)
        link = token(.link)
        if dark {
            ansi = [
                token(.border), token(.stOverspent), token(.stDone), token(.stUnderfunded),
                token(.accent), hex("#c58fe0"), hex("#6fc3d0"), token(.text2),
                token(.textMuted), hex("#f08a75"), hex("#7fc79b"), hex("#ecc06a"),
                hex("#aab3f7"), hex("#d9aaf0"), hex("#93d8e2"), token(.text),
            ]
        } else {
            ansi = [
                token(.text), token(.stOverspent), hex("#3f7d5c"), hex("#946a12"),
                token(.accent), hex("#9447ad"), hex("#237885"), token(.textMuted),
                token(.text2), hex("#c9553c"), token(.stDone), token(.stUnderfunded),
                hex("#6a7be6"), hex("#b061c9"), hex("#2f97a6"), token(.stNeutral),
            ]
        }
    }

    public static func palette(for scheme: ThemeScheme) -> TerminalPalette {
        TerminalPalette(.palette(for: scheme))
    }

    /// WCAG contrast of two opaque colours, 1...21.
    public static func contrast(_ a: RGBA, _ b: RGBA) -> Double {
        func luminance(_ c: RGBA) -> Double {
            func linear(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(c.red) + 0.7152 * linear(c.green) + 0.0722 * linear(c.blue)
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}

extension RGBA {
    var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    var terminalColor: SwiftTerm.Color {
        func channel(_ value: Double) -> UInt16 { UInt16((min(1, max(0, value)) * 65535).rounded()) }
        return SwiftTerm.Color(red: channel(red), green: channel(green), blue: channel(blue))
    }
}
