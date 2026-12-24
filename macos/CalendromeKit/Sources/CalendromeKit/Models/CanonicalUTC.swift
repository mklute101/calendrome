// Mirrors the wire format `toCanonicalUtc` in src/day-range.ts produces:
// `YYYY-MM-DDTHH:MM:SSZ`. Parsing and formatting only; week and timezone
// math stay on the server.

import Foundation

/// The server's timestamp format. Models keep timestamps as the server's
/// strings; these helpers turn one into a `Date` and back.
public enum CanonicalUTC {
    /// Parses a server timestamp. Accepts the canonical form, fractional
    /// seconds, and an explicit offset. A zoneless or date-only string is
    /// nil: its instant depends on a timezone only the server knows.
    public static func date(from string: String) -> Date? {
        if let date = try? Date(string, strategy: plain) { return date }
        return try? Date(string, strategy: fractional)
    }

    /// Optional convenience for nullable fields.
    public static func date(from string: String?) -> Date? {
        string.flatMap { date(from: $0) }
    }

    /// Formats an instant as `YYYY-MM-DDTHH:MM:SSZ` (whole seconds, UTC),
    /// the form every write route stores.
    public static func string(from date: Date) -> String {
        date.formatted(plain)
    }

    private static let plain = Date.ISO8601FormatStyle(timeZone: .gmt)
    private static let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .gmt)
}
