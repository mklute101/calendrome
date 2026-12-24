// The category view (work by default), the top bar, the task lists and the
// number / date formatting, on the recorded fixtures and on edge cases.

import Foundation
import Testing
@testable import CalendromeKit

@Suite("JavaScript number and date semantics")
struct PanelFormatTests {
    @Test("toFixed rounds ties away from zero on the exact binary value, unlike printf")
    func toFixed() {
        #expect(JSNumber.toFixed(0.25, 1) == "0.3")
        #expect(String(format: "%.1f", 0.25) == "0.2") // why printf is not used
        #expect(JSNumber.toFixed(0.75, 1) == "0.8")
        #expect(JSNumber.toFixed(1.005, 2) == "1.00") // 1.005 is below the tie in binary, as in JS
        #expect(JSNumber.toFixed(8.75, 1) == "8.8")
        #expect(JSNumber.toFixed(0.05, 1) == "0.1")
        #expect(JSNumber.toFixed(0.04, 1) == "0.0")
        #expect(JSNumber.toFixed(9.96, 1) == "10.0")
        #expect(JSNumber.toFixed(99.5, 0) == "100")
        #expect(JSNumber.toFixed(2.5, 0) == "3")
        #expect(JSNumber.toFixed(-0.25, 1) == "-0.3")
        #expect(JSNumber.toFixed(-0.01, 1) == "-0.0") // as JS; Number("-0.0") then prints "0"
        #expect(JSNumber.trimmed(-0.01, 1) == "0")
        #expect(JSNumber.toFixed(-0.0, 1) == "0.0")
        #expect(JSNumber.toFixed(12, 2) == "12.00")
    }

    @Test("Math.round sends ties up; numbers print bare when whole")
    func roundAndString() {
        #expect(JSNumber.round(0.5) == 1)
        #expect(JSNumber.round(1.5) == 2)
        #expect(JSNumber.round(2.5) == 3)
        #expect(JSNumber.round(-0.5) == 0)
        #expect(JSNumber.round(-1.5) == -1)
        #expect(JSNumber.round(0.49999999999999994) == 0)
        #expect(JSNumber.string(2) == "2")
        #expect(JSNumber.string(1.5) == "1.5")
        #expect(JSNumber.string(-3) == "-3")
        #expect(JSNumber.string(0.1) == "0.1")
        #expect(JSNumber.trimmed(1.0, 1) == "1")
        #expect(JSNumber.trimmed(5.25, 2) == "5.25")
        #expect(JSNumber.trimmed(1.0 / 3, 2) == "0.33")
    }

    @Test("hours and durations")
    func hours() {
        #expect(PanelFormat.hours(0) == "0h")
        #expect(PanelFormat.hours(15) == "0.3h")
        #expect(PanelFormat.hours(45) == "0.8h")
        #expect(PanelFormat.hours(60) == "1h")
        #expect(PanelFormat.hours(90) == "1.5h")
        #expect(PanelFormat.hours(1) == "0h") // 0.0167 rounds to 0
        #expect(PanelFormat.hours(-120) == "-2h")
        #expect(PanelFormat.duration(0) == "0m")
        #expect(PanelFormat.duration(59) == "59m")
        #expect(PanelFormat.duration(60) == "1h")
        #expect(PanelFormat.duration(95) == "1h 35m")
    }

    @Test("instants parse as `new Date(string)` does")
    func instants() throws {
        let utc = try #require(TimeZone(identifier: "UTC"))
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let base = try #require(PanelInstant.date(from: "2026-10-16T12:45:00Z"))
        #expect(PanelInstant.date(from: "2026-10-16T12:45:00.000Z") == base)
        #expect(PanelInstant.date(from: "2026-10-16T08:45:00-04:00") == base)
        #expect(PanelInstant.date(from: "2026-10-16T21:45:00+09:00") == base)
        #expect(PanelInstant.date(from: "2026-10-16T21:45+0900") == base)
        // Zoneless date-time: local. Date-only: UTC midnight.
        #expect(PanelInstant.date(from: "2026-10-16T21:45:00", timeZone: tokyo) == base)
        #expect(PanelInstant.date(from: "2026-10-16T12:45:00", timeZone: utc) == base)
        let midnight = try #require(PanelInstant.date(from: "2026-10-16", timeZone: tokyo))
        #expect(PanelInstant.date(from: "2026-10-16T00:00:00Z") == midnight)
        #expect(PanelInstant.date(from: "not a date") == nil)
        #expect(PanelInstant.date(from: "2026-02-31") == nil)
        #expect(PanelFormat.time("garbage") == "Invalid Date")
    }

    @Test("the local day and the Monday depend on the viewer's zone, not UTC")
    func localDays() throws {
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        // Sunday evening in New York is already Monday in Tokyo.
        let instant = try #require(PanelInstant.date(from: "2026-10-19T02:00:00Z"))
        #expect(PanelFormat.localISODate(instant, timeZone: newYork) == "2026-10-18")
        #expect(PanelFormat.getMonday(instant, timeZone: newYork) == "2026-10-12")
        #expect(PanelFormat.localISODate(instant, timeZone: tokyo) == "2026-10-19")
        #expect(PanelFormat.getMonday(instant, timeZone: tokyo) == "2026-10-19")
        #expect(PanelFormat.time(instant, timeZone: newYork) == "10:00 PM")
        #expect(PanelFormat.time(instant, timeZone: tokyo) == "11:00 AM")
        #expect(PanelFormat.dayName("2026-10-18") == "Sun")
        #expect(PanelFormat.dayName("2026-10-12") == "Mon")
        #expect(PanelFormat.weekRange("2026-10-12") == "Oct 12 – Oct 18")
        #expect(PanelFormat.addDays("2026-12-28", 7) == "2027-01-04")
        // Across a daylight-saving change the calendar day still steps by one.
        #expect(PanelFormat.addDays("2026-03-07", 1) == "2026-03-08")
        #expect(PanelFormat.addDays("2026-03-08", 1) == "2026-03-09")
    }

    @Test("snooze presets: tomorrow, the next Monday (never today), clear")
    func presets() throws {
        let utc = try #require(TimeZone(identifier: "UTC"))
        func untils(_ day: String) throws -> [String?] {
            let now = try #require(PanelInstant.date(from: "\(day)T12:00:00Z"))
            return SnoozePreset.presets(now: now, timeZone: utc).map(\.until)
        }
        #expect(try untils("2026-10-16") == ["2026-10-17", "2026-10-19", nil]) // Friday
        #expect(try untils("2026-10-18") == ["2026-10-19", "2026-10-19", nil]) // Sunday
        #expect(try untils("2026-10-19") == ["2026-10-20", "2026-10-26", nil]) // Monday: a week on
        let now = try #require(PanelInstant.date(from: "2026-10-16T12:00:00Z"))
        #expect(SnoozePreset.presets(now: now, timeZone: utc).map(\.label) == ["+1 day", "Next Monday", "Clear snooze"])
    }
}

@Suite("Category view, top bar and task lists on the recorded fixtures")
struct PanelViewTests {
    let meta: ProjectMeta
    let week: WeekPayload
    let tasks: [TaskItem]

    init() throws {
        meta = ProjectMeta(projects: try Fixtures.decode([Project].self, get: "projects"))
        week = try Fixtures.decode(WeekPayload.self, get: "week")
        tasks = try Fixtures.decode(TasksPayload.self, get: "tasks").tasks
    }

    @Test("the view defaults to work, so a screen-share shows no personal item")
    func workDefault() {
        #expect(CategoryView.default == .work)
        #expect(CategoryView(stored: nil) == .work)
        #expect(CategoryView(stored: "") == .work)
        #expect(CategoryView(stored: "all") == .all)
        #expect(CategoryView(stored: "personal").rawValue == "personal")
        #expect(CategoryView.storageKey == "calendrome-category-view")
        #expect(CategoryView.work.wrappedCategory == "work")
        #expect(CategoryView.all.wrappedCategory == nil)

        let personal = Set(meta.entries.filter { $0.value.categoryID != "work" }.keys)
        #expect(!personal.isEmpty)
        let filtered = CategoryView.default.filter(week, meta: meta)
        func leaks(_ ids: [String?]) -> Bool { ids.contains { $0.map(personal.contains) ?? false } }
        #expect(!leaks(filtered.tasks.map(\.projectID)))
        #expect(!leaks(filtered.placements.map(\.projectID)))
        #expect(!leaks(filtered.habitInstances.map(\.projectID)))
        #expect(!leaks(filtered.timeLogs.map(\.projectID)))
        #expect(!leaks(filtered.calendarEvents.map(\.projectID)))
        #expect(!leaks(filtered.budgets.map(\.projectID)))
        #expect(!leaks(filtered.goals.map(\.projectID)))
        #expect(!leaks(filtered.habitScores.map(\.projectID)))
        #expect(!leaks((filtered.agentLane ?? []).map(\.projectID)))
        // The demo week does hold personal items; the work view drops them.
        #expect(leaks(week.goals.map(\.projectID)))
        #expect(filtered.goals.isEmpty)
        #expect(filtered.habitScores.isEmpty)
        #expect(filtered.placements.count < week.placements.count)

        // Every view model takes the view: none shows a personal row under work.
        let rail = EnvelopeRailModel(envelopes: week.envelopes, supply: week.supply, meta: meta, view: .default, weekStart: week.start)
        #expect(rail.groups.map(\.category) == ["work"])
        #expect(!leaks(rail.groups.flatMap(\.rows).map(\.row.projectID)))
        let panel = TaskPanelModel(tasks: tasks, meta: meta, view: .default, goals: filtered.goals, habitScores: filtered.habitScores)
        #expect(panel.commitments.isEmpty)
        let slot = PlaceSlot(day: "2026-10-14", startISO: "2026-10-14T13:00:00Z", timeZone: TimeZone(identifier: "UTC")!)
        let picker = PlacePickerModel(tasks: tasks, goals: filtered.goals, habits: filtered.habitScores, meta: meta, view: .default, slot: slot)
        #expect(!leaks(picker.rows.map(\.projectID)))
        let budget = BudgetViewModel(weekStart: week.start, envelopes: week.envelopes, supply: week.supply, meta: meta, view: .default)
        #expect(!leaks(budget.groups.flatMap(\.rows).map(\.row.projectID)))
        #expect(!leaks(budget.groups.flatMap(\.rows).flatMap(\.sources).map(\.source.projectID)))
    }

    @Test("all passes the payload through untouched; unassigned items show in every view")
    func allAndUnassigned() {
        #expect(CategoryView.all.filter(week, meta: meta) == week)
        #expect(CategoryView.work.showsOptional(projectID: nil, meta: meta))
        #expect(CategoryView.work.showsOptional(projectID: "", meta: meta))
        #expect(!CategoryView.work.showsOptional(projectID: "hollow", meta: meta))
        // A project the metadata does not know files under work, as the SPA's `?? 'work'`.
        #expect(CategoryView.work.shows(projectID: "ghost", meta: meta))
        #expect(!CategoryView(rawValue: "personal").shows(projectID: "ghost", meta: meta))
        var withMeeting = week
        withMeeting.calendarEvents.append(CalendarEvent(id: "x", calendarID: "c", projectID: nil, summary: "Dentist", start: "2026-10-14T13:00:00Z", end: "2026-10-14T14:00:00Z", durationMinutes: 60, isMeeting: 1, status: .unconfirmed))
        #expect(CategoryView.work.filter(withMeeting, meta: meta).calendarEvents.contains { $0.id == "x" })
    }

    @Test("prefs: timeline by default, the rail open by default")
    func prefs() {
        #expect(WeekViewMode(stored: nil) == .timeline)
        #expect(WeekViewMode(stored: "compact") == .compact)
        #expect(WeekViewMode(stored: "junk") == .timeline)
        #expect(WeekViewMode.storageKey == "calendrome-view")
        #expect(WeekViewMode.timeline.allowsPlacement)
        #expect(!WeekViewMode.compact.allowsPlacement)
        #expect(!RailPref.isCollapsed(stored: nil))
        #expect(RailPref.isCollapsed(stored: "collapsed"))
        #expect(!RailPref.isCollapsed(stored: "open"))
        #expect(RailPref.storedValue(collapsed: true) == "collapsed")
        #expect(RailPref.storageKey == "calendrome-rail")
    }

    @Test("the top bar per route")
    func topBar() throws {
        let now = try #require(CanonicalUTC.date(from: "2026-10-16T12:45:00Z"))
        let weekBar = TopBarModel(route: .week, week: "2026-10-12", view: .work, theme: .auto, data: week, viewMode: .timeline, panelOpen: true, now: now)
        #expect(weekBar.brand == "Calendrome")
        #expect(weekBar.tabs.map(\.label) == ["Week", "Budget", "Insights", "Wrapped"])
        #expect(weekBar.tabs.first { $0.isActive }?.route == .week)
        #expect(weekBar.tabs[1].href == "#/budget?week=2026-10-12")
        #expect(weekBar.center == .weekNavigation(label: "Oct 12 – Oct 18", previous: "2026-10-05", next: "2026-10-19"))
        #expect(weekBar.categories.map(\.label) == ["Work", "All"])
        #expect(weekBar.categories.map(\.isActive) == [true, false])
        #expect(weekBar.categories[0].tooltip == "Show only work projects (screen-share safe)")
        #expect(weekBar.layouts.map(\.label) == ["Timeline", "Compact"])
        #expect(weekBar.layouts.map(\.isActive) == [true, false])
        #expect(weekBar.trailingButton == TopBarModel.TrailingButton(label: "Tasks", tooltip: "Show pending tasks", isActive: true))
        #expect(weekBar.theme.label == "Auto")
        #expect(weekBar.theme.tooltip == "Theme: Auto — click to change")
        #expect(weekBar.theme.next == .light)
        #expect(weekBar.syncBadge?.text == "calendar synced 2d ago")
        #expect(weekBar.syncBadge?.tone == .stale)
        #expect(weekBar.errorLine == nil)

        let loading = TopBarModel(route: .week, week: "2026-10-12", view: .all, theme: .dark, error: "500 Internal Server Error")
        #expect(loading.center == .weekNavigation(label: "…", previous: "2026-10-05", next: "2026-10-19"))
        #expect(loading.syncBadge == nil)
        #expect(loading.errorLine == "Error: 500 Internal Server Error")
        #expect(loading.categories.map(\.isActive) == [false, true])

        let budget = TopBarModel(route: .budget, week: "2026-10-12", view: .work, theme: .light)
        #expect(budget.trailingButton?.label == "Recent Moves")
        #expect(budget.layouts.isEmpty)
        #expect(TopBarModel(route: .insights, week: "2026-10-12", view: .work, theme: .light).trailingButton == nil)
        #expect(TopBarModel(route: .tasks, week: "2026-10-12", view: .work, theme: .light).center == .title("Pending tasks"))
        #expect(TopBarModel(route: .wrapped, week: "2026-10-12", view: .work, theme: .light).center == TopBarModel.Center.none)
    }

    @Test("week navigation: the route's week, else this week in the viewer's zone")
    func navigation() throws {
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let now = try #require(CanonicalUTC.date(from: "2026-10-18T20:00:00Z")) // Monday morning in Tokyo
        #expect(WeekNavigation(hash: "#/budget?week=2026-07-15", now: now, timeZone: tokyo).weekStart == "2026-07-13")
        #expect(WeekNavigation(hash: "#/", now: now, timeZone: tokyo).weekStart == "2026-10-19")
        #expect(WeekNavigation(hash: "#/?week=junk", now: now, timeZone: TimeZone(identifier: "UTC")!).weekStart == "2026-10-12")
        #expect(WeekNavigation.today(now: now, timeZone: tokyo) == "2026-10-19")
        let nav = WeekNavigation(weekStart: "2026-10-12")
        #expect(nav.previous == "2026-10-05")
        #expect(nav.next == "2026-10-19")
        #expect(nav.label == "Oct 12 – Oct 18")
    }

    @Test("the tasks page: search, project filter, the three sorts")
    func tasksPage() {
        let page = TasksPageModel(tasks: tasks, meta: meta, view: .work)
        #expect(!page.showsControls)
        guard case let .groups(groups) = page.content else { Issue.record("priorities tab shows groups"); return }
        #expect(groups.map(\.label) == ["High", "Medium", "Low"])
        #expect(groups.map(\.count) == [7, 16, 3])
        #expect(groups.flatMap(\.rows).allSatisfy { !$0.isDraggable }) // no grid to drop on
        #expect(page.projectOptions.map(\.label) == ["All projects", "Aurelia Luxe rebrand", "Agency ops", "Holiday campaign pitch"])
        #expect(page.projectOptions.map(\.id) == ["", "luxe", "ops", "pitch"])

        func ids(_ search: String = "", project: String = "", sort: TaskSortKey = .priority) -> [Int] {
            let model = TasksPageModel(tasks: tasks, meta: meta, view: .work, tab: .tasks, search: search, projectFilter: project, sort: sort)
            guard case let .rows(rows) = model.content else { return [] }
            return rows.map(\.id)
        }
        #expect(ids("TIMESHEET") == [23, 8, 15, 21])
        #expect(ids(project: "ops") == [23, 8, 15, 21])
        #expect(ids("moodboards", project: "luxe") == [9, 5])
        #expect(ids(sort: .duration).prefix(3) == [16, 11, 1]) // 300, 300, 240: ties keep the incoming order
        #expect(ids(sort: .due) == tasks.map(\.id).sorted()) // no due dates in the demo: by id
        let none = TasksPageModel(tasks: tasks, meta: meta, view: .work, tab: .tasks, search: "zzz")
        #expect(none.content == .empty("No matching tasks."))
        #expect(none.showsControls)
        #expect(TasksPageModel(tasks: [], meta: meta, view: .work).content == .empty("No pending tasks."))
        #expect(TasksPageModel(tasks: [], meta: meta, view: .work, error: "boom").errorLine == "Error: boom")
        #expect(TaskSortKey.allCases.map(\.label) == ["Sort: priority", "Sort: due", "Sort: duration"])
    }

    @Test("the panel's Tasks tab searches title and notes")
    func panelSearch() {
        let noted = tasks + [Make.task(900, "Call the printer", project: "luxe", notes: "Ask about FOIL stamping")]
        let found = TaskPanelModel(tasks: noted, meta: meta, view: .work, tab: .tasks, search: "foil")
        guard case let .rows(rows) = found.content else { Issue.record("search finds the note"); return }
        #expect(rows.map(\.id) == [900])
        #expect(found.showsSearch)
        #expect(!TaskPanelModel(tasks: noted, meta: meta, view: .work).showsSearch)
        #expect(TaskPanelModel(tasks: noted, meta: meta, view: .work, tab: .tasks, search: "nothing").content == .empty("No matching tasks."))
    }

    @Test("due dates sort before undated, then by id; an unknown priority is a tie")
    func compare() {
        let a = Make.task(1, "a", due: "2026-10-20"), b = Make.task(2, "b", due: "2026-10-15"), c = Make.task(3, "c"), d = Make.task(4, "d", priority: .high)
        #expect(TaskSorting.sorted([a, b, c, d], by: TaskSorting.compare).map(\.id) == [4, 2, 1, 3])
        #expect(TaskSorting.compare(Make.task(1, "a", priority: .unknown("URGENT")), d) == .orderedSame)
        #expect(TaskSorting.compare(a, a) == .orderedSame)
    }
}
