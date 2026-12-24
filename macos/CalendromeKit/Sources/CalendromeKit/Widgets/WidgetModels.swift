// No React source: the view-ready models of the three widgets. A widget
// view draws one of these and nothing else, so everything it shows is
// testable here, outside the extension.

import Foundation

/// WidgetKit's families, without WidgetKit.
public enum WidgetSize: String, Sendable, Hashable, CaseIterable {
    case small, medium, large
}

public struct WidgetBlockRow: Sendable, Hashable, Identifiable {
    public enum Phase: String, Sendable, Hashable {
        case past, current, upcoming
    }

    public var id: String
    public var title: String
    /// The project's colour (hex).
    public var color: String
    public var kind: NowPlaying.Block.Kind
    public var start: Date
    public var end: Date
    /// "10:00 AM"
    public var startLabel: String
    /// "10:00 AM – 11:30 AM"
    public var timeRange: String
    /// "1h 30m"
    public var duration: String
    public var phase: Phase
    public var isConfirmed: Bool

    public init(_ block: NowPlaying.Block, now: Date, zone: ViewerZone) {
        id = block.id
        title = block.title
        color = block.color
        kind = block.kind
        start = block.start
        end = block.end
        startLabel = Format.time(block.start, zone: zone)
        timeRange = Copy.Widget.range(startLabel, Format.time(block.end, zone: zone))
        duration = Format.duration(block.durationMinutes)
        phase = block.end <= now ? .past : (block.start <= now ? .current : .upcoming)
        isConfirmed = block.isConfirmed
    }
}

/// "Now & Next": the block the clock is in, else the next one today.
public struct NowNextWidgetModel: Sendable, Hashable {
    public enum State: String, Sendable, Hashable {
        /// Inside a block.
        case current
        /// Between blocks, another one starts today.
        case upNext
        /// Nothing more today.
        case free
        /// No snapshot, or one for a week that is over.
        case noData
    }

    public var state: State
    /// "Now", "Up next", "Free"
    public var eyebrow: String
    public var title: String
    /// "25m left", "at 10:00 AM", "to load this week"
    public var detail: String?
    /// "until 11:30 AM", "1h 30m"
    public var footnote: String?
    /// 0...1 through the current block.
    public var progress: Double?
    public var color: String?
    /// The block in the headline.
    public var primary: WidgetBlockRow?
    /// The block after it.
    public var following: WidgetBlockRow?
    /// "Then LUXE: handoff notes at 1:00 PM", "Standup, Mon 9:00 AM"
    public var followingLine: String?
    /// Under the following block: "1h 30m", or "Sat · 1h 30m" on another day.
    public var followingMeta: String?
    public var link: String

    public init(data: WidgetData?, view: CategoryView = .work, now: Date, zone: ViewerZone = .current) {
        self.init(blocks: data.flatMap { $0.covers(now, zone: zone) ? $0.blocks(view: view, zone: zone) : nil }, now: now, zone: zone)
    }

    /// - Parameter blocks: nil when there is nothing to show at all.
    public init(blocks: [NowPlaying.Block]?, now: Date, zone: ViewerZone = .current) {
        link = WidgetLinks.week
        guard let blocks else {
            state = .noData
            eyebrow = Copy.TopBar.brand
            title = Copy.Widget.openTitle
            detail = Copy.Widget.openDetail
            return
        }
        let playing = NowPlaying(blocks: blocks, now: now, zone: zone)
        func row(_ block: NowPlaying.Block?) -> WidgetBlockRow? {
            block.map { WidgetBlockRow($0, now: now, zone: zone) }
        }
        func line(_ block: NowPlaying.Block?) -> String? {
            guard let block else { return nil }
            let time = Format.time(block.start, zone: zone)
            let day = zone.localISODate(block.start)
            return day == zone.localISODate(now)
                ? Copy.Widget.thenLine(block.title, time)
                : Copy.Widget.laterLine(block.title, Format.dayName(day), time)
        }
        func meta(_ block: NowPlaying.Block?) -> String? {
            guard let block else { return nil }
            let length = Format.duration(block.durationMinutes)
            let day = zone.localISODate(block.start)
            return day == zone.localISODate(now) ? length : Copy.Widget.dayAndDuration(Format.dayName(day), length)
        }
        if let current = playing.current {
            state = .current
            eyebrow = Copy.Widget.now
            title = current.title
            detail = playing.minutesLeft.map { Copy.Widget.left(Format.duration($0)) }
            footnote = Copy.Widget.until(Format.time(current.end, zone: zone))
            progress = playing.progress
            color = current.color
            primary = row(current)
            following = row(playing.next)
            followingLine = line(playing.next)
            followingMeta = meta(playing.next)
        } else if let next = playing.next, playing.nextIsToday {
            state = .upNext
            eyebrow = Copy.Widget.upNext
            title = next.title
            detail = Copy.Widget.at(Format.time(next.start, zone: zone))
            footnote = Format.duration(next.durationMinutes)
            color = next.color
            primary = row(next)
            let after = playing.upcoming.first { $0.start > next.start }
            following = row(after)
            followingLine = line(after)
            followingMeta = meta(after)
        } else {
            state = .free
            eyebrow = Copy.Widget.free
            title = blocks.contains { zone.localISODate($0.start) == zone.localISODate(now) }
                ? Copy.Widget.nothingElseToday : Copy.Widget.nothingScheduled
            following = row(playing.next)
            followingLine = line(playing.next)
            followingMeta = meta(playing.next)
        }
    }
}

/// "Today": the day's blocks in order, the ones still ahead first in line
/// for the rows a family has room for.
public struct TodayWidgetModel: Sendable, Hashable {
    /// "Fri, Oct 16"
    public var dayLabel: String
    /// "5 blocks · 6.5h"; nil on an empty day.
    public var summary: String?
    public var rows: [WidgetBlockRow]
    /// "+2 more": blocks after the last row shown.
    public var moreText: String?
    public var emptyText: String?
    public var hasData: Bool
    public var link: String

    public static func capacity(_ size: WidgetSize) -> Int {
        switch size {
        case .small: 2
        case .medium: 4
        case .large: 8
        }
    }

    public init(data: WidgetData?, view: CategoryView = .work, now: Date, zone: ViewerZone = .current, size: WidgetSize = .medium) {
        self.init(
            blocks: data.flatMap { $0.covers(now, zone: zone) ? $0.blocks(view: view, zone: zone) : nil },
            now: now, zone: zone, size: size
        )
    }

    public init(blocks: [NowPlaying.Block]?, now: Date, zone: ViewerZone = .current, size: WidgetSize = .medium) {
        let today = zone.localISODate(now)
        dayLabel = Copy.Widget.dayLabel(Format.dayName(today), Format.date(today))
        link = WidgetLinks.week
        guard let blocks else {
            hasData = false
            rows = []
            emptyText = Copy.Widget.openTitle
            return
        }
        hasData = true
        let all = blocks
            .filter { zone.localISODate($0.start) == today }
            .map { WidgetBlockRow($0, now: now, zone: zone) }
        guard !all.isEmpty else {
            rows = []
            emptyText = Copy.Widget.nothingToday
            return
        }
        let minutes = all.reduce(0) { $0 + Int(($1.end.timeIntervalSince($1.start) / 60).rounded()) }
        summary = Copy.Widget.blockCount(all.count, Format.hours(minutes))
        // Start at the first block not over yet, pulled back so the rows
        // are never left half empty at the end of the day.
        let capacity = Self.capacity(size)
        let firstOpen = all.firstIndex { $0.phase != .past } ?? all.count
        let start = max(0, min(firstOpen, all.count - capacity))
        rows = Array(all[start..<min(all.count, start + capacity)])
        let hidden = all.count - (start + rows.count)
        moreText = hidden > 0 ? Copy.Widget.more(hidden) : nil
    }
}

/// "Budgets": the envelope rail's rows, as many as the family holds.
public struct BudgetsWidgetModel: Sendable, Hashable {
    public var title: String
    /// "Oct 12 – Oct 18"
    public var weekLabel: String
    /// "To assign 8h" / "Overcommitted 2h"
    public var supplyText: String?
    public var isOvercommitted: Bool
    public var rows: [RailRowModel]
    public var moreText: String?
    public var emptyText: String?
    public var hasData: Bool
    public var link: String

    public static func capacity(_ size: WidgetSize) -> Int {
        switch size {
        case .small: 3
        case .medium: 4
        case .large: 10
        }
    }

    public init(data: WidgetData?, view: CategoryView = .work, now: Date, zone: ViewerZone = .current, size: WidgetSize = .medium) {
        title = Copy.Widget.budgets
        guard let data, data.isCurrentWeek(now, zone: zone) else {
            hasData = false
            weekLabel = Format.weekRange(zone.monday(of: now))
            isOvercommitted = false
            rows = []
            emptyText = Copy.Widget.openTitle
            link = WidgetLinks.budget(week: nil)
            return
        }
        hasData = true
        weekLabel = Format.weekRange(data.weekStart)
        link = WidgetLinks.budget(week: data.weekStart)
        let rail = data.rail(view: view)
        supplyText = rail.supply == nil ? nil : rail.stripText
        isOvercommitted = rail.isOvercommitted
        let all = rail.groups.flatMap(\.rows)
        let capacity = Self.capacity(size)
        // Short of room, projects (the caps) stay and their goals and
        // habits go first.
        var shown = all
        if shown.count > capacity {
            let projects = shown.filter { !$0.isSub }
            if !projects.isEmpty { shown = projects }
        }
        rows = Array(shown.prefix(capacity))
        let hidden = all.count - rows.count
        moreText = hidden > 0 ? Copy.Widget.more(hidden) : nil
        emptyText = all.isEmpty ? rail.emptyText : nil
    }
}

/// The `calendrome://` links a widget opens (`DeepLink` parses them).
public enum WidgetLinks {
    public static let week = "calendrome://week"

    public static func budget(week: String?) -> String {
        week.map { "calendrome://budget?week=\($0)" } ?? "calendrome://budget"
    }
}
