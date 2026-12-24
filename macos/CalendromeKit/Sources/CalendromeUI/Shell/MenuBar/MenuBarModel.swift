// No React source: what the menu bar item shows, from Kit's `NowPlaying`.
// The category view has already been applied there, so in the work view
// a personal block never reaches the title or the list.

import Foundation
import CalendromeKit

public struct MenuBarModel: Sendable, Hashable {
    public struct Row: Sendable, Hashable, Identifiable {
        public var id: String
        public var title: String
        /// "2:00 PM – 3:30 PM"
        public var time: String
        /// "2:00 PM": the agenda's column.
        public var startTime: String
        /// "25m left", "in 40m", or the length.
        public var detail: String
        public var color: String
        public var kind: NowPlaying.Block.Kind
        public var isConfirmed: Bool

        public var symbol: String {
            switch kind {
            case .placement: isConfirmed ? "checkmark.circle.fill" : "circle"
            case .habit: "repeat"
            case .meeting: "person.2"
            }
        }
    }

    /// The longest block title the menu bar spends room on.
    public static let maxTitle = 24
    public static let maxLater = 6

    /// The status item's text; nil shows the icon alone.
    public var label: String?
    public var dayLine: String
    public var current: Row?
    /// 0...1 through the current block.
    public var progress: Double?
    public var next: Row?
    /// "Tomorrow"-style prefix when the next block is not today.
    public var nextIsToday: Bool
    public var later: [Row]
    /// The block the quick actions act on: the current one, else the next one today.
    public var focus: NowPlaying.Block?
    /// What to say when nothing is on.
    public var freeTitle: String
    public var freeDetail: String

    public init(playing: NowPlaying) {
        let zone = playing.zone
        let today = zone.localISODate(playing.now)
        dayLine = "\(Format.dayName(today)) \(Format.date(today))"

        func range(_ block: NowPlaying.Block) -> String {
            "\(Format.time(block.start, zone: zone)) – \(Format.time(block.end, zone: zone))"
        }
        func row(_ block: NowPlaying.Block, detail: String) -> Row {
            Row(
                id: block.id, title: block.title, time: range(block),
                startTime: Format.time(block.start, zone: zone), detail: detail,
                color: block.color, kind: block.kind, isConfirmed: block.isConfirmed
            )
        }

        current = playing.current.map { row($0, detail: playing.currentDetail ?? "") }
        progress = playing.progress
        nextIsToday = playing.nextIsToday
        next = playing.next.map { block in
            let wait = playing.minutesUntilNext ?? 0
            let detail = playing.nextIsToday
                ? ShellCopy.MenuBar.startsIn(Format.duration(wait))
                : Format.dayName(zone.localISODate(block.start))
            return row(block, detail: detail)
        }
        later = playing.upcoming
            .filter { $0.id != playing.current?.id && $0.id != playing.next?.id }
            .filter { $0.start > playing.now && zone.localISODate($0.start) == today }
            .prefix(Self.maxLater)
            .map { row($0, detail: Format.duration($0.durationMinutes)) }
        focus = playing.current ?? (playing.nextIsToday ? playing.next : nil)

        if let next = playing.next, playing.nextIsToday {
            freeTitle = ShellCopy.MenuBar.freeUntil(Format.time(next.start, zone: zone))
            freeDetail = ""
        } else {
            freeTitle = ShellCopy.MenuBar.free
            freeDetail = ShellCopy.MenuBar.freeDetail
        }

        // Kit words the line; only the title is shortened here.
        if let line = playing.menuBarTitle, let block = playing.current ?? playing.next, line.hasPrefix(block.title) {
            label = Self.shorten(block.title) + line.dropFirst(block.title.count)
        } else {
            label = playing.menuBarTitle
        }
    }

    public static func shorten(_ title: String, to limit: Int = MenuBarModel.maxTitle) -> String {
        guard title.count > limit else { return title }
        return title.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…"
    }
}
