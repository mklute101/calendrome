// No React source (the SPA places by drag or click only): free slots for
// "place this task" from the palette. Client-side arithmetic over the
// week payload the timeline already shows; the server is not asked.
// A category's window is a guideline: slots inside it come first, and
// one outside it is still offered, named as such.

import Foundation
import CalendromeKit

public struct SlotSuggestion: Sendable, Hashable, Identifiable {
    public var slot: PlaceSlot
    /// "Today · 2:00 PM – 3:30 PM"
    public var title: String
    /// "Fri Oct 16", or "Fri Oct 16 · outside your work hours"
    public var detail: String
    public var inWindow: Bool
    public var id: String { slot.startISO }
}

public enum SlotSuggester {
    public static let maxSuggestions = 6
    public static let perDay = 2
    public static let snap = 15
    /// When a category has no window of its own.
    public static let fallbackWindow = CategoryWindow(days: [1, 2, 3, 4, 5], start: "09:00", end: "17:00")
    /// The waking day a slot outside the window may fall in.
    static let dayStart = 7 * 60
    static let dayEnd = 22 * 60

    /// - Parameters:
    ///   - week: the unfiltered payload: a personal block still takes the
    ///     time, though its title is never shown.
    ///   - window: the task's category window.
    public static func suggest(
        durationMinutes: Int,
        week: WeekPayload,
        window: CategoryWindow?,
        now: Date,
        zone: ViewerZone = .current
    ) -> [SlotSuggestion] {
        let length = max(snap, durationMinutes)
        let window = window ?? fallbackWindow
        let today = zone.localISODate(now)
        let nowMinutes = zone.minutesOfDay(now)
        let days = (0..<7).map { ViewerZone.addDays(week.start, $0) }.filter { $0 >= today }
        let busy = busyIntervals(week, zone: zone)

        var inside: [SlotSuggestion] = []
        var outside: [SlotSuggestion] = []
        for day in days {
            let earliest = day == today ? roundUp(nowMinutes) : 0
            let taken = (busy[day] ?? []).sorted { $0.lowerBound < $1.lowerBound }
            // 0 = Sunday, as the server's windows count.
            let weekday = (ViewerZone.weekdayIndex(day) + 1) % 7
            if window.days.contains(weekday), let from = minutes(window.start), let to = minutes(window.end) {
                for start in gaps(from: max(from, earliest), to: to, taken: taken, length: length).prefix(perDay) {
                    if let s = suggestion(day: day, start: start, length: length, today: today, inWindow: true, zone: zone) {
                        inside.append(s)
                    }
                }
            }
            if let start = gaps(from: max(dayStart, earliest), to: dayEnd, taken: taken, length: length)
                .first(where: { start in !inside.contains { $0.slot.day == day && $0.slot.startISO == zone.localDateTimeISO(day, minutes: start) } }) {
                if let s = suggestion(day: day, start: start, length: length, today: today, inWindow: false, zone: zone),
                   !isInside(start, weekday: weekday, window: window) {
                    outside.append(s)
                }
            }
        }
        var out = Array(inside.prefix(maxSuggestions))
        // Always one way out of the window when there is room on the list.
        if out.count < maxSuggestions { out += outside.prefix(max(1, maxSuggestions - out.count - 2)) }
        return out.sorted { ($0.inWindow ? 0 : 1, $0.slot.startISO) < ($1.inWindow ? 0 : 1, $1.slot.startISO) }
    }

    static func isInside(_ start: Int, weekday: Int, window: CategoryWindow) -> Bool {
        guard window.days.contains(weekday), let from = minutes(window.start), let to = minutes(window.end) else { return false }
        return start >= from && start < to
    }

    /// The starts of the free gaps of at least `length` in `[from, to)`:
    /// the first fit of each gap.
    static func gaps(from: Int, to: Int, taken: [Range<Int>], length: Int) -> [Int] {
        var out: [Int] = []
        var cursor = roundUp(from)
        for interval in taken where interval.upperBound > cursor {
            if interval.lowerBound >= to { break }
            if interval.lowerBound - cursor >= length { out.append(cursor) }
            cursor = max(cursor, roundUp(interval.upperBound))
        }
        if to - cursor >= length { out.append(cursor) }
        return out
    }

    static func roundUp(_ value: Int) -> Int {
        (value + snap - 1) / snap * snap
    }

    /// `HH:MM` → minutes past midnight.
    static func minutes(_ clock: String) -> Int? {
        let parts = clock.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        return parts[0] * 60 + parts[1]
    }

    /// Per local day, the minute ranges something already claims:
    /// placements, planned habits, calendar events, blocked time.
    static func busyIntervals(_ week: WeekPayload, zone: ViewerZone) -> [String: [Range<Int>]] {
        var out: [String: [Range<Int>]] = [:]
        func add(_ startISO: String, _ endISO: String) {
            guard let start = zone.date(startISO), let end = zone.date(endISO), end > start else { return }
            var day = zone.localISODate(start)
            let lastDay = zone.localISODate(end.addingTimeInterval(-1))
            var from = zone.minutesOfDay(start)
            // A span over midnight claims the tail of one day and the head of the next.
            while day < lastDay {
                out[day, default: []].append(from..<1440)
                day = ViewerZone.addDays(day, 1)
                from = 0
            }
            let to = zone.minutesOfDay(end.addingTimeInterval(-1)) + 1
            if to > from { out[day, default: []].append(from..<to) }
        }
        for p in week.placements { add(p.startAt, p.endAt) }
        for hi in week.habitInstances where hi.status == .planned { add(hi.startAt, hi.endAt) }
        for ce in week.calendarEvents { add(ce.start, ce.end) }
        for a in week.availability where a.available == 0 { add(a.start, a.end) }
        return out
    }

    static func suggestion(
        day: String, start: Int, length: Int, today: String, inWindow: Bool, zone: ViewerZone
    ) -> SlotSuggestion? {
        guard let slot = PlaceSlot(day: day, startMinutes: start, zone: zone),
              let endISO = zone.localDateTimeISO(day, minutes: start + length)
        else { return nil }
        let dayWord: String
        if day == today { dayWord = ShellCopy.Palette.today }
        else if day == ViewerZone.addDays(today, 1) { dayWord = ShellCopy.Palette.tomorrow }
        else { dayWord = Format.dayName(day) }
        let date = "\(Format.dayName(day)) \(Format.date(day))"
        return SlotSuggestion(
            slot: slot,
            title: "\(dayWord) · \(slot.timeLabel) – \(Format.time(endISO, zone: zone))",
            detail: inWindow ? date : ShellCopy.Palette.outsideWindow(date),
            inWindow: inWindow
        )
    }
}
