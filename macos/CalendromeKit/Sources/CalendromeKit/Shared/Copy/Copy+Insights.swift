// User-facing strings of src/gui/app/components/InsightsView.tsx, verbatim.

import Foundation

extension Copy {
    public enum Insights {
        // sections
        public static let projects = "Projects"
        public static let projectsSub = "This week's caps: confirmed (solid) and scheduled (hatched) against the assignment."
        public static let noProjects = "No project envelopes in this view."
        public static let goals = "Goals"
        public static func goalsSub(weeks: Int) -> String {
            "Minutes banked toward each target, pace against the share of the week gone, and the last \(weeks) weeks' asks."
        }
        public static let noGoals = "No active goals in this view."
        public static let habits = "Habits"
        public static func habitsSub(weeks: Int) -> String { "This week's meter, the current streak, and the last \(weeks) weeks." }
        public static let noHabits = "No active habits in this view."
        public static let trend = "Trend"
        public static func trendSub(weeks: Int) -> String {
            "Last \(weeks) weeks per project: confirmed (solid), scheduled (hatched), the assignment as a tick."
        }
        public static let legendConfirmed = "confirmed"
        public static let legendScheduled = "scheduled"
        public static let legendAssigned = "assigned"
        public static let noTrend = "No projects in this view."
        public static let lookahead = "Rest of the week"

        // week tiles
        public static let tileSupply = "Supply"
        public static func tileSupplyNote(scope: String) -> String { "windows − meetings − blocks + opens\(scope)" }
        public static let tileAssigned = "Assigned"
        public static let tileAssignedNoteAll = "sum of envelopes"
        public static let tileAssignedNoteView = "envelopes in this view"
        public static let tileConfirmed = "Confirmed"
        public static let tileConfirmedNote = "happened"
        public static let tileScheduled = "Scheduled"
        public static let tileScheduledNote = "still planned"
        public static let tileOvercommitted = "Overcommitted"
        public static let tileToAssign = "To assign"
        public static let tileOvercommittedNote = "promised more than the week holds"
        public static func tileToAssignNote(scope: String) -> String { "unassigned supply\(scope)" }
        public static let tileOffRails = "Off the rails"
        public static func tileOffRailsNote(overspent: Int, underfunded: Int) -> String { "\(overspent) overspent · \(underfunded) underfunded" }
        /// " (work)" on a category view, empty for all.
        public static func scope(_ view: CategoryView) -> String { view.isAll ? "" : " (\(view.rawValue))" }

        // bars and figures
        public static func barLabel(confirmed: String, scheduled: String, assigned: String?) -> String {
            "\(confirmed) confirmed, \(scheduled) scheduled\(assigned.map { ", \($0) assigned" } ?? "")"
        }
        public static func confirmed(_ hours: String) -> String { "\(hours) confirmed" }
        public static func scheduled(_ hours: String) -> String { "\(hours) scheduled" }
        public static func assigned(_ hours: String) -> String { "\(hours) assigned" }
        public static let snoozed = "snoozed"
        public static let noCap = "no cap"
        public static func overBy(_ hours: String) -> String { "over by \(hours)" }

        // goals
        public static func byDate(_ day: String) -> String { "by \(day)" }
        public static let weekly = "weekly"
        public static let paceComplete = "complete"
        public static let paceFundedPlaced = "funded — placed blocks cover the ask"
        public static let paceFunded = "funded"
        public static func paceOnPace(_ hours: String) -> String { "on pace · \(hours) still to place" }
        public static let paceBehindDate = "behind — the date passed"
        public static func paceBehind(_ hours: String) -> String { "behind pace · \(hours) still to place" }
        public static func banked(_ done: String, of target: String) -> String { "\(done) of \(target) banked" }
        public static func toGo(_ hours: String) -> String { "\(hours) to go" }
        public static func weeksLeft(_ weeks: Int, ask: String) -> String { "\(weeks) wk left · ask \(ask)/wk" }
        public static func thisWeek(_ done: String, of ask: String) -> String { "\(done) of \(ask) this week" }
        public static func allTime(_ hours: String) -> String { "\(hours) all time" }
        public static func paceLine(percent: Int, expected: String, confirmed: String) -> String {
            "\(percent)% of the week gone · pace point \(expected) · confirmed this week \(confirmed)"
        }
        public static func sparkLabel(day: String, confirmed: String, ask: String) -> String { "\(day): \(confirmed) of \(ask)" }
        public static func sparkTooltip(day: String, confirmed: String, scheduled: String, ask: String) -> String {
            "\(day): \(confirmed) confirmed, \(scheduled) scheduled, ask \(ask)"
        }

        // habits
        public static func streak(_ weeks: Int) -> String { weeks > 0 ? "\(weeks) wk streak" : "no streak" }
        public static func habitWeekLabel(day: String, done: Int, target: Int) -> String { "\(day): \(done) of \(target)" }
        public static func habitWeekTooltip(day: String, done: Int, target: Int) -> String { "\(day): \(done)/\(target)" }

        // trend
        public static func trendCardLabel(title: String, weeks: Int) -> String { "\(title), last \(weeks) weeks" }
        public static func trendTooltip(day: String, confirmed: String, scheduled: String, assigned: String?) -> String {
            "\(day): \(confirmed) confirmed, \(scheduled) scheduled\(assigned.map { ", \($0) assigned" } ?? ", no cap")"
        }
        public static let totalsColumns = ["Week", "Supply", "Assigned", "Confirmed", "Scheduled", "To assign"]

        // look-ahead
        public static let weekOver = "This week is over — nothing left to look ahead to."
        public static let tileOpen = "Open capacity"
        public static func tileOpenNoteInWeek(time: String, scope: String) -> String { "from \(time) today to the week's end\(scope)" }
        public static func tileOpenNoteAhead(scope: String) -> String { "the whole week is still ahead\(scope)" }
        public static let tilePlanned = "Still planned"
        public static func tilePlannedNote(blocks: Int, meetings: String) -> String { "\(blocks) block\(plural(blocks)) · \(meetings) of meetings" }
        public static let tileOverbooked = "Overbooked"
        public static let tileHeadroom = "Headroom"
        public static let tileOverbookedNote = "planned more than the week still holds"
        public static let tileHeadroomNote = "open capacity minus everything planned"
        public static let tileAsks = "Asks to place"
        public static let tileAsksCovered = "every goal and habit ask is covered"
        public static func tileAsksShort(_ hours: String) -> String { "\(hours) will not fit in the free time left" }
        public static func tileAsksFits(_ hours: String) -> String { "fits in \(hours) of free time" }
        public static let nothingLeft = "Nothing left of the week."

        // at risk
        public static let atRisk = "At risk"
        public static let nothingAtRisk = "Nothing at risk: every planned block fits, every ask is covered, nothing due is unplaced."
        public static func riskDayStrong(_ name: String, _ day: String) -> String { "\(name) \(day)" }
        public static func riskDayRest(over: String, planned: String, open: String) -> String {
            " is overbooked by \(over): \(planned) planned in \(open) of open time."
        }
        public static func riskAskName(_ title: String, _ hours: String) -> String { "\(title) \(hours)" }
        public static func riskAsksShortStrong(_ hours: String) -> String { "\(hours) of asks will not fit" }
        public static func riskAsksShortRest(names: String, placeable: String) -> String {
            " — \(names) need placing, but only \(placeable) of free time is left."
        }
        public static let riskAsksStrong = "Still to place:"
        public static func riskAsksRest(names: String, placeable: String) -> String {
            " \(names) — \(placeable) of free time is left for them."
        }
        public static func riskDueRest(duration: String, day: String, overdue: Bool) -> String {
            " (\(duration)) is due \(day)\(overdue ? " — overdue" : "") and has no block placed."
        }
        public static func riskReviewStrong(_ count: Int) -> String { "\(count) block\(plural(count)) awaiting review" }
        public static func riskReviewRest(_ hours: String) -> String {
            " (\(hours)) already ended without a confirm or skip — they still count as scheduled."
        }

        // day cards
        public static let todaySuffix = " · today"
        public static func dayTotals(planned: String, open: String) -> String { "\(planned) / \(open)" }
        public static func capLabel(planned: String, open: String, over: String?) -> String {
            "\(planned) planned of \(open) open\(over.map { ", overbooked by \($0)" } ?? "")"
        }
        public static func capTooltip(planned: String, open: String, meetings: String) -> String {
            "\(planned) planned · \(open) open · \(meetings) of meetings"
        }
        public static func overbookedBy(_ hours: String) -> String { "overbooked by \(hours)" }
        public static func free(_ hours: String) -> String { "\(hours) free" }
        public static func meetings(_ hours: String) -> String { " · \(hours) meetings" }
        public static let nothingPlaced = "Nothing placed."
        public static let entryNow = "now"
    }
}
