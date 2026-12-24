// Port of the formatters in src/gui/app/lib/dates.ts (DAYS, fmtDate,
// fmtTime, fmtHours, fmtDuration), the two private ones in
// src/gui/app/components/WeekTimeline.tsx (hourLabel, fmtGhostTime), and
// the JavaScript number semantics (toFixed, Math.round, Number -> string)
// the SPA's labels depend on. Date math is in ViewerZone.swift.

import Foundation

/// JavaScript number formatting, reproduced so labels match the SPA digit for digit.
public enum JSNumber {
    /// `Math.round`: ties go toward +infinity.
    public static func round(_ x: Double) -> Double {
        let floor = x.rounded(.down)
        return x - floor >= 0.5 ? floor + 1 : floor
    }

    /// `x.toFixed(digits)`: ties round away from zero on the exact binary value.
    /// printf rounds ties to even, so 0.25 would read "0.2" where JS says "0.3".
    public static func toFixed(_ x: Double, _ digits: Int) -> String {
        guard x.isFinite else { return x.isNaN ? "NaN" : (x < 0 ? "-Infinity" : "Infinity") }
        let negative = x < 0
        // 40 fractional digits is the exact expansion for every value a label sees.
        let expanded = String(format: "%.40f", abs(x))
        let parts = expanded.split(separator: ".", omittingEmptySubsequences: false)
        var whole = Array(parts[0].utf8).map { Int($0) - 48 }
        let fraction = Array(parts[1].utf8).map { Int($0) - 48 }
        var kept = Array(fraction.prefix(digits))
        let roundUp = fraction[digits] >= 5
        if roundUp {
            var index = kept.count - 1
            var carry = true
            while carry, index >= 0 {
                kept[index] += 1
                if kept[index] == 10 { kept[index] = 0; index -= 1 } else { carry = false }
            }
            var w = whole.count - 1
            while carry, w >= 0 {
                whole[w] += 1
                if whole[w] == 10 { whole[w] = 0; w -= 1 } else { carry = false }
            }
            if carry { whole.insert(1, at: 0) }
        }
        var out = whole.map(String.init).joined()
        if digits > 0 { out += "." + kept.map(String.init).joined() }
        // JS keeps the sign of a negative that rounds to zero: (-0.01).toFixed(1) is "-0.0".
        return negative ? "-" + out : out
    }

    /// `String(x)` for the magnitudes labels use: integers print bare, the
    /// rest as the shortest round-trip decimal.
    public static func string(_ x: Double) -> String {
        if x.isNaN { return "NaN" }
        if x.isInfinite { return x < 0 ? "-Infinity" : "Infinity" }
        if x == x.rounded(), abs(x) < 1e15 { return String(Int64(x)) }
        return "\(x)"
    }

    /// `Number(x.toFixed(digits))` printed: trailing zeros dropped ("1.50" -> "1.5", "2.0" -> "2").
    public static func trimmed(_ x: Double, _ digits: Int) -> String {
        string(Double(toFixed(x, digits)) ?? x)
    }
}

/// The label formats of lib/dates.ts. Times read in the viewer's zone.
public enum Format {
    /// `DAYS`
    public static let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// `DAYS[...]` for a `YYYY-MM-DD` day: "Mon".
    public static func dayName(_ dateString: String) -> String {
        days[ViewerZone.weekdayIndex(dateString)]
    }

    /// `fmtDate`: "Oct 12" for a `YYYY-MM-DD` (en-US, short month).
    public static func date(_ dateString: String) -> String {
        guard let (_, m, d) = Civil.parse(String(dateString.prefix(10))), (1...12).contains(m) else {
            return "Invalid Date"
        }
        return "\(months[m - 1]) \(d)"
    }

    /// `fmtTime`: "9:05 AM" in the viewer's zone (en-US). The browser may
    /// put U+202F before the meridiem; this writes a plain space.
    public static func time(_ iso: String, zone: ViewerZone = .current) -> String {
        guard let date = zone.date(iso) else { return "Invalid Date" }
        return time(date, zone: zone)
    }

    public static func time(_ date: Date, zone: ViewerZone = .current) -> String {
        let f = zone.fields(date)
        let h12 = f.hour % 12 == 0 ? 12 : f.hour % 12
        return "\(h12):\(pad2(f.minute)) \(f.hour < 12 ? "AM" : "PM")"
    }

    /// `fmtHours`: "0h", "1.5h", "10h"; one decimal at most, a tie rounding
    /// as JS `toFixed` does (15 min is "0.3h").
    public static func hours(_ minutes: Int) -> String {
        hours(Double(minutes))
    }

    public static func hours(_ minutes: Double) -> String {
        if minutes == 0 || minutes.isNaN { return "0h" }
        return JSNumber.trimmed(minutes / 60, 1) + "h"
    }

    /// `fmtDuration`: "45m", "1h", "1h 30m".
    public static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)m" }
        let h = minutes / 60
        let rem = minutes % 60
        return rem != 0 ? "\(h)h \(rem)m" : "\(h)h"
    }

    /// WeekTimeline.tsx `hourLabel`: "7a", "12p", "9p".
    public static func hourLabel(_ h: Int) -> String {
        h == 0 ? "12a" : h < 12 ? "\(h)a" : h == 12 ? "12p" : "\(h - 12)p"
    }

    /// WeekTimeline.tsx `fmtGhostTime`: "9:15a" from minutes since midnight.
    public static func ghostTime(_ minutes: Int) -> String {
        let h24 = minutes / 60
        let m = minutes % 60
        let h12 = h24 % 12 == 0 ? 12 : h24 % 12
        return "\(h12):\(pad2(m))\(h24 < 12 ? "a" : "p")"
    }

    /// Week label of the budget and insights headers: "Oct 12 – Oct 18".
    public static func weekRange(_ weekStart: String) -> String {
        "\(date(weekStart)) – \(date(ViewerZone.addDays(weekStart, 6)))"
    }
}
