// Port of src/gui/app/lib/theme.ts and hooks/useTheme.ts.

import Foundation

/// `auto` follows the OS appearance; `light` / `dark` pin it.
public enum ThemePref: String, Sendable, Hashable, CaseIterable, Codable {
    case auto
    case light
    case dark

    /// `THEME_KEY`: the storage key, kept from the SPA.
    public static let storageKey = "calendrome-theme"

    /// `THEME_ORDER`
    public static let order: [ThemePref] = [.auto, .light, .dark]

    /// `isThemePref` + `readPref`: junk from storage falls back to auto.
    public init(stored: String?) {
        self = stored.flatMap(ThemePref.init(rawValue:)) ?? .auto
    }

    public static func isThemePref(_ value: String?) -> Bool {
        value.flatMap(ThemePref.init(rawValue:)) != nil
    }

    /// `nextTheme`: auto -> light -> dark -> auto.
    public var next: ThemePref {
        let index = Self.order.firstIndex(of: self) ?? 0
        return Self.order[(index + 1) % Self.order.count]
    }

    /// `THEME_LABEL`
    public var label: String {
        switch self {
        case .auto: "Auto"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// `themeAttribute`: the pinned scheme, nil meaning "follow the system".
    public var pinnedScheme: ThemeScheme? {
        switch self {
        case .auto: nil
        case .light: .light
        case .dark: .dark
        }
    }

    /// The scheme to draw with, given what the system reports.
    public func resolved(systemIsDark: Bool) -> ThemeScheme {
        pinnedScheme ?? (systemIsDark ? .dark : .light)
    }

    /// The palette to draw with.
    public func palette(systemIsDark: Bool) -> ThemePalette {
        .palette(for: resolved(systemIsDark: systemIsDark))
    }
}
