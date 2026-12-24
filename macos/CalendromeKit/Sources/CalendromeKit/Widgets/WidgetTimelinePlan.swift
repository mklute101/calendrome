// No React source: when a widget's picture changes. WidgetKit renders one
// entry per date ahead of time, so the dates are the block boundaries,
// plus each minute a "25m left" figure changes; the reload date is when
// the extension should look at the data again.

import Foundation

public struct WidgetTimelinePlan: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable {
        /// Changes at every boundary and every minute inside a block.
        case nowNext
        /// Changes at every boundary and at midnight.
        case today
        /// Changes only when the data does.
        case budgets
    }

    /// When to render: `now` first, ascending, no duplicates.
    public var entryDates: [Date]
    /// When WidgetKit should ask for a new timeline.
    public var reloadAfter: Date

    /// How far ahead entries are laid out. Longer than `refresh`, so a
    /// reload the system delays still finds the right picture.
    public static let coverage: TimeInterval = 4 * 3600
    /// How often the data is looked at again when nothing forces it
    /// sooner. The app reloads the timelines itself on every change it
    /// sees; this covers changes made while it is not running.
    public static let refresh: TimeInterval = 30 * 60
    public static let maxEntries = 240

    public init(
        kind: Kind,
        blocks: [NowPlaying.Block],
        now: Date,
        zone: ViewerZone = .current,
        coverage: TimeInterval = WidgetTimelinePlan.coverage,
        refresh: TimeInterval = WidgetTimelinePlan.refresh,
        maxEntries: Int = WidgetTimelinePlan.maxEntries
    ) {
        let horizon = now.addingTimeInterval(coverage)
        var dates: Set<Date> = []
        if kind != .budgets {
            for block in blocks where block.end > now && block.start <= horizon {
                if block.start > now { dates.insert(block.start) }
                if block.end <= horizon { dates.insert(block.end) }
                guard kind == .nowNext else { continue }
                // Minutes left is rounded up, so it steps down at each
                // whole minute before the end.
                var tick = block.end.addingTimeInterval(-60)
                let floor = max(now, block.start)
                while tick > floor {
                    if tick <= horizon { dates.insert(tick) }
                    tick = tick.addingTimeInterval(-60)
                }
            }
            if let midnight = Self.nextMidnight(after: now, zone: zone), midnight <= horizon {
                dates.insert(midnight)
            }
        }
        var sorted = [now] + dates.sorted()
        var reload = now.addingTimeInterval(refresh)
        if sorted.count > maxEntries {
            sorted = Array(sorted.prefix(maxEntries))
            // Out of entries before the refresh: come back when they end.
            if let last = sorted.last { reload = min(reload, last.addingTimeInterval(60)) }
        }
        entryDates = sorted
        reloadAfter = reload
    }

    static func nextMidnight(after date: Date, zone: ViewerZone) -> Date? {
        zone.instant(day: ViewerZone.addDays(zone.localISODate(date), 1), minutes: 0)
    }
}
