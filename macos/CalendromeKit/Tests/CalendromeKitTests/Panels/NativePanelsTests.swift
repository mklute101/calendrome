// The native-only panel models: supply summary and overcommit hint (#126),
// goal pace, a habit's open instances.

import Foundation
import Testing
@testable import CalendromeKit

@Suite("Native panel models")
struct NativePanelsTests {
    let meta: ProjectMeta
    let week: WeekPayload

    init() throws {
        meta = ProjectMeta(projects: try Fixtures.decode([Project].self, get: "projects"))
        week = try Fixtures.decode(WeekPayload.self, get: "week")
    }

    @Test("a week with room reads To assign and carries no hint")
    func roomy() {
        let model = SupplySummaryModel(supply: week.supply, envelopes: week.envelopes, meta: meta, view: .all)
        #expect(!model.isOvercommitted)
        #expect(model.label == Copy.Rail.toAssign)
        #expect(model.value == Format.hours(week.supply.toBeAssignedMinutes))
        #expect(model.tooltip == Copy.Rail.supplyTooltip)
        #expect(model.hint == nil)
    }

    @Test("an overcommitted week names the overage, the fix and the largest assignments")
    func overcommitted() {
        var supply = week.supply
        supply.assignedMinutes = supply.totalSupplyMinutes + 468
        supply.toBeAssignedMinutes = -468
        let model = SupplySummaryModel(supply: supply, envelopes: week.envelopes, meta: meta, view: .all)
        #expect(model.isOvercommitted)
        #expect(model.label == Copy.Rail.overcommitted)
        #expect(model.value == "7.8h")
        #expect(model.tooltip.hasPrefix(Copy.Rail.supplyTooltip))
        #expect(model.tooltip.contains("lower an Assigned cell"))
        let hint = try! #require(model.hint)
        #expect(hint.headline == "You've promised 7.8h more than the week holds.")
        #expect(hint.fix.contains("A pull won't help"))
        #expect(hint.suggestions.count == SupplySummaryModel.maxSuggestions)
        let assigned = hint.suggestions.map { $0.row.assigned ?? 0 }
        #expect(assigned == assigned.sorted(by: >))
        let top = week.envelopes.filter { $0.funding != .snoozed }.compactMap(\.assigned).max()
        #expect(assigned.first == top)
        #expect(hint.suggestions[0].label == "Trim \(hint.suggestions[0].row.title) (\(Format.hours(assigned[0])))")
    }

    @Test("the hint suggests only what the category view shows, never a snoozed envelope")
    func hintRespectsView() {
        var supply = week.supply
        supply.toBeAssignedMinutes = -60
        let work = SupplySummaryModel(supply: supply, envelopes: week.envelopes, meta: meta, view: .work)
        for suggestion in work.hint?.suggestions ?? [] {
            #expect(meta.category(of: suggestion.row.projectID) == "work")
            #expect(suggestion.row.funding != .snoozed)
        }
        let none = SupplySummaryModel(supply: supply)
        #expect(none.hint?.suggestions.isEmpty == true)
    }

    @Test("a goal's pace follows its status line")
    func pace() {
        #expect(!week.goals.isEmpty)
        for goal in week.goals {
            let model = GoalItemModel(goal: goal, meta: meta)
            switch model.pace {
            case .behind:
                #expect(model.statusLine == Copy.Commitments.behind)
                #expect(model.paceLabel == "Behind")
            case .needed:
                #expect(model.statusLine == Copy.Commitments.neededThisWeek(Format.hours(goal.progress.neededThisWeek)))
                #expect(model.paceLabel == "\(Format.hours(goal.progress.neededThisWeek)) to go")
            case .complete:
                #expect(model.statusLine == Copy.Commitments.complete)
            case .funded:
                #expect(model.statusLine == Copy.Commitments.funded)
                #expect(model.paceLabel == "On pace")
            }
        }
        var behind = week.goals[0]
        behind.progress.status = .behind
        #expect(GoalItemModel(goal: behind, meta: meta).pace == .behind)
        #expect(GoalChipPace.behind.color == .stOverspent)
    }

    @Test("a habit's open instances are the planned ones, in start order, labelled in the viewer's zone")
    func openInstances() throws {
        let zone = ViewerZone(TimeZone(identifier: "America/New_York")!)
        let planned = week.habitInstances.filter { $0.status == .planned }
        let habitID = try #require(planned.first?.habitID)
        let rows = HabitSessionRow.open(habitID: habitID, in: week.habitInstances, zone: zone)
        #expect(rows.map(\.id) == planned.filter { $0.habitID == habitID }.sorted { $0.startAt < $1.startAt }.map(\.id))
        let first = try #require(rows.first)
        #expect(first.when == "\(Format.dayName(zone.localISODate(zone.date(first.instance.startAt)!))) \(Format.time(first.instance.startAt, zone: zone))")
        #expect(first.doneLabel == "Done: \(first.when)")
        #expect(first.skipLabel == "Skip: \(first.when)")
        #expect(HabitSessionRow.open(habitID: -1, in: week.habitInstances, zone: zone).isEmpty)
        var done = week.habitInstances
        for index in done.indices { done[index].status = .complete }
        #expect(HabitSessionRow.open(habitID: habitID, in: done, zone: zone).isEmpty)
    }

    @Test("a task is overdue only once its due day is before today")
    func overdue() throws {
        let tasks = try Fixtures.decode(TasksPayload.self, get: "tasks").tasks
        var task = try #require(tasks.first)
        task.due = "2026-10-15"
        task.priority = .critical
        let row = TaskRowModel(task: task, meta: meta)
        #expect(row.isOverdue(today: "2026-10-16"))
        #expect(!row.isOverdue(today: "2026-10-15"))
        #expect(!row.isOverdue(today: "2026-10-14"))
        #expect(row.priorityLabel == "Critical")
        #expect(row.priorityColor == .stOverspent)
        #expect(row.accessibilityLabel.hasPrefix(task.title))
        task.due = nil
        task.priority = .low
        let undated = TaskRowModel(task: task, meta: meta)
        #expect(!undated.isOverdue(today: "2026-10-16"))
        #expect(undated.priorityColor == .textMuted)
        task.due = "2026-10-15T09:00:00Z"
        #expect(TaskRowModel(task: task, meta: meta).isOverdue(today: "2026-10-16"))
    }
}
