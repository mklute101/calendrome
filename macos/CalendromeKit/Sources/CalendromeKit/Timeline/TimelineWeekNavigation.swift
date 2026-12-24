// Port of the week navigation in src/gui/app/components/WeekView.tsx
// (gotoWeek, gotoToday, the week label) over src/gui/app/lib/dates.ts.
// A week is its Monday as `YYYY-MM-DD`; the server bounds it.

import Foundation

public enum TimelineWeekNavigation {
    /// `getMonday(new Date())`: the viewer's current week.
    public static func today(now: Date, zone: TimelineZone = .current) -> String {
        zone.monday(of: now)
    }

    /// `addDays(weekStart, -7)`.
    public static func previous(_ weekStart: String) -> String {
        TimelineZone.addDays(weekStart, -7)
    }

    /// `addDays(weekStart, 7)`.
    public static func next(_ weekStart: String) -> String {
        TimelineZone.addDays(weekStart, 7)
    }

    /// `Oct 12 – Oct 18` from the payload's own `start` and `end`.
    public static func label(start: String, end: String) -> String {
        "\(TimelineFormat.date(start)) – \(TimelineFormat.date(end))"
    }

    public static func label(_ payload: WeekPayload) -> String {
        label(start: payload.start, end: payload.end)
    }
}
