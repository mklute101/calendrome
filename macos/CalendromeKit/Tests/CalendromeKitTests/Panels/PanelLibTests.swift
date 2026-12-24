// Ports of the vitest cases for the SPA's pure libs, one suite per file:
// tests/gui-picker-rows, gui-envelope-state, gui-week-plan-lib,
// gui-budget-card, gui-theme, gui-route.

import Foundation
import Testing
@testable import CalendromeKit

enum Make {
    static func task(_ id: Int, _ title: String, _ status: TaskStatus = .new, project: String = "acme", priority: Priority = .medium, due: String? = nil, duration: Int = 30, snooze: String? = nil, notes: String? = nil) -> TaskItem {
        TaskItem(id: id, projectID: project, title: title, notes: notes, priority: priority, status: status, durationMinutes: duration, due: due, snoozeUntil: snooze)
    }

    static func progress(_ goalID: Int = 1, flavor: GoalFlavor = .refill, target: Int = 600, confirmed: Int = 0, scheduled: Int = 0, weekConfirmed: Int = 0, weekScheduled: Int = 0, weeklyAsk: Int = 0, needed: Int = 0, status: GoalStatus = .onTrack) -> GoalProgress {
        GoalProgress(goalID: goalID, weekStart: "2026-10-12", flavor: flavor, targetMinutes: target, confirmedMinutes: confirmed, scheduledMinutes: scheduled, weekConfirmed: weekConfirmed, weekScheduled: weekScheduled, weeklyAsk: weeklyAsk, neededThisWeek: needed, status: status)
    }

    static func goal(_ id: Int, _ title: String, project: String = "home", chunk: Int? = 45, progress: GoalProgress? = nil) -> Goal {
        Goal(id: id, projectID: project, title: title, targetMinutes: 600, refillPeriod: "week", minChunkMinutes: chunk, progress: progress ?? Make.progress(id))
    }

    static func habit(_ id: Int, _ title: String, remaining: Int, project: String = "home", done: Int = 0, target: Int = 3) -> HabitScore {
        HabitScore(habitID: id, title: title, projectID: project, durationMinutes: 20, done: done, target: target, remaining: remaining)
    }

    static func row(_ type: EnvelopeType, _ id: String, title: String? = nil, assigned: Int? = 600, confirmed: Int = 0, scheduled: Int = 0, available: Int = 600, funding: EnvelopeFunding = .onTrack, needed: Int = 0, score: WeekScore? = nil, project: String = "acme", statusLine: String = "On track") -> BudgetEnvelope {
        BudgetEnvelope(envelopeType: type, envelopeID: id, title: title ?? id, assigned: assigned, activity: EnvelopeActivity(confirmedMinutes: confirmed, scheduledMinutes: scheduled), available: available, funding: funding, statusLine: statusLine, neededMinutes: needed, weekScore: score, projectID: project)
    }

    static let meta = ProjectMeta([
        "acme": ProjectMetaEntry(name: "Acme Corp", color: "#000", categoryID: "work"),
        "home": ProjectMetaEntry(name: "Home", color: "#000", categoryID: "personal"),
    ])
}

@Suite("picker rows (gui-picker-rows.test.ts)")
struct PickerRowsTests {
    let tasks = [Make.task(1, "Fix login"), Make.task(2, "Write report", .inProgress), Make.task(3, "Already placed", .scheduled)]
    let goals = [Make.goal(7, "Spanish")]
    let habits = [Make.habit(3, "Run", remaining: 2), Make.habit(4, "Stretch", remaining: 0)]

    func keys(_ query: String) -> [String] {
        PickerRows.rows(tasks: tasks, goals: goals, habits: habits, meta: Make.meta, query: query).map(\.key)
    }

    @Test("with no query lists placeable tasks, every goal, and habits under target, in that order")
    func noQuery() {
        let rows = PickerRows.rows(tasks: tasks, goals: goals, habits: habits, meta: Make.meta, query: "")
        #expect(rows.map(\.key) == ["t-1", "t-2", "g-7", "h-3"])
        #expect(rows.map(\.durationMinutes) == [30, 30, 45, 20])
        #expect(rows.map(\.kind) == [.task, .task, .goal, .habit])
        #expect(rows.map(\.detail) == ["30m", "30m", "45m", "2 left"])
    }

    @Test("filters case-insensitively over title and project name across all three kinds")
    func filters() {
        #expect(keys("REPORT") == ["t-2"])
        #expect(keys("acme") == ["t-1", "t-2"])
        #expect(keys("home") == ["g-7", "h-3"])
        #expect(keys("nothing here") == [])
        #expect(keys("  report  ") == ["t-2"]) // the query is trimmed
    }

    @Test("a goal without a chunk places 60 minutes")
    func goalDefault() {
        let rows = PickerRows.rows(tasks: [], goals: [Make.goal(1, "Cert", chunk: nil)], habits: [], meta: Make.meta, query: "")
        #expect(rows.map(\.durationMinutes) == [60])
    }

    @Test("stepHighlight wraps in both directions and reports -1 on an empty list")
    func stepHighlight() {
        #expect(PickerRows.stepHighlight(current: 0, delta: 1, length: 3) == 1)
        #expect(PickerRows.stepHighlight(current: 2, delta: 1, length: 3) == 0)
        #expect(PickerRows.stepHighlight(current: 0, delta: -1, length: 3) == 2)
        #expect(PickerRows.stepHighlight(current: -1, delta: 1, length: 3) == 0)
        #expect(PickerRows.stepHighlight(current: -1, delta: -1, length: 3) == 2)
        #expect(PickerRows.stepHighlight(current: 0, delta: 1, length: 0) == -1)
    }
}

@Suite("picker project block rows (gui-week-plan-lib.test.ts)")
struct PickerBlockRowsTests {
    let meta = ProjectMeta([
        "acme": ProjectMetaEntry(name: "Acme Corp", color: "#111", categoryID: "work"),
        "globex": ProjectMetaEntry(name: "Globex", color: "#222", categoryID: "work"),
        "fit": ProjectMetaEntry(name: "Fitness", color: "#333", categoryID: "personal"),
    ])

    @Test("offers projects under the category view, by name")
    func byName() {
        #expect(PickerRows.blockProjects(meta: meta, view: .work).map(\.projectID) == ["acme", "globex"])
        #expect(PickerRows.blockProjects(meta: meta, view: .all).map(\.name) == ["Acme Corp", "Fitness", "Globex"])
    }

    /// The reference signs are Node's `a.localeCompare(b)` for each pair.
    @Test("names that differ only by case or accent still order, as localeCompare does")
    func caseAndAccentTies() {
        let pairs: [(String, String, Int)] = [
            ("b", "B", -1), ("resume", "résumé", -1), ("a", "B", -1), ("B", "a", 1), ("Zeta", "alpha", 1),
            ("item 10", "item 9", -1), ("e", "é", -1), ("É", "e", 1), ("a-b", "ab", -1), ("a b", "ab", -1),
            ("résumé", "resumf", -1),
        ]
        for (a, b, sign) in pairs {
            let result = Envelopes.localeCompare(a, b)
            #expect(result == (sign < 0 ? .orderedAscending : .orderedDescending), "\(a) vs \(b)")
        }
        // The picker lists "resume" before "résumé" and "b" before "B"
        // whatever their ids are.
        let tied = ProjectMeta([
            "p2": ProjectMetaEntry(name: "résumé", color: "#111", categoryID: "work"),
            "p2x": ProjectMetaEntry(name: "resume", color: "#222", categoryID: "work"),
            "p0": ProjectMetaEntry(name: "B", color: "#333", categoryID: "work"),
            "p3x": ProjectMetaEntry(name: "b", color: "#444", categoryID: "work"),
        ])
        #expect(PickerRows.blockProjects(meta: tied, view: .work).map(\.name) == ["b", "B", "resume", "résumé"])
    }

    @Test("appends one block row per project, after tasks, goals and habits")
    func appended() throws {
        let rows = PickerRows.rows(tasks: [], goals: [], habits: [], meta: meta, query: "", projects: PickerRows.blockProjects(meta: meta, view: .work))
        #expect(rows.map(\.kind) == [.project, .project])
        let first = try #require(rows.first)
        #expect(first.key == "p-acme")
        #expect(first.title == "Acme Corp")
        #expect(first.projectID == "acme")
        #expect(first.durationMinutes == PickerRows.projectBlockMinutes)
        #expect(PickerRows.projectBlockMinutes == 60)
    }

    @Test("filters block rows by the query and offers none when not asked")
    func filtered() {
        let projects = PickerRows.blockProjects(meta: meta, view: .all)
        #expect(PickerRows.rows(tasks: [], goals: [], habits: [], meta: meta, query: "glob", projects: projects).map(\.title) == ["Globex"])
        #expect(PickerRows.rows(tasks: [], goals: [], habits: [], meta: meta, query: "").isEmpty)
    }
}

@Suite("envelope state (gui-envelope-state.test.ts)")
struct EnvelopeStateTests {
    @Test("rowState maps funding straight through, except an uncapped project reads neutral")
    func rowState() {
        #expect(EnvState(row: Make.row(.project, "acme", funding: .overspent)) == .overspent)
        #expect(EnvState(row: Make.row(.goal, "1", funding: .underfunded)) == .underfunded)
        #expect(EnvState(row: Make.row(.project, "acme", assigned: nil, funding: .snoozed)) == .snoozed)
        #expect(EnvState(row: Make.row(.project, "acme", assigned: nil, funding: .onTrack)) == .neutral)
        #expect(EnvState(row: Make.row(.project, "acme", funding: .onTrack)) == .onTrack)
        #expect(EnvState(row: nil) == .neutral)
        #expect(EnvState(row: Make.row(.project, "acme", funding: .unknown("frozen"))) == .neutral)
    }

    let lookup = EnvelopeStateLookup([
        Make.row(.project, "acme", funding: .overspent),
        Make.row(.goal, "7", funding: .underfunded),
        Make.row(.habit, "3", funding: .onTrack),
    ])

    @Test("a task placement takes its project cap state")
    func placement() {
        #expect(lookup.blockState(.placement(projectID: "acme", goalID: nil)) == .overspent)
    }

    @Test("a goal block takes the goal state, not the project cap")
    func goalBlock() {
        #expect(lookup.blockState(.placement(projectID: "acme", goalID: 7)) == .underfunded)
    }

    @Test("a habit instance takes the habit state; a completed one is done")
    func habit() {
        #expect(lookup.blockState(.habit(habitID: 3, complete: false)) == .onTrack)
        #expect(lookup.blockState(.habit(habitID: 3, complete: true)) == .done)
    }

    @Test("meetings are neutral, confirmed time is done, unknown envelopes are neutral")
    func others() {
        #expect(lookup.blockState(.meeting) == .neutral)
        #expect(lookup.blockState(.logged) == .done)
        #expect(lookup.blockState(.placement(projectID: "nope", goalID: nil)) == .neutral)
        #expect(lookup.blockState(.placement(projectID: nil, goalID: nil)) == .neutral)
    }

    let meta = ProjectMeta([
        "acme": ProjectMetaEntry(name: "Acme", color: "#000", categoryID: "work"),
        "home": ProjectMetaEntry(name: "Home", color: "#000", categoryID: "personal"),
    ])
    let rows = [
        Make.row(.habit, "3", title: "Run", project: "home"),
        Make.row(.project, "home", title: "Home", project: "home"),
        Make.row(.goal, "7", title: "Cert", project: "acme"),
        Make.row(.project, "acme", title: "Acme", project: "acme"),
    ]

    @Test("groups work first and leads each project with its own envelope")
    func groups() {
        let groups = Envelopes.group(rows, meta: meta)
        #expect(groups.map(\.category) == ["work", "personal"])
        #expect(groups[0].rows.map(\.title) == ["Acme", "Cert"])
        #expect(groups[1].rows.map(\.title) == ["Home", "Run"])
    }

    @Test("filters to the category view, passing everything for all")
    func filter() {
        #expect(Envelopes.filter(rows, view: .work, meta: meta).map(\.title).sorted() == ["Acme", "Cert"])
        #expect(Envelopes.filter(rows, view: .all, meta: meta).count == 4)
    }

    @Test("state labels and colour tokens")
    func labels() {
        #expect(EnvState.allCases.map(\.label) == ["no cap", "on track", "underfunded", "overspent", "snoozed", "done"])
        #expect(EnvState.allCases.map(\.colorToken.rawValue) == EnvState.allCases.map { "st-\($0.rawValue)" })
    }
}

@Suite("week plan bar wording (gui-week-plan-lib.test.ts)")
struct WeekPlanLibTests {
    let factors = ["light": 0.5, "perfect": 0.75, "normal": 1, "ambitious": 1.25]

    @Test("names the factor and the ceiling rule in a mode tooltip")
    func modeTitle() {
        #expect(WeekPlanText.modeTitle(.light, factors: factors).contains("at 50%"))
        #expect(WeekPlanText.modeTitle(.ambitious, factors: factors).contains("at 125%"))
        #expect(WeekPlanText.modeTitle(.light, factors: factors).contains("ceilings ask first"))
        #expect(WeekPlanText.modeTitle(.light, factors: factors) == "A light week: flexible envelopes ask less. Flexible targets at 50%. Committed ceilings ask first.")
        #expect(WeekPlanText.modeTitle(.normal, factors: [:]).contains("at 100%"))
    }

    @Test("writes a ceiling confirm row in hours, flagging billable time")
    func ceilingLine() {
        func ceiling(_ minutes: Int, _ billable: Bool) -> ModeCeiling {
            ModeCeiling(envelopeType: .project, envelopeID: "acme", title: "Acme Corp", standingMinutes: 600, minutes: minutes, billable: billable)
        }
        #expect(WeekPlanText.ceilingLine(ceiling(300, true)) == "Acme Corp: 10h to 5h (billable)")
        #expect(WeekPlanText.ceilingLine(ceiling(315, false)) == "Acme Corp: 10h to 5.25h")
    }

    @Test("describes the lock state")
    func lockLabel() {
        #expect(WeekPlanText.lockLabel(lockedAt: nil, revisions: 0, finished: false) == "Not locked")
        #expect(WeekPlanText.lockLabel(lockedAt: nil, revisions: 0, finished: true) == "Never locked")
        #expect(WeekPlanText.lockLabel(lockedAt: "2026-07-13T08:00:00Z", revisions: 0, finished: false) == "Locked")
        #expect(WeekPlanText.lockLabel(lockedAt: "2026-07-13T08:00:00Z", revisions: 1, finished: false) == "Locked, revised 1 time")
        #expect(WeekPlanText.lockLabel(lockedAt: "2026-07-13T08:00:00Z", revisions: 3, finished: true) == "Locked, revised 3 times")
    }

    @Test("lists verdicts and snoozes, dropping rows with nothing to say")
    func summaryRows() {
        func row(_ title: String, _ status: KeptStatus) -> KeptEnvelopeSummary {
            KeptEnvelopeSummary(envelopeType: .goal, envelopeID: title, title: title, direction: .floor, intendedMinutes: 60, didMinutes: 0, status: status, line: "")
        }
        let rows = WeekPlanText.summaryRows([
            row("a", .kept), row("b", .missed), row("c", .over), row("d", .snoozed),
            row("e", .noTarget), row("f", .inactive), row("g", .noRecord),
        ])
        #expect(rows.map(\.title) == ["a", "b", "c", "d"])
    }

    @Test("mode order and labels")
    func modes() {
        #expect(WeekPlanText.modeOrder.map(Copy.Plan.mode) == ["Light", "Perfect", "Normal", "Ambitious"])
    }
}

@Suite("budgetCardModel (gui-budget-card.test.ts)")
struct BudgetCardTests {
    func model(_ assigned: Int?, snoozed: Bool = false) -> BudgetCardModel {
        BudgetCardModel(assignedMinutes: assigned, confirmedMinutes: 60, scheduledMinutes: 30, snoozed: snoozed)
    }

    func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.005 }

    @Test("capped and under: no overflow, no marker")
    func cappedUnder() {
        let m = model(600)
        #expect(m.state == .capped)
        #expect(!m.over)
        #expect(m.markAt == nil)
        #expect(m.label.hasSuffix("10h assigned"))
        #expect(m.label == "1h + 0.5h activity · 10h assigned")
        #expect(close(m.widths.confirmedIn, 10))
        #expect(close(m.widths.schedIn, 5))
    }

    @Test("capped and over: red overflow with a marker at the cap line")
    func cappedOver() throws {
        let m = model(60)
        #expect(m.over)
        #expect(m.widths.schedOver > 0)
        #expect(close(try #require(m.markAt), (60.0 / 90.0) * 100))
        #expect(m.label.hasSuffix("1h assigned (+50%)"))
    }

    @Test("a real 0h cap: any activity is over, the marker sits at 0")
    func zeroCap() {
        let m = model(0)
        #expect(m.state == .capped)
        #expect(m.over)
        #expect(m.markAt == 0)
        #expect(close(m.widths.confirmedOver + m.widths.schedOver, 100))
        #expect(m.label.hasSuffix("0h assigned (over a 0h cap)"))
    }

    @Test("uncapped: infinity, never over")
    func uncapped() {
        let m = model(nil)
        #expect(m.state == .uncapped)
        #expect(!m.over)
        #expect(m.markAt == nil)
        #expect(m.label.hasSuffix("∞ assigned"))
    }

    @Test("snoozed: labeled snoozed, never over, activity drawn plain")
    func snoozed() {
        let m = model(nil, snoozed: true)
        #expect(m.state == .snoozed)
        #expect(!m.over)
        #expect(m.markAt == nil)
        #expect(m.widths.confirmedOver + m.widths.schedOver == 0)
        #expect(m.label.hasSuffix("· snoozed"))
        #expect(!m.label.contains("∞"))
    }

    @Test("no activity and no cap draws an empty track")
    func empty() {
        let m = BudgetCardModel(assignedMinutes: nil, confirmedMinutes: 0, scheduledMinutes: 0, snoozed: false)
        #expect(m.widths == BudgetCardModel.Widths(confirmedIn: 0, confirmedOver: 0, schedIn: 0, schedOver: 0))
        #expect(m.label == "0h + 0h activity · ∞ assigned")
    }
}

@Suite("theme preference (gui-theme.test.ts)")
struct ThemePrefTests {
    @Test("cycles auto -> light -> dark -> auto")
    func cycles() {
        #expect(ThemePref.auto.next == .light)
        #expect(ThemePref.light.next == .dark)
        #expect(ThemePref.dark.next == .auto)
    }

    @Test("auto clears the pinned scheme; light and dark set it")
    func attribute() {
        #expect(ThemePref.auto.pinnedScheme == nil)
        #expect(ThemePref.dark.pinnedScheme == .dark)
        #expect(ThemePref.light.pinnedScheme == .light)
        #expect(ThemePref.auto.resolved(systemIsDark: true) == .dark)
        #expect(ThemePref.auto.resolved(systemIsDark: false) == .light)
        #expect(ThemePref.light.resolved(systemIsDark: true) == .light)
    }

    @Test("rejects junk from storage")
    func junk() {
        #expect(ThemePref.isThemePref("dark"))
        #expect(!ThemePref.isThemePref("neon"))
        #expect(!ThemePref.isThemePref(nil))
        #expect(ThemePref(stored: "neon") == .auto)
        #expect(ThemePref(stored: nil) == .auto)
        #expect(ThemePref(stored: "dark") == .dark)
        #expect(ThemePref.storageKey == "calendrome-theme")
        #expect(ThemePref.order.map(\.label) == ["Auto", "Light", "Dark"])
    }
}

@Suite("route hash (gui-route.test.ts)")
struct RouteHashTests {
    @Test("reads the week query off any route")
    func parse() {
        #expect(RouteHash.parseWeek("#/?week=2026-07-13") == "2026-07-13")
        #expect(RouteHash.parseWeek("#/budget?week=2026-07-20") == "2026-07-20")
    }

    @Test("returns nil when absent or malformed")
    func parseNil() {
        #expect(RouteHash.parseWeek("") == nil)
        #expect(RouteHash.parseWeek("#/") == nil)
        #expect(RouteHash.parseWeek("#/budget") == nil)
        #expect(RouteHash.parseWeek("#/?other=x") == nil)
        #expect(RouteHash.parseWeek("#/?week=next-week") == nil)
        #expect(RouteHash.parseWeek("#/?week=2026-7-13") == nil)
    }

    @Test("snaps any day to the Monday of its week; Mondays pass through")
    func normalize() {
        #expect(RouteHash.normalizeWeek("2026-10-26") == "2026-10-26")
        #expect(RouteHash.normalizeWeek("2026-10-28") == "2026-10-26")
        #expect(RouteHash.normalizeWeek("2026-11-01") == "2026-10-26") // Sunday belongs to the week before
        #expect(RouteHash.normalizeWeek("2026-11-02") == "2026-11-02")
    }

    @Test("passes nil through and rejects an impossible date")
    func normalizeNil() {
        #expect(RouteHash.normalizeWeek(nil) == nil)
        #expect(RouteHash.normalizeWeek("2026-13-45") == nil)
        #expect(RouteHash.normalizeWeek("2026-02-30") == nil)
    }

    @Test("sets, replaces, and clears the week on a route")
    func hashWithWeek() {
        #expect(RouteHash.hashWithWeek("#/", "2026-07-13") == "#/?week=2026-07-13")
        #expect(RouteHash.hashWithWeek("#/budget", "2026-07-13") == "#/budget?week=2026-07-13")
        #expect(RouteHash.hashWithWeek("#/?week=2026-07-13", "2026-07-20") == "#/?week=2026-07-20")
        #expect(RouteHash.hashWithWeek("#/budget?week=2026-07-13", nil) == "#/budget")
        #expect(RouteHash.hashWithWeek("#/", nil) == "#/")
    }

    @Test("treats an empty hash as the week route and keeps other params")
    func otherParams() {
        #expect(RouteHash.hashWithWeek("", "2026-07-13") == "#/?week=2026-07-13")
        #expect(RouteHash.hashWithWeek("#/?other=x", "2026-07-13") == "#/?other=x&week=2026-07-13")
        #expect(RouteHash.hashWithWeek("#/?other=x&week=2026-07-13", nil) == "#/?other=x")
    }

    @Test("round-trips with the parser")
    func roundTrip() {
        #expect(RouteHash.parseWeek(RouteHash.hashWithWeek("#/budget", "2026-07-13")) == "2026-07-13")
        #expect(RouteHash.parseWeek(RouteHash.hashWithWeek("#/?week=2026-07-13", nil)) == nil)
    }

    @Test("reads a four-digit year off the wrapped route and rejects anything else (gui-wrapped-lib.test.ts)")
    func year() {
        #expect(RouteHash.parseYear("#/wrapped?year=2025") == 2025)
        #expect(RouteHash.parseYear("#/wrapped") == nil)
        #expect(RouteHash.parseYear("#/wrapped?year=25") == nil)
        #expect(RouteHash.parseYear("#/wrapped?year=next") == nil)
        #expect(RouteHash.wrappedHref(year: 2024) == "#/wrapped?year=2024")
    }

    @Test("routes resolve by hash prefix; tabs carry the week")
    func routes() {
        #expect(AppRoute(hash: "#/tasks") == .tasks)
        #expect(AppRoute(hash: "#/budget?week=2026-07-13") == .budget)
        #expect(AppRoute(hash: "#/insights") == .insights)
        #expect(AppRoute(hash: "#/wrapped?year=2025") == .wrapped)
        #expect(AppRoute(hash: "") == .week)
        #expect(AppRoute(hash: "#/?week=2026-07-13") == .week)
        let tabs = RouteTab.tabs(active: .budget, week: "2026-07-13")
        #expect(tabs.map(\.label) == ["Week", "Budget", "Insights", "Wrapped"])
        #expect(tabs.map(\.href) == ["#/?week=2026-07-13", "#/budget?week=2026-07-13", "#/insights?week=2026-07-13", "#/wrapped?week=2026-07-13"])
        #expect(tabs.map(\.isActive) == [false, true, false, false])
    }
}
