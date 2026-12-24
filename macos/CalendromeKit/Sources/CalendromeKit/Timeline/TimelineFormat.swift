// Port of the formatters in src/gui/app/lib/dates.ts (DAYS, fmtDate,
// fmtTime, fmtHours, fmtDuration) and the two private ones in
// src/gui/app/components/WeekTimeline.tsx (hourLabel, fmtGhostTime).

import Foundation

public enum TimelineFormat {
    public static let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// dates.ts `fmtDate`: `Oct 12` for a `YYYY-MM-DD` (en-US, short month).
    public static func date(_ dateStr: String) -> String {
        guard let (_, m, d) = Civil.parse(String(dateStr.prefix(10))), (1...12).contains(m) else {
            return "Invalid Date"
        }
        return "\(months[m - 1]) \(d)"
    }

    /// dates.ts `fmtTime`: `9:00 AM` in the viewer's zone (en-US). The
    /// browser may put U+202F before the meridiem; this writes a plain space.
    public static func time(_ iso: String, zone: TimelineZone) -> String {
        guard let date = zone.date(iso) else { return "Invalid Date" }
        return time(date, zone: zone)
    }

    public static func time(_ date: Date, zone: TimelineZone) -> String {
        let f = zone.fields(date)
        let h12 = f.hour % 12 == 0 ? 12 : f.hour % 12
        return "\(h12):\(pad2(f.minute)) \(f.hour < 12 ? "AM" : "PM")"
    }

    /// dates.ts `fmtHours`: `0h`, `1h`, `1.5h`, one decimal at most.
    public static func hours(_ minutes: Int) -> String {
        if minutes == 0 { return "0h" }
        return oneDecimal(Double(minutes) / 60) + "h"
    }

    /// dates.ts `fmtDuration`: `45m`, `2h`, `1h 30m`.
    public static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)m" }
        let h = minutes / 60
        let rem = minutes % 60
        return rem != 0 ? "\(h)h \(rem)m" : "\(h)h"
    }

    /// WeekTimeline.tsx `hourLabel`: `7a`, `12p`, `9p`.
    public static func hourLabel(_ h: Int) -> String {
        h == 0 ? "12a" : h < 12 ? "\(h)a" : h == 12 ? "12p" : "\(h - 12)p"
    }

    /// WeekTimeline.tsx `fmtGhostTime`: `9:15a` from minutes since midnight.
    public static func ghostTime(_ minutes: Int) -> String {
        let h24 = minutes / 60
        let m = minutes % 60
        let h12 = h24 % 12 == 0 ? 12 : h24 % 12
        return "\(h12):\(pad2(m))\(h24 < 12 ? "a" : "p")"
    }

    /// `String(Number(x.toFixed(1)))`: one decimal, a tie rounding away
    /// from zero on the double's exact value (JS), not to even (printf),
    /// and a trailing `.0` dropped. 15 min is `0.3`, not `0.2`.
    static func oneDecimal(_ x: Double) -> String {
        let negative = x < 0
        // Exact binary value, far more digits than a double carries.
        let digits = String(format: "%.60f", abs(x))
        guard let dot = digits.firstIndex(of: ".") else { return digits }
        var whole = Int(digits[digits.startIndex..<dot]) ?? 0
        let frac = Array(digits[digits.index(after: dot)...].utf8)
        var tenth = Int(frac[0] - 48)
        // `>= 5` on the next digit is exact: the expansion is not rounded.
        if frac[1] >= 53 { tenth += 1 }
        if tenth == 10 {
            tenth = 0
            whole += 1
        }
        let sign = negative && (whole != 0 || tenth != 0) ? "-" : ""
        return tenth == 0 ? "\(sign)\(whole)" : "\(sign)\(whole).\(tenth)"
    }
}
