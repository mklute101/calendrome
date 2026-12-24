// Port of the custom properties in src/gui/app/theme.css (light, dark) and
// the color-mix() expressions in styles.css, insights.css and wrapped.css.
// Plain data: SwiftUI maps RGBA to Color in the app target.

import Foundation

/// An sRGB colour with straight alpha, components 0...1.
public struct RGBA: Sendable, Hashable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let clear = RGBA(red: 0, green: 0, blue: 0, alpha: 0)

    /// `#rgb`, `#rrggbb` or `#rrggbbaa`; nil for anything else.
    public init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6 || s.count == 8, let value = UInt64(s, radix: 16) else { return nil }
        let rgba = s.count == 8 ? value : (value << 8) | 0xff
        self.init(
            red: Double((rgba >> 24) & 0xff) / 255,
            green: Double((rgba >> 16) & 0xff) / 255,
            blue: Double((rgba >> 8) & 0xff) / 255,
            alpha: Double(rgba & 0xff) / 255
        )
    }

    /// `#rrggbb`, or `#rrggbbaa` when not opaque.
    public var hex: String {
        func byte(_ v: Double) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        let rgb = String(format: "#%02x%02x%02x", byte(red), byte(green), byte(blue))
        return alpha >= 1 ? rgb : rgb + String(format: "%02x", byte(alpha))
    }

    public func withAlpha(_ alpha: Double) -> RGBA {
        RGBA(red: red, green: green, blue: blue, alpha: alpha)
    }

    /// `color-mix(in srgb, self p%, other)`: premultiplied interpolation, as CSS.
    public func mixed(_ fraction: Double, with other: RGBA) -> RGBA {
        let p = min(1, max(0, fraction))
        let a = alpha * p + other.alpha * (1 - p)
        guard a > 0 else { return .clear }
        func channel(_ x: Double, _ y: Double) -> Double {
            (x * alpha * p + y * other.alpha * (1 - p)) / a
        }
        return RGBA(red: channel(red, other.red), green: channel(green, other.green), blue: channel(blue, other.blue), alpha: a)
    }

    /// `color-mix(in oklab, self p%, other)`.
    public func mixedOklab(_ fraction: Double, with other: RGBA) -> RGBA {
        let p = min(1, max(0, fraction))
        let a = alpha * p + other.alpha * (1 - p)
        guard a > 0 else { return .clear }
        let x = oklab, y = other.oklab
        func channel(_ i: Int) -> Double {
            (x[i] * alpha * p + y[i] * other.alpha * (1 - p)) / a
        }
        return RGBA(oklab: [channel(0), channel(1), channel(2)], alpha: a)
    }

    private static func toLinear(_ c: Double) -> Double {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    private static func fromLinear(_ c: Double) -> Double {
        let v = c <= 0.0031308 ? c * 12.92 : 1.055 * pow(c, 1 / 2.4) - 0.055
        return min(1, max(0, v))
    }

    var oklab: [Double] {
        let r = Self.toLinear(red), g = Self.toLinear(green), b = Self.toLinear(blue)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return [
            0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
        ]
    }

    init(oklab: [Double], alpha: Double) {
        let l = pow(oklab[0] + 0.3963377774 * oklab[1] + 0.2158037573 * oklab[2], 3)
        let m = pow(oklab[0] - 0.1055613458 * oklab[1] - 0.0638541728 * oklab[2], 3)
        let s = pow(oklab[0] - 0.0894841775 * oklab[1] - 1.2914855480 * oklab[2], 3)
        self.init(
            red: Self.fromLinear(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
            green: Self.fromLinear(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
            blue: Self.fromLinear(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s),
            alpha: alpha
        )
    }
}

/// One custom property of theme.css. The raw value is the CSS name without `--`.
public enum ColorToken: String, Sendable, Hashable, CaseIterable {
    // surfaces
    case bg
    case surface
    case surface2 = "surface-2"
    case surface3 = "surface-3"
    case border
    case borderSoft = "border-soft"
    // ink
    case text
    case text2 = "text-2"
    case textMuted = "text-muted"
    // interaction accent: deliberately not a state colour
    case accent
    case accentSoft = "accent-soft"
    // envelope state: the only hues that mean something
    case stNeutral = "st-neutral"
    case stOnTrack = "st-on_track"
    case stUnderfunded = "st-underfunded"
    case stOverspent = "st-overspent"
    case stSnoozed = "st-snoozed"
    case stDone = "st-done"
    case now
    // agent lane
    case lane
    case laneHatch = "lane-hatch"
    case link

    /// `var(--name)`
    public var cssVariable: String { "--\(rawValue)" }
}

public enum ThemeScheme: String, Sendable, Hashable, CaseIterable {
    case light
    case dark
}

/// A drop shadow: `0 1px 1.5px rgba(...)`.
public struct ShadowToken: Sendable, Hashable {
    public var x: Double
    public var y: Double
    public var blur: Double
    public var color: RGBA
}

/// The resolved values of every token for one scheme.
public struct ThemePalette: Sendable, Hashable {
    public var scheme: ThemeScheme
    public var colors: [ColorToken: RGBA]
    public var shadowCard: ShadowToken
    public var shadowPop: ShadowToken

    public func color(_ token: ColorToken) -> RGBA {
        colors[token] ?? .clear
    }

    public func hex(_ token: ColorToken) -> String {
        color(token).hex
    }

    public static func palette(for scheme: ThemeScheme) -> ThemePalette {
        scheme == .dark ? dark : light
    }

    private static func table(_ hexes: [ColorToken: String], hatch: RGBA) -> [ColorToken: RGBA] {
        var out: [ColorToken: RGBA] = [.laneHatch: hatch]
        for (token, hex) in hexes { out[token] = RGBA(hex: hex) }
        return out
    }

    /// `:root`
    public static let light = ThemePalette(
        scheme: .light,
        colors: table(lightHex, hatch: RGBA(red: 76 / 255, green: 95 / 255, blue: 213 / 255, alpha: 0.07)),
        shadowCard: ShadowToken(x: 0, y: 1, blur: 1.5, color: RGBA(red: 29 / 255, green: 33 / 255, blue: 38 / 255, alpha: 0.09)),
        shadowPop: ShadowToken(x: 0, y: 8, blur: 24, color: RGBA(red: 29 / 255, green: 33 / 255, blue: 38 / 255, alpha: 0.18))
    )

    /// `:root[data-theme='dark']` and the `prefers-color-scheme: dark` block (identical).
    public static let dark = ThemePalette(
        scheme: .dark,
        colors: table(darkHex, hatch: RGBA(red: 142 / 255, green: 154 / 255, blue: 240 / 255, alpha: 0.08)),
        shadowCard: ShadowToken(x: 0, y: 1, blur: 1.5, color: RGBA(red: 0, green: 0, blue: 0, alpha: 0.45)),
        shadowPop: ShadowToken(x: 0, y: 8, blur: 24, color: RGBA(red: 0, green: 0, blue: 0, alpha: 0.6))
    )

    /// The hex strings exactly as theme.css writes them (lane-hatch is rgba, see `colors`).
    public static let lightHex: [ColorToken: String] = [
        .bg: "#e9ecf0",
        .surface: "#ffffff",
        .surface2: "#f4f6f8",
        .surface3: "#edf0f4",
        .border: "#d2d7de",
        .borderSoft: "#dce0e6",
        .text: "#1d2126",
        .text2: "#4a515a",
        .textMuted: "#6e7681",
        .accent: "#4c5fd5",
        .accentSoft: "#eef0fe",
        .stNeutral: "#8b929c",
        .stOnTrack: "#5c6b7a",
        .stUnderfunded: "#c08a2e",
        .stOverspent: "#b4462f",
        .stSnoozed: "#a9afb8",
        .stDone: "#4f8a6b",
        .now: "#b4462f",
        .lane: "#e6e9f3",
        .link: "#4c5fd5",
    ]

    public static let darkHex: [ColorToken: String] = [
        .bg: "#121417",
        .surface: "#1c1f24",
        .surface2: "#171a1e",
        .surface3: "#23272d",
        .border: "#343941",
        .borderSoft: "#262a30",
        .text: "#e6e8ec",
        .text2: "#b3b8c2",
        .textMuted: "#7f8794",
        .accent: "#8e9af0",
        .accentSoft: "#23283f",
        .stNeutral: "#6f7783",
        .stOnTrack: "#8a98a8",
        .stUnderfunded: "#d9a441",
        .stOverspent: "#e0674f",
        .stSnoozed: "#5d636c",
        .stDone: "#5fa97e",
        .now: "#e0674f",
        .lane: "#1a1d26",
        .link: "#8e9af0",
    ]
}

/// A colour the stylesheets derive with `color-mix()`: `fraction` of `base` over `over`.
public struct ColorMix: Sendable, Hashable {
    public enum Space: String, Sendable, Hashable { case srgb, oklab }

    public var base: ColorToken
    public var fraction: Double
    /// nil mixes with `transparent`.
    public var over: ColorToken?
    public var space: Space

    public init(_ base: ColorToken, _ fraction: Double, over: ColorToken? = nil, space: Space = .srgb) {
        self.base = base
        self.fraction = fraction
        self.over = over
        self.space = space
    }

    public func resolve(in palette: ThemePalette) -> RGBA {
        let other = over.map(palette.color) ?? palette.color(base).withAlpha(0)
        let color = palette.color(base)
        return space == .oklab ? color.mixedOklab(fraction, with: other) : color.mixed(fraction, with: other)
    }
}

/// Every `color-mix()` the stylesheets use, by the selector that uses it.
public enum DerivedColor {
    /// `.sync-badge.stale` border
    public static let syncBadgeStaleBorder = ColorMix(.stUnderfunded, 0.45, over: .border)
    /// `.sync-badge.warned` border
    public static let syncBadgeWarnedBorder = ColorMix(.stOverspent, 0.45, over: .border)
    /// `.block.logged` fill
    public static let loggedFill = ColorMix(.stDone, 0.09, over: .surface)
    /// `.block.overdue-review` inset ring
    public static let overdueRing = ColorMix(.stUnderfunded, 0.60)
    /// `.timeline-day.today .timeline-body`
    public static let todayBody = ColorMix(.accent, 0.04, over: .surface2)
    /// `.timeline-block.drag-ghost` fill
    public static let dragGhostFill = ColorMix(.accent, 0.12, over: .surface)
    /// `.slot-highlight` fill
    public static let slotHighlightFill = ColorMix(.accent, 0.10)
    /// `.task-status.status-IN_PROGRESS` border
    public static let inProgressBorder = ColorMix(.accent, 0.40, over: .border)
    /// `.goal-item.behind` border
    public static let goalBehindBorder = ColorMix(.stOverspent, 0.55, over: .border)
    /// `.ins-week-cell.met` fill
    public static let habitWeekMetFill = ColorMix(.stDone, 0.22, over: .surface)
    /// `.wr-bar-col`
    public static let wrappedBar = ColorMix(.accent, 0.55, over: .surface, space: .oklab)
    /// `.wr-row`, `.wr-letter`, `.wr-stat` fill
    public static let wrappedTile = ColorMix(.surface, 0.70, space: .oklab)
    /// `.wr-row-bar`
    public static let wrappedRowBar = ColorMix(.accent, 0.16, space: .oklab)
    /// `--wr-tone-0...3`: the card gradient start, by `index % 4`; it ends at `surface` (85%, 160deg).
    public static let wrappedTones = [
        ColorMix(.accent, 0.18, over: .surface, space: .oklab),
        ColorMix(.stDone, 0.22, over: .surface, space: .oklab),
        ColorMix(.stUnderfunded, 0.20, over: .surface, space: .oklab),
        ColorMix(.stOverspent, 0.16, over: .surface, space: .oklab),
    ]

    /// The light stripe of a hatched (scheduled) segment: `.rail-seg.sched` uses 30%, `.ins-seg.sched` 28%.
    public static func hatchGap(_ state: ColorToken, insights: Bool = false) -> ColorMix {
        ColorMix(state, insights ? 0.28 : 0.30)
    }

    /// `.pill-<funding>` background.
    public static func pillFill(_ funding: EnvelopeFunding) -> ColorMix {
        switch funding {
        case .underfunded: ColorMix(.stUnderfunded, 0.18)
        case .overspent: ColorMix(.stOverspent, 0.16)
        case .snoozed: ColorMix(.stSnoozed, 0.25)
        default: ColorMix(.stOnTrack, 0.16)
        }
    }

    /// `.pill-<funding>` text: snoozed reads muted, the rest their state hue.
    public static func pillText(_ funding: EnvelopeFunding) -> ColorToken {
        switch funding {
        case .underfunded: .stUnderfunded
        case .overspent: .stOverspent
        case .snoozed: .textMuted
        default: .stOnTrack
        }
    }

    /// Hover ring of a timeline block: 55% of its state colour.
    public static func blockHoverRing(_ state: ColorToken) -> ColorMix {
        ColorMix(state, 0.55)
    }
}
