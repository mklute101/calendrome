// Every user-facing string of the panels and secondary views, and the
// toasts the timeline shares with them, verbatim from the React components
// under src/gui/app/ (each section names its source).
// Insights copy is in Copy+Insights.swift, Wrapped copy in Copy+Wrapped.swift.
// View models read from here; nothing else spells a label.

import Foundation

public enum Copy {
    /// "s" unless n is 1.
    static func plural(_ n: Int) -> String { n == 1 ? "" : "s" }

    // lib/envelope-state.ts STATE_LABEL
    public enum State {
        public static let neutral = "no cap"
        public static let onTrack = "on track"
        public static let underfunded = "underfunded"
        public static let overspent = "overspent"
        public static let snoozed = "snoozed"
        public static let done = "done"
    }

    // components/TopBar.tsx, WeekView.tsx header
    public enum TopBar {
        public static let brand = "Calendrome"
        public static let tabsLabel = "Views"
        public static let tabWeek = "Week"
        public static let tabWeekTooltip = "The week grid"
        public static let tabBudget = "Budget"
        public static let tabBudgetTooltip = "Envelope budget view"
        public static let tabInsights = "Insights"
        public static let tabInsightsTooltip = "How the week is going against projects, goals and habits"
        public static let tabWrapped = "Wrapped"
        public static let tabWrappedTooltip = "Your year in review"
        public static let categoryLabel = "Category view"
        public static let work = "Work"
        public static let workTooltip = "Show only work projects (screen-share safe)"
        public static let all = "All"
        public static let allTooltip = "Show every category"
        public static func themeTooltip(_ pref: ThemePref) -> String { "Theme: \(pref.label) — click to change" }
        public static func themeLabel(_ pref: ThemePref) -> String { "Theme: \(pref.label)" }
        public static let previousWeek = "Previous week"
        public static let previousGlyph = "‹"
        public static let nextWeek = "Next week"
        public static let nextGlyph = "›"
        public static let today = "Today"
        public static let weekLoading = "…"
        public static let layoutLabel = "Layout"
        public static let timeline = "Timeline"
        public static let compact = "Compact"
        public static let tasksButton = "Tasks"
        public static let tasksButtonTooltip = "Show pending tasks"
        public static let tasksPageTitle = "Pending tasks"
        public static func error(_ message: String) -> String { "Error: \(message)" }
    }

    // components/TaskPanel.tsx, TaskRow.tsx, TasksPage.tsx
    public enum Tasks {
        public static let panelTitle = "Pending tasks"
        public static let openFullPage = "⤢"
        public static let openFullPageTooltip = "Open full-page tasks view"
        public static let close = "✕"
        public static let closeLabel = "Close"
        public static let tabPriorities = "Priorities"
        public static let tabTasks = "Tasks"
        public static let searchPlaceholder = "Search tasks…"
        public static let noMatching = "No matching tasks."
        public static let noPending = "No pending tasks."
        public static let allProjects = "All projects"
        public static let sortPriority = "Sort: priority"
        public static let sortDue = "Sort: due"
        public static let sortDuration = "Sort: duration"

        // PRIORITY_LABEL
        public static func priority(_ priority: Priority) -> String {
            switch priority {
            case .critical: "Critical"
            case .high: "High"
            case .medium: "Medium"
            case .low: "Low"
            case let .unknown(raw): raw
            }
        }

        // STATUS_LABEL, falling back to the raw status
        public static func status(_ status: TaskStatus) -> String {
            switch status {
            case .new: "New"
            case .scheduled: "Scheduled"
            case .inProgress: "In progress"
            default: status.rawValue
            }
        }

        public static let grip = "⠿"
        public static let gripTooltip = "Drag onto the timeline to place"
        public static func due(_ day: String) -> String { "due \(day)" }
        public static func snoozedUntil(_ day: String) -> String { "zzz \(day)" }
        public static let completeGlyph = "✓"
        public static let completeTooltip = "Mark complete"
        public static let snoozeGlyph = "💤"
        public static let snoozeTooltip = "Snooze"
        public static let unplaceGlyph = "⏏"
        public static let unplaceTooltip = "Unplace — remove from the calendar"

        // hooks/useTaskActions.ts snoozePresets
        public static let snoozePlusOneDay = "+1 day"
        public static let snoozeNextMonday = "Next Monday"
        public static let snoozeClear = "Clear snooze"
    }

    // components/Toasts.tsx and every `show({...})` call site
    public enum Toast {
        public static let undo = "Undo"
        public static let dismissLabel = "Dismiss"
        public static let dismissGlyph = "✕"

        // hooks/useTaskActions.ts
        public static func completed(_ title: String) -> String { "Completed “\(title)”" }
        public static func snoozed(_ title: String, until: String) -> String { "Snoozed “\(title)” until \(until)" }
        public static func clearedSnooze(_ title: String) -> String { "Cleared snooze on “\(title)”" }
        public static func unplaced(_ title: String) -> String { "Unplaced “\(title)”" }

        // components/WeekView.tsx
        public static func overlaps(_ label: String) -> String { "Overlaps “\(label)” — placed anyway" }
        /// `when` is "Oct 14 9:00 AM".
        public static func placed(_ title: String, when: String) -> String { "Placed “\(title)” on \(when)" }
        public static func placedBlock(_ title: String, when: String) -> String { "Placed a \(title) block on \(when)" }
        public static func moved(_ title: String, when: String) -> String { "Moved “\(title)” to \(when)" }
        public static func resized(_ title: String, minutes: Int) -> String { "Resized “\(title)” to \(minutes) min" }
        public static func confirmed(_ label: String) -> String { "Confirmed “\(label)”" }
        public static func skipped(_ label: String) -> String { "Skipped “\(label)”" }
        public static func habitDone(_ title: String) -> String { "Done “\(title)”" }
        public static func modeApplied(_ mode: String, adjusted: Int, kept: Int, waiting: Int) -> String {
            "\(mode) week: \(adjusted) envelope\(plural(adjusted)) adjusted"
                + (kept > 0 ? ", \(kept) left as you set \(kept == 1 ? "it" : "them")" : "")
                + (waiting > 0 ? ", \(waiting) committed waiting on you" : "")
        }
        public static let weekLocked = "Week locked: this is what you set out to do"
        public static func envelopeSnoozed(_ title: String, cascades: Int) -> String {
            "Snoozed “\(title)” for this week"
                + (cascades > 0 ? " (and \(cascades) activit\(cascades == 1 ? "y" : "ies"))" : "")
        }
        public static func envelopeBack(_ title: String) -> String { "“\(title)” is back for this week" }

        // components/BudgetView.tsx
        public static func assigned(_ hours: String, to title: String) -> String { "Assigned \(hours) to \(title)" }
        public static func covered(_ hours: String, from: String, to: String) -> String { "Covered \(hours): \(from) → \(to)" }
        public static func undid(_ hours: String, from: String, to: String) -> String { "Undid \(hours): \(from) → \(to)" }
    }

    // components/CommitmentSections.tsx
    public enum Commitments {
        public static let goals = "Goals"
        public static let habits = "Habits"
        public static let goalGripTooltip = "Drag onto the timeline to place a block"
        public static let habitGripTooltip = "Drag onto the timeline to place one more"
        public static let behind = "Behind — the date passed with the bucket unfilled"
        public static func neededThisWeek(_ hours: String) -> String { "\(hours) more needed this week" }
        public static let complete = "Complete"
        public static let funded = "Funded this week"
        public static func progress(_ done: String, _ target: String) -> String { "\(done) / \(target)" }
        public static func left(_ remaining: Int) -> String { "\(remaining) left" }
        public static func meterTooltip(done: Int, target: Int) -> String { "\(done) of \(target) this week" }
        public static let dotFilled = "●"
        public static let dotEmpty = "○"
    }

    // components/PlacePicker.tsx
    public enum Picker {
        public static let dialogLabel = "Place at this slot"
        public static func head(day: String, time: String) -> String { "Place at \(day) \(time)" }
        public static let searchPlaceholder = "Type to filter, Enter to place"
        public static let searchLabel = "Filter"
        public static let noMatch = "No match"
        public static let nothingToPlace = "Nothing to place."
        public static let groupTasks = "Tasks"
        public static let groupGoals = "Goals"
        public static let groupHabits = "Habits"
        public static let groupProjects = "Project blocks"
    }

    // components/EnvelopeRail.tsx
    public enum Rail {
        public static let title = "Envelopes"
        public static let expandTooltip = "Expand the envelope rail"
        public static func overcommittedStrip(_ hours: String) -> String { "Overcommitted \(hours)" }
        public static func toAssignStrip(_ hours: String) -> String { "To assign \(hours)" }
        public static let budgetLink = "Budget"
        public static let budgetLinkTooltip = "Assign and pull hours"
        public static let collapseLabel = "Collapse the envelope rail"
        public static let collapseTooltip = "Collapse"
        public static let collapseGlyph = "‹"
        public static let supplyTooltip = "Supply = category windows − meetings − blocks + opens. Negative To Be Assigned = you promised more hours than the week holds."
        public static let supply = "Supply"
        public static let assigned = "Assigned"
        public static let overcommitted = "Overcommitted"
        public static let toAssign = "To assign"
        public static let empty = "No envelopes in this view."
        public static let fractionSnoozed = "snoozed"
        public static func fractionNoCap(_ activity: String) -> String { "\(activity) · no cap" }
        public static func fraction(_ activity: String, _ assigned: String) -> String { "\(activity)/\(assigned)" }
        public static let noteSnoozed = "asks 0 this week"
        public static func noteOver(_ hours: String) -> String { "over by \(hours)" }
        public static func noteNeeded(_ hours: String) -> String { "\(hours) more needed" }
        public static func rowTooltip(title: String, statusLine: String, state: String) -> String { "\(title): \(statusLine) (\(state))" }
        public static let snooze = "Snooze"
        public static let snoozeTooltip = "Skip this one for this week only: it asks 0 and is not counted as missed"
        public static func snoozeLabel(_ title: String) -> String { "Snooze \(title) this week" }
        public static let unsnooze = "Unsnooze"
        public static let unsnoozeTooltip = "Bring it back for this week"
        public static func unsnoozeLabel(_ title: String) -> String { "Unsnooze \(title)" }
    }

    // components/WeekPlanBar.tsx, lib/week-plan.ts
    public enum Plan {
        public static let barLabel = "Week plan"
        public static let modeLabel = "Week mode"

        // MODE_LABEL
        public static func mode(_ mode: WeekMode) -> String {
            switch mode {
            case .light: "Light"
            case .perfect: "Perfect"
            case .normal: "Normal"
            case .ambitious: "Ambitious"
            case let .unknown(raw): raw
            }
        }

        // MODE_HINT
        public static func modeHint(_ mode: WeekMode) -> String {
            switch mode {
            case .light: "A light week: flexible envelopes ask less."
            case .perfect: "A perfect week: smaller targets, all of them hit."
            case .normal: "The standing targets."
            case .ambitious: "An ambitious week: flexible envelopes ask more."
            case .unknown: ""
            }
        }

        public static func modeTitle(hint: String, percent: Int) -> String {
            "\(hint) Flexible targets at \(percent)%. Committed ceilings ask first."
        }
        public static let finishedTooltip = "This week is over; its plan is a record"
        public static func ceilingLine(title: String, standing: String, scaled: String, billable: Bool) -> String {
            "\(title): \(standing) to \(scaled)\(billable ? " (billable)" : "")"
        }
        public static let neverLocked = "Never locked"
        public static let notLocked = "Not locked"
        public static let locked = "Locked"
        public static func lockedRevised(_ revisions: Int) -> String { "Locked, revised \(revisions) time\(plural(revisions))" }
        public static let lockButton = "Lock the week"
        public static let lockTooltip = "Record this plan as what you set out to do this week"
        public static let detail = "Detail"
        public static let hideDetail = "Hide detail"
        public static let confirmLabel = "Confirm committed envelopes"
        public static func confirmHead(_ mode: String) -> String {
            "\(mode) would also change these committed hours. They are still at their standing target. Tick the ones to scale."
        }
        public static let scaleSelected = "Scale selected"
        public static let leaveStanding = "Leave them standing"
    }

    // components/BudgetView.tsx, lib/budget-card.ts
    public enum Budget {
        public static let recentMoves = "Recent Moves"
        public static let recentMovesTooltip = "Recent Moves — the pull history"
        public static let supplyTooltip = Rail.supplyTooltip
        public static func supply(_ hours: String) -> String { "supply \(hours)" }
        public static func assigned(_ hours: String) -> String { "assigned \(hours)" }
        public static func overcommittedBy(_ hours: String) -> String { "overcommitted by \(hours)" }
        public static func toBeAssigned(_ hours: String) -> String { "To Be Assigned: \(hours)" }
        /// The empty state. `create_goal` is set in code type in the SPA.
        public static let empty = "No envelopes yet — envelopes appear once you have projects, goals, or habits. Ask Claude to create_goal or set a weekly budget, then come back."
        public static let emptyCodeWord = "create_goal"
        public static let columnAssigned = "Assigned"
        public static let columnActivity = "Activity"
        public static let columnAvailable = "Available"
        public static let noValue = "—"
        public static let assignTooltip = "Click to assign hours for this week"

        // FUNDING_LABEL
        public static func funding(_ funding: EnvelopeFunding) -> String {
            switch funding {
            case .onTrack: "on track"
            case .underfunded: "underfunded"
            case .overspent: "overspent"
            case .snoozed: "snoozed"
            case let .unknown(raw): raw
            }
        }
        public static func pillPullable(_ funding: String) -> String { "\(funding) — click to cover the overage from another envelope" }
        public static let pillUnderfunded = "underfunded — needs sessions placed, not hours moved"
        public static func coverFrom(_ hours: String) -> String { "Cover \(hours) from…" }
        public static let nothingToSpare = "Nothing has hours to spare."
        public static func free(_ hours: String) -> String { "\(hours) free" }
        public static func coverNote(_ title: String) -> String { "cover \(title)" }
        public static let undoNote = "undo"
        public static let unassigned = "Unassigned"
        public static let noMoves = "No moves this week."
        public static let movesUndo = "Undo"
        public static let movesArrow = "→"

        // lib/budget-card.ts
        public static let cardSnoozed = "snoozed"
        public static let cardUncapped = "∞ assigned"
        public static func cardAssigned(_ hours: String) -> String { "\(hours) assigned" }
        public static func cardOverPercent(_ percent: Int) -> String { " (+\(percent)%)" }
        public static let cardOverZeroCap = " (over a 0h cap)"
        public static func cardLabel(confirmed: String, scheduled: String, assigned: String, over: String) -> String {
            "\(confirmed) + \(scheduled) activity · \(assigned)\(over)"
        }
    }

    // components/SyncBadge.tsx
    public enum Sync {
        public static let never = "calendar never synced"
        public static let neverTooltip = "No calendar sync recorded — run a planner session to import Google Calendar"
        public static func synced(_ age: String) -> String { "calendar synced \(age) ago" }
        public static let notCovered = "week not covered by last sync"
        public static func counts(received: Int, inserted: Int, updated: Int, deleted: Int) -> String {
            "\(received) received, \(inserted) new, \(updated) updated, \(deleted) pruned"
        }
        public static func warnedTooltip(_ warnings: [String], counts: String) -> String {
            "Last sync had warnings: \(warnings.joined(separator: "; ")) (\(counts))"
        }
        public static func coveredTooltip(syncedAt: String, counts: String) -> String {
            "Last calendar import: \(syncedAt) (\(counts))"
        }
        public static func notCoveredTooltip(syncedAt: String, from: String?, to: String?) -> String {
            "Last sync (\(syncedAt)) did not cover this week — its window was \(from ?? "—") … \(to ?? "—")"
        }
    }

    // components/CompactGrid.tsx, lib/weekdays.ts
    public enum Compact {
        public static let empty = "No items"
        public static let untitled = "(untitled)"
        public static func timeRange(_ start: String, _ end: String) -> String { "\(start) – \(end)" }
        public static func habitMeta(_ hours: String) -> String { "\(hours) · habit" }
        public static let habitCompletePrefix = "✓ "
        public static func placementMeta(hours: String, priority: String?, projectID: String) -> String {
            "\(hours)\(priority.map { " · \($0)" } ?? "") · \(projectID)"
        }
        public static let goalChipTooltip = "Bucket progress: confirmed / target"
        public static func goalChip(_ done: String, _ target: String) -> String { "\(done)/\(target)h" }
        public static func deadlineMeta(projectID: String) -> String { "due · \(projectID)" }
        public static func loggedMeta(hours: String, time: String) -> String { "\(hours) logged at \(time)" }
        /// `.overdue-review .title::before`
        public static let overduePrefix = "! "
    }
}
