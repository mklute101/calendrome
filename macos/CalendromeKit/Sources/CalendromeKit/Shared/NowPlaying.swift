// No React source: the "current block / next block" model behind the menu
// bar item, the notifications and the widgets. Derived from the same
// `/api/week` payload and the same category filter as the timeline.

import Foundation

public struct NowPlaying: Sendable, Hashable {
    public struct Block: Sendable, Hashable, Identifiable, Codable {
        public enum Kind: String, Sendable, Hashable, Codable {
            case placement, habit, meeting
        }

        /// Stable across refetches: `placement-12`, `habit-4`, `meeting-<id>`.
        public var id: String
        public var kind: Kind
        public var title: String
        public var projectID: String?
        /// The project's colour, as the timeline draws it (hex).
        public var color: String
        public var start: Date
        public var end: Date
        /// A placement or meeting already confirmed.
        public var isConfirmed: Bool

        public var durationMinutes: Int {
            Int((end.timeIntervalSince(start) / 60).rounded())
        }
    }

    /// The block the clock is inside, nil between blocks.
    public var current: Block?
    /// The first block starting after `now` (and after `current` started).
    public var next: Block?
    /// Every upcoming and running block, by start: what a notification
    /// scheduler iterates.
    public var upcoming: [Block]
    public var now: Date
    public var zone: ViewerZone

    public static let empty = NowPlaying(week: nil, meta: ProjectMeta(), now: Date(timeIntervalSince1970: 0))

    /// - Parameters:
    ///   - week: the `/api/week` payload of the week containing `now`
    ///     (unfiltered); nil while loading.
    ///   - view: the category view, work by default, so a menu bar on a
    ///     shared screen never names a personal block.
    public init(
        week: WeekPayload?,
        meta: ProjectMeta,
        view: CategoryView = .work,
        now: Date,
        zone: ViewerZone = .current
    ) {
        self.init(blocks: week.map { Self.blocks(in: $0, meta: meta, view: view, zone: zone) } ?? [], now: now, zone: zone)
    }

    /// From blocks already built and sorted (`blocks(in:)`): a widget
    /// timeline asks the same list at many instants.
    public init(blocks all: [Block], now: Date, zone: ViewerZone = .current) {
        self.now = now
        self.zone = zone
        upcoming = all.filter { $0.end > now }
        // Overlapping blocks: the one that started last is the one "on".
        current = upcoming.last { $0.start <= now }
        next = upcoming.first { $0.start > now }
    }

    /// Every block of the payload that claims the human's time, by start
    /// (ties: placement, habit, meeting). Skipped and completed habit
    /// instances, logged time and the agent lane are not blocks to be "in".
    public static func blocks(
        in week: WeekPayload,
        meta: ProjectMeta,
        view: CategoryView = .work,
        zone: ViewerZone = .current
    ) -> [Block] {
        let data = view.filter(week, meta: meta)
        var out: [(Int, Block)] = []
        for p in data.placements {
            guard let start = zone.date(p.startAt), let end = zone.date(p.endAt), end > start else { continue }
            out.append((0, Block(
                id: "placement-\(p.timeEntryID)", kind: .placement, title: WeekDays.label(p),
                projectID: p.projectID, color: meta.color(of: p.projectID),
                start: start, end: end, isConfirmed: p.status == .confirmed
            )))
        }
        for hi in data.habitInstances where hi.status == .planned {
            guard let start = zone.date(hi.startAt), let end = zone.date(hi.endAt), end > start else { continue }
            out.append((1, Block(
                id: "habit-\(hi.id)", kind: .habit, title: hi.habitTitle,
                projectID: hi.projectID, color: meta.color(of: hi.projectID),
                start: start, end: end, isConfirmed: false
            )))
        }
        for ce in data.calendarEvents {
            guard let start = zone.date(ce.start), let end = zone.date(ce.end), end > start else { continue }
            out.append((2, Block(
                id: "meeting-\(ce.id)", kind: .meeting, title: ce.summary,
                projectID: ce.projectID, color: meta.color(of: ce.projectID),
                start: start, end: end, isConfirmed: ce.status == .confirmed
            )))
        }
        return out
            .sorted { a, b in
                if a.1.start != b.1.start { return a.1.start < b.1.start }
                if a.0 != b.0 { return a.0 < b.0 }
                return a.1.id < b.1.id
            }
            .map(\.1)
    }

    // MARK: Derived figures

    /// Whole minutes left in the current block, rounded up; nil between blocks.
    public var minutesLeft: Int? {
        current.map { max(0, Int((($0.end.timeIntervalSince(now)) / 60).rounded(.up))) }
    }

    /// Whole minutes until the next block starts, rounded up.
    public var minutesUntilNext: Int? {
        next.map { max(0, Int((($0.start.timeIntervalSince(now)) / 60).rounded(.up))) }
    }

    /// True when the next block starts on the viewer's current local day.
    public var nextIsToday: Bool {
        guard let next else { return false }
        return zone.localISODate(next.start) == zone.localISODate(now)
    }

    /// 0...1 through the current block.
    public var progress: Double? {
        guard let current else { return nil }
        let total = current.end.timeIntervalSince(current.start)
        guard total > 0 else { return nil }
        return min(1, max(0, now.timeIntervalSince(current.start) / total))
    }

    // MARK: Lines (menu bar, widgets)

    /// `Deep work`, or nil between blocks.
    public var currentTitle: String? { current?.title }

    /// `25m left`
    public var currentDetail: String? {
        minutesLeft.map { "\(Format.duration($0)) left" }
    }

    /// `Next: Standup at 2:00 PM`; the weekday is added when it is not today.
    public var nextLine: String? {
        guard let next else { return nil }
        let time = Format.time(next.start, zone: zone)
        if nextIsToday { return "Next: \(next.title) at \(time)" }
        return "Next: \(next.title), \(Format.dayName(zone.localISODate(next.start))) \(time)"
    }

    /// The one-line menu bar title: the current block, else the next one
    /// when it is today, else nil (show only the icon).
    public var menuBarTitle: String? {
        if let current, let detail = currentDetail { return "\(current.title) · \(detail)" }
        if let next, nextIsToday { return "\(next.title) at \(Format.time(next.start, zone: zone))" }
        return nil
    }
}
