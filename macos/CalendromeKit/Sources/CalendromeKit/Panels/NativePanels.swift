// No React source: what the native panels add on top of the SPA's models.
// The supply summary and the overcommit hint (GitHub #126: teach how to
// fix an overcommit in context), a goal's pace chip, a habit's open
// instances, and the copy of the native-only controls (context menus,
// inline assign and cover in the rail).

import Foundation

extension Copy {
    /// Labels the SPA does not have: menus, shortcuts' command titles, the
    /// rail's inline assign and cover, the overcommit hint.
    public enum Native {
        // Overcommit hint (#126)
        public static func overcommitHeadline(_ hours: String) -> String {
            "You've promised \(hours) more than the week holds."
        }
        public static let overcommitFix = "Lower an Assigned cell to free up hours. A pull won't help: it only moves hours between envelopes."
        public static let overcommitTooltipFix = "To fix: lower an Assigned cell to free up hours. (A pull won't help: it only moves hours between envelopes.)"
        public static func trim(_ title: String, assigned: String) -> String { "Trim \(title) (\(assigned))" }
        public static let trimTooltip = "Edit this envelope's assigned hours"
        public static let openBudget = "Open Budget"
        public static let dismissHint = "Dismiss"
        public static let showHint = "How to fix"

        // Rail: inline assign and cover
        public static let assignHours = "Assign Hours…"
        public static func assignLabel(_ title: String) -> String { "Assigned hours for \(title)" }
        public static let assignFieldHint = "Hours for this week. Return assigns, Escape cancels."
        /// A week with nothing in it (the SPA shows a bare grid).
        public static let emptyWeekHint =
            "Nothing planned yet. Click a slot to place something, drag a task in, or plan the week with Claude."
        public static let taskPanelNoRoom = "No room for the task panel here. Close the terminal or widen the window."
        /// The assign field held something that is not a number of hours.
        public static func assignRejected(_ text: String) -> String {
            "\u{201C}\(text)\u{201D} is not a number of hours. Nothing was assigned."
        }
        public static func coverMenu(_ hours: String) -> String { "Cover \(hours) from" }
        public static func coverSource(_ title: String, free: String) -> String { "\(title) (\(free))" }
        public static let coverTooltip = "Cover the overage from another envelope"
        public static let underfundedTooltip = "Needs sessions placed, not hours moved"
        public static let placeBlockHint = "Drag onto the timeline to place a block"
        public static let expandRail = "Expand Envelope Rail"
        public static let collapseRail = "Collapse Envelope Rail"

        // Tasks
        public static let complete = "Complete"
        public static let unplace = "Unplace"
        public static let snoozeMenu = "Snooze"
        public static let openTasksPage = "Open Tasks Page"
        public static let closePanel = "Close Task Panel"
        public static let filterLabel = "Filter tasks"
        public static let projectFilterLabel = "Project"
        public static let sortLabel = "Sort"
        public static let tabsLabel = "Task list"
        public static func taskRowLabel(title: String, duration: String, project: String, status: String) -> String {
            "\(title), \(duration), \(project), \(status)"
        }

        // Habits
        public static func habitDone(_ when: String) -> String { "Done: \(when)" }
        public static func habitSkip(_ when: String) -> String { "Skip: \(when)" }
        public static let habitInstances = "This week's sessions"
        public static let habitNoInstances = "No open sessions this week"

        // Goal pace chip
        public static let paceBehind = "Behind"
        public static func paceNeeded(_ hours: String) -> String { "\(hours) to go" }
        public static let paceComplete = "Complete"
        public static let paceFunded = "On pace"

        // Week plan bar
        public static let lockedSymbolLabel = "Locked"
        public static let supplyChipTooltip = "Hours the week holds, minus what the envelopes ask"

        // Top bar
        public static let themeMenu = "Theme"
        public static let terminal = "Terminal"
        public static let terminalTooltip = "Show or hide the terminal"

        // Commands (menus and the palette)
        public static let commandLock = "Lock the Week"
        public static func commandMode(_ mode: String) -> String { "\(mode) Week" }
        public static let commandFind = "Find Tasks…"
        public static let commandFindSubtitle = "Search the pending tasks"
        public static let commandSelectNext = "Select Next Task"
        public static let commandSelectPrevious = "Select Previous Task"
        public static let commandComplete = "Complete Selected Task"
        public static let commandUnplace = "Unplace Selected Task"
        public static func commandSnooze(_ preset: String) -> String { "Snooze Selected Task: \(preset)" }
        public static let commandOvercommit = "How to Fix an Overcommitted Week"
        public static let clearSearch = "Clear"
        public static let hoursUnit = "h"

        // Picker
        public static let pickerClose = "Close"
        public static let pickerHint = "↑↓ to move, Return to place, Esc to close"
    }
}

/// One envelope worth trimming to clear an overcommit: the largest assignments first.
public struct TrimSuggestion: Sendable, Hashable, Identifiable {
    public var row: BudgetEnvelope
    public var id: String
    /// "Trim Aurelia Luxe rebrand (16h)"
    public var label: String
}

/// The overcommit hint (#126): what is wrong, the fix, and where to start.
public struct OvercommitHintModel: Sendable, Hashable {
    /// "You've promised 7.8h more than the week holds."
    public var headline: String
    /// The fix, and why a pull is not it.
    public var fix: String
    public var suggestions: [TrimSuggestion]
}

/// Supply against assignments in one chip: "To assign 40.9h" or
/// "Overcommitted 7.8h", with the fix when overcommitted.
public struct SupplySummaryModel: Sendable, Hashable {
    /// "To assign" / "Overcommitted"
    public var label: String
    /// The absolute hours: "40.9h"
    public var value: String
    public var isOvercommitted: Bool
    /// The SPA's tooltip, with the fix appended when overcommitted.
    public var tooltip: String
    /// Nil unless overcommitted.
    public var hint: OvercommitHintModel?

    /// How many envelopes the hint offers to trim.
    public static let maxSuggestions = 2

    /// - Parameter envelopes: the week's envelopes, unfiltered; the hint
    ///   suggests only what the category view shows.
    public init(supply: SupplyPayload, envelopes: [BudgetEnvelope] = [], meta: ProjectMeta = ProjectMeta(), view: CategoryView = .all) {
        let tba = supply.toBeAssignedMinutes
        isOvercommitted = tba < 0
        label = isOvercommitted ? Copy.Rail.overcommitted : Copy.Rail.toAssign
        value = Format.hours(abs(tba))
        tooltip = isOvercommitted
            ? "\(Copy.Rail.supplyTooltip) \(Copy.Native.overcommitTooltipFix)"
            : Copy.Rail.supplyTooltip
        guard isOvercommitted else {
            hint = nil
            return
        }
        let visible = Envelopes.filter(envelopes, view: view, meta: meta)
        let largest = visible.enumerated()
            .filter { ($0.element.assigned ?? 0) > 0 && $0.element.funding != .snoozed }
            .sorted { a, b in
                let x = a.element.assigned ?? 0, y = b.element.assigned ?? 0
                return x == y ? a.offset < b.offset : x > y
            }
            .prefix(Self.maxSuggestions)
            .map(\.element)
        hint = OvercommitHintModel(
            headline: Copy.Native.overcommitHeadline(Format.hours(-tba)),
            fix: Copy.Native.overcommitFix,
            suggestions: largest.map {
                TrimSuggestion(row: $0, id: Envelopes.key($0), label: Copy.Native.trim($0.title, assigned: Format.hours($0.assigned ?? 0)))
            }
        )
    }
}

/// Where a goal stands this week, for its chip.
public enum GoalChipPace: String, Sendable, Hashable {
    case behind, needed, complete, funded

    /// The chip's colour: red behind, amber while hours are owed, calm otherwise.
    public var color: ColorToken {
        switch self {
        case .behind: .stOverspent
        case .needed: .stUnderfunded
        case .complete: .stDone
        case .funded: .stOnTrack
        }
    }
}

extension GoalItemModel {
    /// Same branches as `statusLine`.
    public var pace: GoalChipPace {
        let p = goal.progress
        if p.status == .behind { return .behind }
        if p.neededThisWeek > 0 { return .needed }
        return p.status == .complete ? .complete : .funded
    }

    /// "Behind", "0.8h to go", "Complete", "On pace"
    public var paceLabel: String {
        switch pace {
        case .behind: Copy.Native.paceBehind
        case .needed: Copy.Native.paceNeeded(Format.hours(goal.progress.neededThisWeek))
        case .complete: Copy.Native.paceComplete
        case .funded: Copy.Native.paceFunded
        }
    }
}

/// One planned session of a habit this week, with its two actions.
public struct HabitSessionRow: Sendable, Hashable, Identifiable {
    public var instance: HabitInstance
    public var id: Int { instance.id }
    /// "Sat 9:00 AM"
    public var when: String
    /// "Done: Sat 9:00 AM"
    public var doneLabel: String
    /// "Skip: Sat 9:00 AM"
    public var skipLabel: String

    /// The habit's sessions still planned (not complete, not skipped), by start.
    public static func open(habitID: Int, in instances: [HabitInstance], zone: ViewerZone = .current) -> [HabitSessionRow] {
        instances
            .filter { $0.habitID == habitID && $0.status == .planned }
            .sorted { $0.startAt == $1.startAt ? $0.id < $1.id : $0.startAt < $1.startAt }
            .map { instance in
                let day = zone.date(instance.startAt).map { Format.dayName(zone.localISODate($0)) } ?? ""
                let when = "\(day) \(Format.time(instance.startAt, zone: zone))".trimmingCharacters(in: .whitespaces)
                return HabitSessionRow(
                    instance: instance, when: when,
                    doneLabel: Copy.Native.habitDone(when), skipLabel: Copy.Native.habitSkip(when)
                )
            }
    }
}

extension TaskRowModel {
    /// Due before `today` (a `YYYY-MM-DD` day in the viewer's zone): the due label warns.
    public func isOverdue(today: String) -> Bool {
        guard let due = task.due, !due.isEmpty else { return false }
        return String(due.prefix(10)) < today
    }

    /// "Critical", "High", ...: shown where rows are not grouped by priority.
    public var priorityLabel: String { Copy.Tasks.priority(task.priority) }

    /// Critical warns, high stands out, the rest stay quiet.
    public var priorityColor: ColorToken {
        switch task.priority {
        case .critical: .stOverspent
        case .high: .stUnderfunded
        default: .textMuted
        }
    }

    /// What VoiceOver reads for the row.
    public var accessibilityLabel: String {
        Copy.Native.taskRowLabel(title: title, duration: duration, project: projectName, status: statusLabel)
    }
}
