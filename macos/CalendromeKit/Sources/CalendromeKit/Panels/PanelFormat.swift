// Port of src/gui/app/lib/dates.ts, plus the JavaScript number semantics
// (toFixed, Math.round, Number -> string) the SPA's labels depend on.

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

/// A wall-clock instant as the SPA's `new Date(string)` reads it.
public enum PanelInstant {
    /// Parses `YYYY-MM-DD` (UTC midnight, as JS), a full timestamp with `Z` or
    /// an offset, or a zoneless date-time (local time in `timeZone`, as JS).
    public static func date(from string: String, timeZone: TimeZone = .current) -> Date? {
        if let date = CanonicalUTC.date(from: string) { return date }
        let chars = Array(string.utf8)
        func number(_ from: Int, _ count: Int) -> Int? {
            guard from + count <= chars.count else { return nil }
            var value = 0
            for c in chars[from..<(from + count)] {
                guard c >= 48, c <= 57 else { return nil }
                value = value * 10 + Int(c) - 48
            }
            return value
        }
        guard chars.count >= 10, chars[4] == 45, chars[7] == 45,
              let year = number(0, 4), let month = number(5, 2), let day = number(8, 2)
        else { return nil }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        var zone: TimeZone? = TimeZone(identifier: "UTC")
        var index = 10
        if chars.count > 10 {
            guard chars[10] == 84 || chars[10] == 116 || chars[10] == 32,
                  let hour = number(11, 2), chars.count >= 16, chars[13] == 58, let minute = number(14, 2)
            else { return nil }
            components.hour = hour
            components.minute = minute
            index = 16
            if index < chars.count, chars[index] == 58 {
                guard let second = number(index + 1, 2) else { return nil }
                components.second = second
                index += 3
                if index < chars.count, chars[index] == 46 {
                    var end = index + 1
                    while end < chars.count, chars[end] >= 48, chars[end] <= 57 { end += 1 }
                    let digits = String(decoding: chars[(index + 1)..<end], as: UTF8.self)
                    if let fraction = Double("0." + digits) {
                        components.nanosecond = Int(fraction * 1_000_000_000)
                    }
                    index = end
                }
            }
            if index == chars.count {
                zone = timeZone // zoneless date-time: local
            } else if chars[index] == 90 || chars[index] == 122 {
                guard index + 1 == chars.count else { return nil }
            } else if chars[index] == 43 || chars[index] == 45 {
                let sign = chars[index] == 45 ? -1 : 1
                guard let hours = number(index + 1, 2) else { return nil }
                var minutes = 0
                var rest = index + 3
                if rest < chars.count, chars[rest] == 58 { rest += 1 }
                if rest < chars.count {
                    guard let m = number(rest, 2), rest + 2 == chars.count else { return nil }
                    minutes = m
                }
                zone = TimeZone(secondsFromGMT: sign * (hours * 3600 + minutes * 60))
            } else {
                return nil
            }
        }
        guard let zone else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        guard let date = calendar.date(from: components) else { return nil }
        // Reject a rolled-over date (Feb 31), which JS reports as Invalid Date.
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        guard back.year == year, back.month == month, back.day == day else { return nil }
        return date
    }
}

/// Local-timezone date math and the label formats of lib/dates.ts.
/// Every function takes the viewer's time zone; the SPA uses the browser's.
public enum PanelFormat {
    /// `DAYS`
    public static let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static func iso(_ year: Int, _ month: Int, _ day: Int) -> String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    static func parts(_ dateString: String) -> (year: Int, month: Int, day: Int)? {
        let pieces = dateString.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard pieces.count == 3 else { return nil }
        return (pieces[0], pieces[1], pieces[2])
    }

    /// `localISODate`
    public static func localISODate(_ date: Date, timeZone: TimeZone = .current) -> String {
        let c = calendar(timeZone).dateComponents([.year, .month, .day], from: date)
        return iso(c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// `getMonday`: the Monday of the local week holding `date` (Sunday belongs to the week before).
    public static func getMonday(_ date: Date, timeZone: TimeZone = .current) -> String {
        mondayOf(localISODate(date, timeZone: timeZone)) ?? localISODate(date, timeZone: timeZone)
    }

    /// The Monday of the week holding a `YYYY-MM-DD` day; nil for an impossible date.
    public static func mondayOf(_ dateString: String) -> String? {
        guard let p = parts(dateString) else { return nil }
        let utc = calendar(TimeZone(identifier: "UTC")!)
        guard let date = utc.date(from: DateComponents(year: p.year, month: p.month, day: p.day, hour: 12)) else { return nil }
        let back = utc.dateComponents([.year, .month, .day, .weekday], from: date)
        guard back.month == p.month, back.day == p.day else { return nil }
        let dow = (back.weekday ?? 1) - 1 // 0 = Sunday, as Date.getDay()
        return addDays(dateString, dow == 0 ? -6 : 1 - dow)
    }

    /// `addDays`: calendar-day arithmetic on a `YYYY-MM-DD` string.
    public static func addDays(_ dateString: String, _ n: Int) -> String {
        guard let p = parts(dateString) else { return dateString }
        let utc = calendar(TimeZone(identifier: "UTC")!)
        guard let date = utc.date(from: DateComponents(year: p.year, month: p.month, day: p.day + n, hour: 12)) else { return dateString }
        let c = utc.dateComponents([.year, .month, .day], from: date)
        return iso(c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// 0 = Monday ... 6 = Sunday for a `YYYY-MM-DD` day.
    public static func weekdayIndex(_ dateString: String) -> Int {
        guard let p = parts(dateString) else { return 0 }
        let utc = calendar(TimeZone(identifier: "UTC")!)
        guard let date = utc.date(from: DateComponents(year: p.year, month: p.month, day: p.day, hour: 12)) else { return 0 }
        return ((utc.component(.weekday, from: date) - 1) + 6) % 7
    }

    /// `DAYS[...]` for a day string: "Mon".
    public static func dayName(_ dateString: String) -> String {
        days[weekdayIndex(dateString)]
    }

    /// `fmtDate`: "Oct 12".
    public static func date(_ dateString: String) -> String {
        guard let p = parts(dateString), (1...12).contains(p.month) else { return dateString }
        return "\(months[p.month - 1]) \(p.day)"
    }

    /// `fmtTime`: "9:05 AM" in the viewer's zone. The browser separates the
    /// period with U+202F; a plain space is used here.
    public static func time(_ iso: String, timeZone: TimeZone = .current) -> String {
        guard let date = PanelInstant.date(from: iso, timeZone: timeZone) else { return "Invalid Date" }
        return time(date, timeZone: timeZone)
    }

    public static func time(_ date: Date, timeZone: TimeZone = .current) -> String {
        let c = calendar(timeZone).dateComponents([.hour, .minute], from: date)
        let hour = c.hour ?? 0
        let h12 = hour % 12 == 0 ? 12 : hour % 12
        return String(format: "%d:%02d %@", h12, c.minute ?? 0, hour < 12 ? "AM" : "PM")
    }

    /// `fmtHours`: "0h", "1.5h", "10h".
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

    /// `localDateTimeIso` companion for labels: the instant of a local day + minutes.
    public static func localInstant(day: String, minutes: Int, timeZone: TimeZone = .current) -> Date? {
        guard let p = parts(day) else { return nil }
        return calendar(timeZone).date(from: DateComponents(year: p.year, month: p.month, day: p.day, hour: 0, minute: minutes))
    }

    /// Week label of the budget and insights headers: "Oct 12 – Oct 18".
    public static func weekRange(_ weekStart: String) -> String {
        "\(date(weekStart)) – \(date(addDays(weekStart, 6)))"
    }
}
