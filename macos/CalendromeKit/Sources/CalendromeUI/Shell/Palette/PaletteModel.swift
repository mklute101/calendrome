// No React source: the command palette's rows and their ranking. Pure:
// the view feeds it the registry's commands and the store's tasks.

import Foundation
import CalendromeKit

/// Fuzzy match: every query character in order. Higher is better; nil
/// is no match.
public enum PaletteRanker {
public static func score(_ query: String, in candidate: String) -> Int? {
        let needle = Array(query.lowercased())
        let hay = Array(candidate.lowercased())
        guard !needle.isEmpty else { return 0 }
        guard needle.count <= hay.count else { return nil }
        // The query as one piece beats the same letters scattered:
        // "pro" is "proofread" before it is "Place … round".
        let best = [scattered(needle, hay), contiguous(needle, hay)].compactMap { $0 }.max()
        guard var total = best else { return nil }
        if hay.count == needle.count { total += 10 }                                 // exact
        // Shorter candidates win ties: "Tasks" before "Task Panel".
        return total * 4 - min(hay.count, 60) / 4
    }

    static func isWordStart(_ hay: [Character], _ index: Int) -> Bool {
        index == 0 || (!hay[index - 1].isLetter && !hay[index - 1].isNumber)
    }

    /// Every character in order, leftmost first.
    static func scattered(_ needle: [Character], _ hay: [Character]) -> Int? {
        var total = 0
        var position = 0
        var previous = -2
        for character in needle {
            guard let found = hay[position...].firstIndex(of: character) else { return nil }
            var gain = 1
            if found == previous + 1 { gain += 5 }                                   // a run
            if found == 0 { gain += 8 }                                              // the very start
            else if isWordStart(hay, found) { gain += 6 }                            // a word start
            total += gain
            total -= min(3, found - position)                                        // a gap
            previous = found
            position = found + 1
        }
        return total
    }

    /// The query as a substring, best at a word start.
    static func contiguous(_ needle: [Character], _ hay: [Character]) -> Int? {
        var best: Int?
        var index = 0
        while index + needle.count <= hay.count {
            if Array(hay[index..<(index + needle.count)]) == needle {
                let score = needle.count * 6 + (index == 0 ? 8 : (isWordStart(hay, index) ? 6 : 0))
                best = max(best ?? Int.min, score)
            }
            index += 1
        }
        return best
    }

    /// Every space-separated word must match the title or, for less, the
    /// subtitle.
    public static func score(query: String, title: String, subtitle: String?) -> Int? {
        let words = query.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return 0 }
        // The whole phrase against the title beats word-by-word.
        if words.count > 1, let whole = score(query, in: title) { return whole + 20 }
        var total = 0
        for word in words {
            if let s = score(word, in: title) {
                total += s
            } else if let subtitle, let s = score(word, in: subtitle) {
                total += s / 3 - 10
            } else {
                return nil
            }
        }
        return total
    }
}

public struct PaletteItem: Identifiable, Sendable, Hashable {
    public enum Action: Sendable, Hashable {
        case command(String)
        case week(String)
        /// Opens the slot stage for the task.
        case chooseSlot(TaskItem)
        case place(TaskItem, PlaceSlot)
        case complete(TaskItem)
        case claude(TaskItem)
    }

    public enum Section: Int, Sendable, Hashable, Comparable {
        case commands, weeks, tasks, slots
        public static func < (a: Section, b: Section) -> Bool { a.rawValue < b.rawValue }
        public var title: String {
            switch self {
            case .commands: ShellCopy.Palette.sectionCommands
            case .weeks: ShellCopy.Palette.sectionWeeks
            case .tasks: ShellCopy.Palette.sectionTasks
            case .slots: ShellCopy.Palette.sectionSlots
            }
        }
    }

    public var id: String
    public var title: String
    public var subtitle: String?
    public var symbol: String
    public var section: Section
    /// `⌘K`, right-aligned.
    public var trailing: String?
    /// The project colour of a task row (hex).
    public var color: String?
    public var action: Action
    /// Matches any query and ranks first (the week of a typed date).
    public var pinned = false
    /// The palette stays open (a second stage follows).
    public var keepsOpen: Bool {
        if case .chooseSlot = action { return true }
        return false
    }
}

/// A registry command, as the palette needs it.
public struct PaletteCommand: Sendable, Hashable {
    public var id: String
    public var title: String
    public var subtitle: String?
    public var symbol: String?
    public var shortcut: String?

    public init(id: String, title: String, subtitle: String? = nil, symbol: String? = nil, shortcut: String? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.shortcut = shortcut
    }
}

public enum PaletteStage: Sendable, Hashable {
    case root
    /// Picking where a task goes.
    case slots(TaskItem)
}

public struct PaletteModel: Sendable, Hashable {
    public static let maxRows = 40
    /// Weeks offered either side of the current one.
    public static let weekSpan = 4

    public var stage: PaletteStage
    public var query: String
    public var items: [PaletteItem]
    public var placeholder: String
    /// Shown instead of rows.
    public var emptyText: String?
    /// The stage's heading: "Place “Draft the proposal”".
    public var heading: String?

    public init(
        stage: PaletteStage = .root,
        query: String,
        commands: [PaletteCommand],
        tasks: [TaskItem],
        slots: [SlotSuggestion] = [],
        meta: ProjectMeta,
        view: CategoryView,
        today: String,
        zone: ViewerZone = .current
    ) {
        self.stage = stage
        self.query = query
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        switch stage {
        case .root:
            placeholder = ShellCopy.Palette.placeholder
            heading = nil
            items = Self.rootItems(
                query: trimmed, commands: commands, tasks: tasks, meta: meta, view: view, today: today
            )
            emptyText = items.isEmpty ? ShellCopy.Palette.noMatches(trimmed) : nil
        case .slots(let task):
            placeholder = ShellCopy.Palette.slotPlaceholder
            heading = ShellCopy.Palette.slotHeading(task.title, Format.duration(task.durationMinutes))
            let rows = slots.map { suggestion in
                PaletteItem(
                    id: "slot-\(suggestion.slot.startISO)", title: suggestion.title, subtitle: suggestion.detail,
                    symbol: suggestion.inWindow ? "calendar.badge.plus" : "moon.stars", section: .slots,
                    trailing: nil, color: nil, action: .place(task, suggestion.slot)
                )
            }
            items = Self.rank(rows, query: trimmed)
            emptyText = items.isEmpty
                ? (slots.isEmpty ? ShellCopy.Palette.noSlots : ShellCopy.Palette.noMatches(trimmed))
                : nil
        }
    }

    // MARK: Rows

    static func rootItems(
        query: String, commands: [PaletteCommand], tasks: [TaskItem], meta: ProjectMeta, view: CategoryView, today: String
    ) -> [PaletteItem] {
        let commandRows = commands.map {
            PaletteItem(
                id: "command-\($0.id)", title: $0.title, subtitle: $0.subtitle, symbol: $0.symbol ?? "command",
                section: .commands, trailing: $0.shortcut, color: nil, action: .command($0.id)
            )
        }
        // No query: the commands, as a menu to browse.
        guard !query.isEmpty else { return commandRows }

        // The work view never lists a personal task, even by name.
        let visible = TaskSorting.visibleTasks(tasks, meta: meta, view: view)
            .filter { $0.status != .complete && $0.status != .archived }
        let ranked = rank(commandRows + weekItems(query: query, today: today), query: query, scored: true)
            + taskItems(query: query, tasks: visible, meta: meta)
        return Array(
            ranked.enumerated()
                .sorted { a, b in a.element.0 != b.element.0 ? a.element.0 > b.element.0 : a.offset < b.offset }
                .map(\.element.1)
                .prefix(maxRows)
        )
    }

    // MARK: Tasks

    enum TaskVerb: CaseIterable {
        case place, complete, claude

        var keywords: [String] {
            switch self {
            case .place: ["place", "schedule", "plan"]
            case .complete: ["complete", "done", "finish"]
            case .claude: ["ask", "claude"]
            }
        }
    }

    /// A leading "complete", "ask", "place" (or the start of one) names
    /// what to do; the rest names the task.
    static func verb(of query: String) -> (TaskVerb, rest: String)? {
        let words = query.split(separator: " ").map { $0.lowercased() }
        guard let first = words.first, first.count >= 2 else { return nil }
        guard let verb = TaskVerb.allCases.first(where: { $0.keywords.contains { $0.hasPrefix(first) } }) else { return nil }
        return (verb, words.dropFirst().joined(separator: " "))
    }

    static func taskRow(_ verb: TaskVerb, _ task: TaskItem, meta: ProjectMeta) -> PaletteItem {
        let project = meta[task.projectID]?.name ?? task.projectID
        let color = meta.color(of: task.projectID)
        let detail = "\(project) · \(Format.duration(task.durationMinutes))"
        switch verb {
        case .place:
            return PaletteItem(
                id: "place-\(task.id)", title: ShellCopy.Palette.place(task.title), subtitle: detail,
                symbol: "calendar.badge.plus", section: .tasks, trailing: nil, color: color, action: .chooseSlot(task)
            )
        case .complete:
            return PaletteItem(
                id: "complete-\(task.id)", title: ShellCopy.Palette.complete(task.title), subtitle: detail,
                symbol: "checkmark.circle", section: .tasks, trailing: nil, color: color, action: .complete(task)
            )
        case .claude:
            return PaletteItem(
                id: "claude-\(task.id)", title: ShellCopy.Palette.claude(task.title), subtitle: detail,
                symbol: "sparkles", section: .tasks, trailing: nil, color: color, action: .claude(task)
            )
        }
    }

    /// A task named outright offers placing it; the best match also
    /// offers completing it and asking Claude. A leading verb lists that
    /// verb for every task it fits.
    static func taskItems(query: String, tasks: [TaskItem], meta: ProjectMeta) -> [(Int, PaletteItem)] {
        func matches(_ text: String) -> [(score: Int, task: TaskItem)] {
            tasks.enumerated()
                .compactMap { index, task -> (Int, Int, TaskItem)? in
                    let project = meta[task.projectID]?.name ?? task.projectID
                    return PaletteRanker.score(query: text, title: task.title, subtitle: project).map { ($0, index, task) }
                }
                .sorted { a, b in a.0 != b.0 ? a.0 > b.0 : a.1 < b.1 }
                .map { ($0.0, $0.2) }
        }
        var out: [(Int, PaletteItem)] = []
        var seen: Set<String> = []
        func add(_ score: Int, _ item: PaletteItem) {
            if seen.insert(item.id).inserted { out.append((score, item)) }
        }
        if let (verb, rest) = verb(of: query) {
            // The verb itself is a match worth a word-start hit.
            for match in matches(rest) { add(match.score + 40, taskRow(verb, match.task, meta: meta)) }
        }
        let named = matches(query)
        for (index, match) in named.enumerated() {
            add(match.score, taskRow(.place, match.task, meta: meta))
            if index == 0 {
                add(match.score - 1, taskRow(.complete, match.task, meta: meta))
                add(match.score - 2, taskRow(.claude, match.task, meta: meta))
            }
        }
        return out
    }

    /// Best match first; ties keep the given order (place, complete, Claude).
    static func rank(_ rows: [PaletteItem], query: String) -> [PaletteItem] {
        guard !query.isEmpty else { return rows }
        return rank(rows, query: query, scored: true).map(\.1)
    }

    /// The matching rows with their scores, best first.
    static func rank(_ rows: [PaletteItem], query: String, scored: Bool) -> [(Int, PaletteItem)] {
        rows.enumerated()
            .compactMap { (index, row) -> (Int, Int, PaletteItem)? in
                let score = row.pinned ? Int.max : PaletteRanker.score(query: query, title: row.title, subtitle: row.subtitle)
                return score.map { ($0, index, row) }
            }
            .sorted { a, b in a.0 != b.0 ? a.0 > b.0 : a.1 < b.1 }
            .map { ($0.0, $0.2) }
    }

    // MARK: Weeks

    /// "Week of Oct 19 – Oct 25" for the weeks around today, plus the
    /// week of any date the query names.
    static func weekItems(query: String, today: String) -> [PaletteItem] {
        guard let monday = ViewerZone.mondayOf(today) else { return [] }
        let namedWeek = PaletteDates.parse(query, today: today).flatMap(ViewerZone.mondayOf)
        var mondays = (-weekSpan...weekSpan).map { ViewerZone.addDays(monday, $0 * 7) }
        if let namedWeek, !mondays.contains(namedWeek) { mondays.append(namedWeek) }
        return mondays.map { week in
            PaletteItem(
                id: "week-\(week)",
                title: ShellCopy.Palette.week(Format.weekRange(week)),
                subtitle: PaletteDates.relativeLabel(week: week, currentMonday: monday),
                symbol: "calendar", section: .weeks, trailing: nil, color: nil, action: .week(week),
                // A date typed outright is its week, whatever the label says.
                pinned: week == namedWeek
            )
        }
    }

    // MARK: Keys

    /// `stepHighlight`, as the picker does: wraps both ways.
    public static func step(_ current: Int, by delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((current + delta) % count + count) % count
    }
}

/// The dates a palette query can name.
public enum PaletteDates {
    static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

    /// `2026-10-12`, `10/12`, `oct 12`, `12 oct`, `october 12`. A date
    /// with no year is the occurrence nearest to today.
    public static func parse(_ query: String, today: String) -> String? {
        let text = query.lowercased().trimmingCharacters(in: .whitespaces)
        let todayParts = today.split(separator: "-").compactMap { Int($0) }
        guard todayParts.count == 3 else { return nil }
        let iso = text.split(separator: "-").compactMap { Int($0) }
        if iso.count == 3, text.count == 10, valid(iso[1], iso[2]) { return format(iso[0], iso[1], iso[2]) }
        var month: Int?
        var day: Int?
        let slash = text.split(separator: "/").compactMap { Int($0) }
        if slash.count == 2, text.split(separator: "/").count == 2 {
            month = slash[0]
            day = slash[1]
        } else {
            let words = text.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
            guard words.count == 2 else { return nil }
            for word in words {
                if let number = Int(word) {
                    day = number
                } else if word.count >= 3, let index = months.firstIndex(where: { word.hasPrefix($0) }),
                          monthName(index).hasPrefix(word) {
                    month = index + 1
                }
            }
        }
        guard let month, let day, valid(month, day) else { return nil }
        // The nearest of last year, this year, next year.
        let candidates = [-1, 0, 1].map { format(todayParts[0] + $0, month, day) }
        return candidates.min { distance($0, today) < distance($1, today) }
    }

    static func monthName(_ index: Int) -> String {
        ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"][index]
    }

    static func valid(_ month: Int, _ day: Int) -> Bool {
        (1...12).contains(month) && (1...31).contains(day)
    }

    static func format(_ year: Int, _ month: Int, _ day: Int) -> String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    static func distance(_ a: String, _ b: String) -> Int {
        abs(days(a) - days(b))
    }

    /// Days since the epoch of a `YYYY-MM-DD` day (UTC noon arithmetic, as `ViewerZone.addDays`).
    static func days(_ day: String) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3,
              let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return 0 }
        return Int(date.timeIntervalSince1970 / 86_400)
    }

    /// "This week", "Next week", "Last week", "In 3 weeks", "3 weeks ago".
    public static func relativeLabel(week: String, currentMonday: String) -> String {
        let weeks = (days(week) - days(currentMonday)) / 7
        switch weeks {
        case 0: return ShellCopy.Palette.thisWeek
        case 1: return ShellCopy.Palette.nextWeek
        case -1: return ShellCopy.Palette.lastWeek
        default: return weeks > 0 ? ShellCopy.Palette.inWeeks(weeks) : ShellCopy.Palette.weeksAgo(-weeks)
        }
    }
}
