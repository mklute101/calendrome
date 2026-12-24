// Port of the JS `Date` behaviour the SPA relies on, plus
// src/gui/app/lib/dates.ts (localISODate, getMonday, addDays) and the
// timestamp builders in src/gui/app/lib/geometry.ts (localDateTimeIso,
// resizeEndIso). The SPA reads every instant in the viewer's local zone;
// here that zone is explicit so tests can pin it. No week or category
// timezone math: the server owns that.

import Foundation

/// The viewer's wall clock: what `new Date(x).getHours()` is in the SPA.
public struct ViewerZone: Sendable, Hashable {
    public var timeZone: TimeZone

    public init(_ timeZone: TimeZone = .current) {
        self.timeZone = timeZone
    }

    /// The viewer's current zone (the SPA's only option).
    public static var current: ViewerZone { ViewerZone(.current) }

    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        return c
    }

    // MARK: Parsing (`new Date(string)`)

    /// Parses like `new Date(string)`: `Z` or an offset is an instant, a
    /// zoneless date-time is local wall-clock time, a date alone is UTC
    /// midnight. Nil is JS's Invalid Date.
    public func date(_ string: String) -> Date? {
        guard let p = ParsedStamp(string) else { return nil }
        if let offset = p.offsetSeconds {
            return Date(timeIntervalSince1970: p.utcSeconds - Double(offset))
        }
        if p.dateOnly { return Date(timeIntervalSince1970: p.utcSeconds) }
        var c = DateComponents()
        c.year = p.year; c.month = p.month; c.day = p.day
        c.hour = p.hour; c.minute = p.minute; c.second = p.second
        guard let base = calendar.date(from: c) else { return nil }
        return base.addingTimeInterval(p.fraction)
    }

    // MARK: Local fields

    struct Fields: Sendable, Hashable {
        var year: Int, month: Int, day: Int, hour: Int, minute: Int
        /// JS `getDay()`: 0 = Sunday.
        var weekday: Int
    }

    func fields(_ date: Date) -> Fields {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: date)
        return Fields(
            year: c.year ?? 1970, month: c.month ?? 1, day: c.day ?? 1,
            hour: c.hour ?? 0, minute: c.minute ?? 0, weekday: (c.weekday ?? 1) - 1
        )
    }

    /// dates.ts `localISODate`: the local calendar day, `YYYY-MM-DD`.
    public func localISODate(_ date: Date) -> String {
        let f = fields(date)
        return Civil.string(year: f.year, month: f.month, day: f.day)
    }

    /// weekdays.ts `localDay`: the local calendar day of a timestamp.
    public func localDay(_ iso: String) -> String? {
        date(iso).map(localISODate)
    }

    /// weekdays.ts `minutesOfDay`: `getHours() * 60 + getMinutes()`.
    public func minutesOfDay(_ date: Date) -> Int {
        let f = fields(date)
        return f.hour * 60 + f.minute
    }

    public func minutesOfDay(_ iso: String) -> Int? {
        date(iso).map { minutesOfDay($0) }
    }

    /// `getHours() + getMinutes() / 60`, the SPA's fractional hour.
    public func hoursOfDay(_ date: Date) -> Double {
        let f = fields(date)
        return Double(f.hour) + Double(f.minute) / 60
    }

    /// useTimelineDrag.ts `dayIndexOfIso`: Mon = 0 ... Sun = 6, from the
    /// instant's own local weekday.
    public func dayIndex(_ iso: String) -> Int? {
        guard let d = date(iso) else { return nil }
        let dow = fields(d).weekday
        return dow == 0 ? 6 : dow - 1
    }

    // MARK: Week navigation (dates.ts)

    /// dates.ts `getMonday`: the Monday of the local week holding `date`.
    public func monday(of date: Date) -> String {
        let f = fields(date)
        let diff = f.weekday == 0 ? -6 : 1 - f.weekday
        return Civil.addDays(year: f.year, month: f.month, day: f.day, diff)
    }

    /// dates.ts `addDays`: calendar-day arithmetic on a `YYYY-MM-DD`.
    /// A string that is not a date comes back unchanged.
    public static func addDays(_ dateStr: String, _ n: Int) -> String {
        guard let (y, m, d) = Civil.parse(dateStr) else { return dateStr }
        return Civil.addDays(year: y, month: m, day: d, n)
    }

    /// The Monday of the week holding a `YYYY-MM-DD` day; nil when the
    /// string is not a date.
    public static func mondayOf(_ dateStr: String) -> String? {
        let day = String(dateStr.prefix(10))
        // A rolled-over day (Feb 31) is not a date.
        guard let (y, m, d) = Civil.parse(day),
              Civil.fromDays(Civil.days(year: y, month: m, day: d)) == (y, m, d) else { return nil }
        return addDays(day, -weekdayIndex(day))
    }

    /// 0 = Monday ... 6 = Sunday for a `YYYY-MM-DD` day; 0 when it is not a date.
    public static func weekdayIndex(_ dateStr: String) -> Int {
        guard let (y, m, d) = Civil.parse(String(dateStr.prefix(10))) else { return 0 }
        // 1970-01-01 was a Thursday (index 3).
        return ((Civil.days(year: y, month: m, day: d) + 3) % 7 + 7) % 7
    }

    // MARK: Building timestamps (geometry.ts)

    /// The instant of local `dateStr` at `minutes` since midnight.
    public func instant(day dateStr: String, minutes: Int) -> Date? {
        guard let (y, m, d) = Civil.parse(dateStr) else { return nil }
        var c = DateComponents()
        c.year = y; c.month = m; c.day = d
        c.hour = Int((Double(minutes) / 60).rounded(.down))
        c.minute = minutes % 60
        return calendar.date(from: c)
    }

    /// geometry.ts `localDateTimeIso`: local `dateStr` at `minutes` since
    /// midnight, as `toISOString()` writes it. Minutes past 24h roll into
    /// the next day, as the JS Date constructor does.
    public func localDateTimeISO(_ dateStr: String, minutes: Int) -> String? {
        instant(day: dateStr, minutes: minutes).map(Self.isoString)
    }

    /// geometry.ts `resizeEndIso` (#181): the block's own start instant plus
    /// the new duration. Never derived from the UTC date of `start_at`.
    public func resizeEndISO(startAt: String, durationMinutes: Int) -> String? {
        guard let start = date(startAt) else { return nil }
        return Self.isoString(start.addingTimeInterval(Double(durationMinutes) * 60))
    }

    /// `Date.prototype.toISOString()`: UTC, millisecond precision.
    public static func isoString(_ date: Date) -> String {
        let ms = Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
        let dayMs: Int64 = 86_400_000
        let days = Int((Double(ms) / Double(dayMs)).rounded(.down))
        let rem = Int(ms - Int64(days) * dayMs)
        let (y, m, d) = Civil.fromDays(days)
        return Civil.string(year: y, month: m, day: d)
            + "T" + pad2(rem / 3_600_000) + ":" + pad2(rem / 60_000 % 60) + ":" + pad2(rem / 1000 % 60)
            + "." + String(format: "%03d", rem % 1000) + "Z"
    }
}

func pad2(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }

/// Proleptic Gregorian day arithmetic, zone-free.
enum Civil {
    static func parse(_ s: String) -> (Int, Int, Int)? {
        let parts = s.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        return (y, m, d)
    }

    static func string(year: Int, month: Int, day: Int) -> String {
        String(format: "%04d", year) + "-" + pad2(month) + "-" + pad2(day)
    }

    static func addDays(year: Int, month: Int, day: Int, _ n: Int) -> String {
        let (y, m, d) = fromDays(days(year: year, month: month, day: day) + n)
        return string(year: y, month: m, day: d)
    }

    /// Days since 1970-01-01.
    static func days(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    static func fromDays(_ z0: Int) -> (Int, Int, Int) {
        let z = z0 + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
    }
}

/// The timestamp shapes the server and the SPA's tests produce:
/// `YYYY-MM-DD`, `YYYY-MM-DD[T ]HH:MM[:SS[.fff]]`, then `Z`, `+HH:MM` or nothing.
struct ParsedStamp {
    var year = 0, month = 0, day = 0, hour = 0, minute = 0, second = 0
    var fraction = 0.0
    var dateOnly = true
    /// Nil when the string names no zone.
    var offsetSeconds: Int?

    /// Seconds since the epoch reading the fields as UTC.
    var utcSeconds: Double {
        Double(Civil.days(year: year, month: month, day: day)) * 86_400
            + Double(hour * 3600 + minute * 60 + second) + fraction
    }

    init?(_ string: String) {
        let s = Array(string.utf8)
        var i = 0
        func digits(_ n: Int) -> Int? {
            guard i + n <= s.count else { return nil }
            var v = 0
            for k in 0..<n {
                let c = s[i + k]
                guard c >= 48, c <= 57 else { return nil }
                v = v * 10 + Int(c - 48)
            }
            return v
        }
        func eat(_ ch: Character) -> Bool {
            guard i < s.count, s[i] == ch.asciiValue else { return false }
            i += 1
            return true
        }
        guard let y = digits(4) else { return nil }
        i += 4
        guard eat("-"), let mo = digits(2) else { return nil }
        i += 2
        guard eat("-"), let d = digits(2) else { return nil }
        i += 2
        guard (1...12).contains(mo), (1...31).contains(d) else { return nil }
        year = y; month = mo; day = d
        if i == s.count {
            offsetSeconds = 0
            return
        }
        guard eat("T") || eat(" "), let h = digits(2) else { return nil }
        i += 2
        guard eat(":"), let mi = digits(2) else { return nil }
        i += 2
        dateOnly = false
        hour = h; minute = mi
        if eat(":") {
            guard let sec = digits(2) else { return nil }
            i += 2
            second = sec
            if eat(".") {
                var scale = 0.1
                var seen = false
                while i < s.count, s[i] >= 48, s[i] <= 57 {
                    fraction += Double(s[i] - 48) * scale
                    scale /= 10
                    i += 1
                    seen = true
                }
                guard seen else { return nil }
            }
        }
        guard h <= 24, mi <= 59, second <= 59 else { return nil }
        if i == s.count { return }
        if eat("Z") {
            offsetSeconds = 0
        } else {
            let sign: Int
            if eat("+") { sign = 1 } else if eat("-") { sign = -1 } else { return nil }
            guard let oh = digits(2) else { return nil }
            i += 2
            _ = eat(":")
            guard let om = digits(2) else { return nil }
            i += 2
            offsetSeconds = sign * (oh * 3600 + om * 60)
        }
        guard i == s.count else { return nil }
    }
}
