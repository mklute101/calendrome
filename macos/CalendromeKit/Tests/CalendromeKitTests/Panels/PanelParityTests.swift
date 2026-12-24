// The Swift view models against the React SPA itself. Fixtures/panels/
// ts-parity.json is what the SPA's own libs return and its own components
// render for the recorded GET fixtures (macos/scripts/record-panel-parity.sh).
// Each test rebuilds the same shape from a Swift view model and diffs it.

import Foundation
import Testing
@testable import CalendromeKit

extension JSON {
    var array: [JSON] {
        if case .array(let items) = self { return items }
        return []
    }

    var double: Double? {
        if case .number(let v) = self { return v }
        return nil
    }

    var bool: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }

    /// Walks object keys; `.null` when any is missing.
    func at(_ keys: String...) -> JSON {
        keys.reduce(self) { $0[$1] ?? .null }
    }

    func decode<T: Decodable>(_ type: T.Type = T.self) throws -> T {
        try JSONDecoder().decode(T.self, from: data)
    }

    /// Numbers rounded to six places, so percent widths compare across runtimes.
    var rounded: JSON {
        switch self {
        case .number(let v): .number((v * 1e6).rounded() / 1e6)
        case .array(let items): .array(items.map(\.rounded))
        case .object(let dict): .object(dict.mapValues(\.rounded))
        default: self
        }
    }

    struct Missing: Error, CustomStringConvertible { var description: String }

    func reqInt() throws -> Int {
        guard let v = int else { throw Missing(description: "not a number: \(self)") }
        return v
    }

    func reqString() throws -> String {
        guard let v = string else { throw Missing(description: "not a string: \(self)") }
        return v
    }

    func reqDouble() throws -> Double {
        guard let v = double else { throw Missing(description: "not a number: \(self)") }
        return v
    }

    func reqBool() throws -> Bool {
        guard let v = bool else { throw Missing(description: "not a bool: \(self)") }
        return v
    }

    static func from(_ value: String?) -> JSON { value.map(JSON.string) ?? .null }
    static func from(_ value: Double?) -> JSON { value.map(JSON.number) ?? .null }
    static func from(_ values: [String]) -> JSON { .array(values.map(JSON.string)) }
}

/// Everything the parity tests share: the SPA's recording and the same inputs it used.
struct Parity {
    let ts: JSON
    let timeZone: TimeZone
    let now: Date
    let weekStart: String
    let meta: ProjectMeta
    let week: WeekPayload
    let tasks: [TaskItem]
    let envelopes: [BudgetEnvelope]
    static let views = ["work", "all", "personal"]

    init() throws {
        ts = try JSON(data: Data(contentsOf: Fixtures.root.appendingPathComponent("panels/ts-parity.json")))
        let zone = try ts.at("timezone").reqString()
        let stamp = try ts.at("now").reqString()
        timeZone = try #require(TimeZone(identifier: zone))
        now = try #require(CanonicalUTC.date(from: stamp))
        weekStart = try ts.at("week").reqString()
        meta = ProjectMeta(projects: try Fixtures.decode([Project].self, get: "projects"))
        week = try Fixtures.decode(WeekPayload.self, get: "week")
        tasks = try Fixtures.decode(TasksPayload.self, get: "tasks").tasks
        envelopes = try Fixtures.decode(EnvelopesPayload.self, get: "envelopes").envelopes
    }

    func expectSame(_ swift: JSON, _ recorded: JSON, _ label: String, sourceLocation: SourceLocation = #_sourceLocation) {
        if let diff = JSON.firstDifference(swift.rounded, recorded.rounded) {
            Issue.record("\(label): Swift vs SPA differ at \(diff)", sourceLocation: sourceLocation)
        }
    }
}

@Suite("Parity with the React SPA")
struct PanelParityTests {
    let p: Parity

    init() throws {
        p = try Parity()
    }

    // MARK: lib/dates.ts

    @Test("fmtHours, fmtDuration, fmtDate, fmtTime, addDays, getMonday")
    func dates() throws {
        let d = p.ts.at("dates")
        for pair in d.at("fmtHours").array {
            #expect(PanelFormat.hours(try pair.array[0].reqInt()) == pair.array[1].string, "fmtHours(\(pair.array[0]))")
        }
        for pair in d.at("fmtDuration").array {
            #expect(PanelFormat.duration(try pair.array[0].reqInt()) == pair.array[1].string, "fmtDuration(\(pair.array[0]))")
        }
        for pair in d.at("fmtDate").array {
            #expect(PanelFormat.date(try pair.array[0].reqString()) == pair.array[1].string)
        }
        for pair in d.at("fmtTime").array {
            #expect(PanelFormat.time(try pair.array[0].reqString(), timeZone: p.timeZone) == pair.array[1].string, "fmtTime(\(pair.array[0]))")
        }
        for pair in d.at("localISODate").array {
            let stamp = try pair.array[0].reqString()
            let date = try #require(PanelInstant.date(from: stamp))
            #expect(PanelFormat.localISODate(date, timeZone: p.timeZone) == pair.array[1].string)
        }
        for pair in d.at("getMonday").array {
            let stamp = try pair.array[0].reqString()
            let date = try #require(PanelInstant.date(from: stamp))
            #expect(PanelFormat.getMonday(date, timeZone: p.timeZone) == pair.array[1].string, "getMonday(\(pair.array[0]))")
        }
        for triple in d.at("addDays").array {
            #expect(PanelFormat.addDays(try triple.array[0].reqString(), try triple.array[1].reqInt()) == triple.array[2].string)
        }
        #expect(PanelFormat.localISODate(p.now, timeZone: p.timeZone) == d.at("today").string)
        #expect(d.at("fmtHours").array.count > 30)
    }

    @Test("snooze presets")
    func snoozePresets() {
        let presets = SnoozePreset.presets(now: p.now, timeZone: p.timeZone)
        let swift = JSON.array(presets.map { .object(["label": .string($0.label), "until": .from($0.until)]) })
        p.expectSame(swift, p.ts.at("dates", "snoozePresets"), "snoozePresets")
    }

    // MARK: lib/route.ts, lib/theme.ts

    @Test("route hash helpers")
    func route() throws {
        let r = p.ts.at("route")
        for pair in r.at("normalizeWeek").array {
            #expect(RouteHash.normalizeWeek(pair.array[0].string) == pair.array[1].string, "normalizeWeek(\(pair.array[0]))")
        }
        for triple in r.at("hashWithWeek").array {
            #expect(RouteHash.hashWithWeek(try triple.array[0].reqString(), triple.array[1].string) == triple.array[2].string, "hashWithWeek(\(triple.array[0]))")
        }
        for pair in r.at("parseWeek").array {
            #expect(RouteHash.parseWeek(try pair.array[0].reqString()) == pair.array[1].string)
        }
        for pair in r.at("parseYear").array {
            #expect(RouteHash.parseYear(try pair.array[0].reqString()) == pair.array[1].int)
        }
    }

    @Test("theme order, labels and cycle")
    func theme() {
        let swift = JSON.array(ThemePref.order.map {
            .object(["pref": .string($0.rawValue), "label": .string($0.label), "next": .string($0.next.rawValue)])
        })
        p.expectSame(swift, p.ts.at("theme"), "theme")
    }

    // MARK: lib/colors.ts

    func metaJSON(_ meta: ProjectMeta) -> JSON {
        .object(meta.entries.mapValues {
            .object(["name": .string($0.name), "color": .string($0.color), "category_id": .string($0.categoryID)])
        })
    }

    @Test("buildProjectMeta and colorOf")
    func colors() throws {
        p.expectSame(metaJSON(p.meta), p.ts.at("projectMeta"), "projectMeta")
        for pair in p.ts.at("colorOf").array {
            #expect(p.meta.color(of: pair.array[0].string) == pair.array[1].string)
        }
        // Twelve projects with one stored colour: the palette wraps by list position.
        let projects = (0..<12).map {
            Project(id: "p\($0)", name: "P\($0)", prefix: "P\($0)", color: $0 == 3 ? "#123456" : nil, categoryID: $0 % 2 == 1 ? "personal" : nil)
        }
        p.expectSame(metaJSON(ProjectMeta(projects: projects)), p.ts.at("projectMetaNoColors"), "projectMetaNoColors")
    }

    // MARK: lib/envelope-state.ts, lib/budget-card.ts

    @Test("rowState, groupEnvelopes and filterEnvelopes per view")
    func envelopeGroups() {
        let states = JSON.array(p.envelopes.map {
            let state = EnvState(row: $0)
            return .array([.string(Envelopes.key($0)), .string(state.rawValue), .string(state.label)])
        })
        p.expectSame(states, p.ts.at("envelopes", "rowState"), "rowState")
        for view in Parity.views {
            let groups = Envelopes.group(Envelopes.filter(p.envelopes, view: CategoryView(rawValue: view), meta: p.meta), meta: p.meta)
            let swift = JSON.array(groups.map { .object(["category": .string($0.category), "rows": .from($0.rows.map(Envelopes.key))]) })
            p.expectSame(swift, p.ts.at("envelopes", "groups", view), "groups[\(view)]")
        }
    }

    func cardJSON(_ m: BudgetCardModel) -> JSON {
        .object([
            "state": .string(m.state.rawValue),
            "widths": .object([
                "confirmedIn": .number(m.widths.confirmedIn), "confirmedOver": .number(m.widths.confirmedOver),
                "schedIn": .number(m.widths.schedIn), "schedOver": .number(m.widths.schedOver),
            ]),
            "over": .bool(m.over),
            "markAt": .from(m.markAt),
            "label": .string(m.label),
        ])
    }

    @Test("budgetCardModel for the week's budgets and the edge cases")
    func budgetCards() throws {
        let cases = p.ts.at("budgetCards").array
        #expect(cases.count >= 15)
        for (i, c) in cases.enumerated() {
            let input = c.at("input")
            let model = BudgetCardModel(
                assignedMinutes: input.at("assigned_minutes").int,
                confirmedMinutes: try input.at("confirmed_minutes").reqInt(),
                scheduledMinutes: try input.at("scheduled_minutes").reqInt(),
                snoozed: try input.at("snoozed").reqBool()
            )
            p.expectSame(cardJSON(model), c.at("model"), "budgetCards[\(i)] \(input)")
        }
    }

    // MARK: lib/week-plan.ts, WeekPlanBar.tsx

    @Test("mode labels and tooltips, lock labels, summary rows, ceiling lines")
    func weekPlanLib() throws {
        let plan = try Fixtures.decode(WeekPlanPayload.self, get: "week-plan")
        let modes = JSON.array(WeekPlanText.modeOrder.map {
            .object(["mode": .string($0.rawValue), "label": .string(Copy.Plan.mode($0)), "title": .string(WeekPlanText.modeTitle($0, factors: plan.factors))])
        })
        p.expectSame(modes, p.ts.at("weekPlan", "modes"), "modes")
        for name in ["week-plan", "week-plan-prev", "week-plan-after-writes"] {
            let plan = try Fixtures.decode(WeekPlanPayload.self, get: name)
            let swift = JSON.object([
                "lock": .string(WeekPlanText.lockLabel(plan)),
                "rows": .from(WeekPlanText.summaryRows(plan.summary.envelopes).map { "\($0.envelopeType.rawValue):\($0.envelopeID)" }),
            ])
            p.expectSame(swift, p.ts.at("weekPlan", "plans", name), "plans[\(name)]")
        }
        let needs = try Fixtures.exchange("week-mode-needs-confirmation").response.body.decode(WeekModeResult.self)
        p.expectSame(.from(needs.needsConfirmation.map(WeekPlanText.ceilingLine)), p.ts.at("weekPlan", "ceilings"), "ceilings")
    }

    func planBarJSON(_ bar: WeekPlanBarModel) -> JSON {
        .object([
            "finished": .bool(bar.isFinished),
            "modes": .array(bar.modes.map {
                .object(["label": .string($0.label), "pressed": .bool($0.isActive), "title": .string($0.tooltip), "disabled": .bool($0.isDisabled)])
            }),
            "lock": .string(bar.lockLabel),
            "locked": .string(bar.isLocked ? "yes" : "no"),
            "lockButton": bar.showsLockButton ? .object(["title": .string(Copy.Plan.lockTooltip), "disabled": .bool(bar.lockDisabled)]) : .null,
            "kept": .string(bar.keptLine),
            "toggle": bar.showsDetailToggle ? .string(bar.detailToggleLabel) : .null,
            "confirm": bar.confirm.map { c in
                .object([
                    "head": .string(c.heading),
                    "rows": .from(c.rows.map(\.line)),
                    "actions": .array([
                        .object(["label": .string(c.scaleLabel), "disabled": .bool(c.scaleDisabled)]),
                        .object(["label": .string(c.leaveLabel), "disabled": .bool(c.leaveDisabled)]),
                    ]),
                ])
            } ?? .null,
        ])
    }

    @Test("the week plan bar as rendered: this week, a finished week, a locked week, the confirm step")
    func planBar() throws {
        for name in ["week-plan", "week-plan-prev", "week-plan-after-writes"] {
            let plan = try Fixtures.decode(WeekPlanPayload.self, get: name)
            p.expectSame(planBarJSON(WeekPlanBarModel(plan: plan)), p.ts.at("planBar", name), "planBar[\(name)]")
        }
        let plan = try Fixtures.decode(WeekPlanPayload.self, get: "week-plan")
        let needs = try Fixtures.exchange("week-mode-needs-confirmation").response.body.decode(WeekModeResult.self)
        let pending = try #require(PendingMode(mode: .ambitious, result: needs))
        p.expectSame(planBarJSON(WeekPlanBarModel(plan: plan, pending: pending)), p.ts.at("planBar", "pending"), "planBar[pending]")
        p.expectSame(planBarJSON(WeekPlanBarModel(plan: plan, pending: pending, busy: true)), p.ts.at("planBar", "busy"), "planBar[busy]")
    }

    // MARK: TaskRow.tsx, TaskPanel.tsx, CommitmentSections.tsx

    @Test("visibleTasks per view and compareTasks on a shuffled board")
    func taskOrder() throws {
        for view in Parity.views {
            let ids = TaskSorting.visibleTasks(p.tasks, meta: p.meta, view: CategoryView(rawValue: view)).map(\.id)
            #expect(ids == p.ts.at("tasks", view).array.compactMap(\.int), "visibleTasks[\(view)]")
        }
        let shuffled: [TaskItem] = try p.ts.at("compareTasksInput").decode()
        #expect(TaskSorting.sorted(shuffled, by: TaskSorting.compare).map(\.id) == p.ts.at("compareTasks").array.compactMap(\.int))
    }

    func taskRowJSON(_ row: TaskRowModel) -> JSON {
        var actionTitles: [String] = []
        for action in row.actions {
            switch action {
            case .complete: actionTitles.append(Copy.Tasks.completeTooltip)
            case .snooze: actionTitles.append(Copy.Tasks.snoozeTooltip)
            case .unplace: actionTitles.append(Copy.Tasks.unplaceTooltip)
            case .place: break
            }
        }
        return .object([
            "classes": .from(["task-row"] + (row.isDraggable ? ["draggable"] : [])),
            "color": .string(row.color),
            "title": .string(row.title),
            "dur": .string(row.duration),
            "proj": .string(row.projectName),
            "status": .string(row.statusLabel),
            "statusClasses": .from(["task-status", "status-\(row.task.status.rawValue)"]),
            "due": .from([row.due, row.snoozed].compactMap { $0 }),
            "grip": row.isDraggable ? .string(Copy.Tasks.gripTooltip) : .null,
            "actions": .from(actionTitles),
        ])
    }

    func panelJSON(_ panel: TaskPanelModel) -> JSON {
        var groups: [JSON] = []
        var empty: [JSON] = []
        let c = panel.commitments
        if c.showsGoals {
            groups.append(.object([
                "head": .string("\(c.goalsHeading) \(c.goalCount)"),
                "count": .string(String(c.goalCount)),
                "tasks": .array([]),
                "goals": .array(c.goals.map {
                    .object([
                        "classes": .from(["goal-item"] + ($0.isBehind ? ["behind"] : []) + ($0.isDraggable ? ["draggable"] : [])),
                        "color": .string($0.color),
                        "title": .string($0.title),
                        "dur": .string($0.progressLabel),
                        "fill": .number($0.fraction * 100),
                        "status": .string($0.statusLine),
                        "grip": $0.isDraggable ? .string(Copy.Commitments.goalGripTooltip) : .null,
                    ])
                }),
                "habits": .array([]),
            ]))
        }
        if c.showsHabits {
            groups.append(.object([
                "head": .string("\(c.habitsHeading) \(c.habitCount)"),
                "count": .string(String(c.habitCount)),
                "tasks": .array([]),
                "goals": .array([]),
                "habits": .array(c.habits.map {
                    .object([
                        "classes": .from(["habit-item"] + ($0.isDraggable ? ["draggable"] : [])),
                        "title": .string($0.title),
                        "left": .from($0.remainingLabel),
                        "dots": .string($0.meter.dotString),
                        "frac": .string($0.meter.fraction),
                        "meterTitle": .string($0.meter.tooltip),
                        "grip": $0.isDraggable ? .string(Copy.Commitments.habitGripTooltip) : .null,
                    ])
                }),
            ]))
        }
        switch panel.content {
        case .groups(let taskGroups):
            for g in taskGroups {
                groups.append(.object([
                    "head": .string("\(g.label) \(g.count)"),
                    "count": .string(String(g.count)),
                    "tasks": .array(g.rows.map(taskRowJSON)),
                    "goals": .array([]),
                    "habits": .array([]),
                ]))
            }
        case .rows:
            break
        case .empty(let text):
            empty.append(.string(text))
        }
        return .object([
            "head": .string(Copy.Tasks.panelTitle),
            "tabs": .array(TaskListTab.allCases.map { .object(["label": .string($0.label), "active": .bool($0 == panel.tab)]) }),
            "empty": .array(empty),
            "groups": .array(groups),
        ])
    }

    @Test("the task panel as rendered, per view", arguments: Parity.views)
    func panel(_ view: String) {
        let v = CategoryView(rawValue: view)
        let filtered = v.filter(p.week, meta: p.meta)
        let panel = TaskPanelModel(tasks: p.tasks, meta: p.meta, view: v, goals: filtered.goals, habitScores: filtered.habitScores)
        p.expectSame(panelJSON(panel), p.ts.at("panel", view), "panel[\(view)]")
    }

    @Test("the task panel on a varied board: every status, due dates, a snooze, an unknown project; with and without dragging")
    func panelVaried() throws {
        let varied: [TaskItem] = try p.ts.at("variedTasks").decode()
        let filtered = CategoryView.all.filter(p.week, meta: p.meta)
        let drag = TaskPanelModel(tasks: varied, meta: p.meta, view: .all, goals: filtered.goals, habitScores: filtered.habitScores, viewMode: .timeline)
        p.expectSame(panelJSON(drag), p.ts.at("panel", "varied"), "panel[varied]")
        let still = TaskPanelModel(tasks: varied, meta: p.meta, view: .all, goals: filtered.goals, habitScores: filtered.habitScores, viewMode: .compact)
        p.expectSame(panelJSON(still), p.ts.at("panel", "variedNoDrag"), "panel[variedNoDrag]")
        let workFiltered = CategoryView.work.filter(p.week, meta: p.meta)
        let none = TaskPanelModel(tasks: [], meta: p.meta, view: .work, goals: workFiltered.goals, habitScores: workFiltered.habitScores)
        p.expectSame(panelJSON(none), p.ts.at("panel", "none"), "panel[none]")
    }

    @Test("goal and habit items in the states the demo week does not reach")
    func commitments() throws {
        let goals: [Goal] = try p.ts.at("variedGoals").decode()
        let habits: [HabitScore] = try p.ts.at("variedHabits").decode()
        for (name, canDrag) in [("drag", true), ("still", false)] {
            let c = CommitmentSectionsModel(goals: goals, habitScores: habits, meta: p.meta, canDrag: canDrag)
            let swift = JSON.object([
                "heads": .from(["\(c.goalsHeading) \(c.goalCount)", "\(c.habitsHeading) \(c.habitCount)"]),
                "goals": .array(c.goals.map {
                    .object([
                        "classes": .from(["goal-item"] + ($0.isBehind ? ["behind"] : []) + ($0.isDraggable ? ["draggable"] : [])),
                        "title": .string($0.title),
                        "dur": .string($0.progressLabel),
                        "fill": .number($0.fraction * 100),
                        "status": .string($0.statusLine),
                    ])
                }),
                "habits": .array(c.habits.map {
                    .object([
                        "classes": .from(["habit-item"] + ($0.isDraggable ? ["draggable"] : [])),
                        "title": .string($0.title),
                        "left": .from($0.remainingLabel),
                        "dots": .string($0.meter.dotString),
                        "frac": .string($0.meter.fraction),
                    ])
                }),
            ])
            p.expectSame(swift, p.ts.at("commitments", name), "commitments[\(name)]")
        }
    }

    // MARK: lib/picker-rows.ts, PlacePicker.tsx

    @Test("pickerRows per view and query, blockProjects, stepHighlight")
    func picker() throws {
        let habits: [HabitScore] = try p.ts.at("variedHabits").decode()
        let cases = p.ts.at("picker").array
        #expect(cases.count == 21)
        for c in cases {
            let view = CategoryView(rawValue: try c.at("view").reqString())
            let query = try c.at("query").reqString()
            let rows = PickerRows.rows(
                tasks: TaskSorting.visibleTasks(p.tasks, meta: p.meta, view: view),
                goals: view.filter(p.week, meta: p.meta).goals,
                habits: habits,
                meta: p.meta,
                query: query,
                projects: PickerRows.blockProjects(meta: p.meta, view: view)
            )
            let swift = JSON.array(rows.map {
                .object([
                    "key": .string($0.key), "title": .string($0.title), "project_id": .string($0.projectID),
                    "durationMinutes": .number(Double($0.durationMinutes)), "kind": .string($0.kind.rawValue),
                ])
            })
            p.expectSame(swift, c.at("rows"), "picker[\(view.rawValue), '\(query)']")
        }
        for view in Parity.views {
            let swift = JSON.array(PickerRows.blockProjects(meta: p.meta, view: CategoryView(rawValue: view)).map {
                .object(["project_id": .string($0.projectID), "name": .string($0.name)])
            })
            p.expectSame(swift, p.ts.at("blockProjects", view), "blockProjects[\(view)]")
        }
        for c in p.ts.at("stepHighlight").array {
            let v = c.array.compactMap(\.int)
            #expect(PickerRows.stepHighlight(current: v[0], delta: v[1], length: v[2]) == v[3])
        }
    }

    @Test("the place picker as rendered, per view", arguments: Parity.views)
    func pickerRendered(_ view: String) throws {
        let v = CategoryView(rawValue: view)
        let varied: [TaskItem] = try p.ts.at("variedTasks").decode()
        let habits: [HabitScore] = try p.ts.at("variedHabits").decode()
        let slot = PlaceSlot(day: "2026-10-14", startISO: "2026-10-14T13:00:00Z", timeZone: p.timeZone)
        let picker = PlacePickerModel(tasks: varied, goals: v.filter(p.week, meta: p.meta).goals, habits: habits, meta: p.meta, view: v, slot: slot)
        let origin = PlacePickerModel.origin(anchor: (1100, 700), window: (1200, 800))
        let swift = JSON.object([
            "head": .string(picker.heading),
            "style": .string("left:\(Int(origin.x))px;top:\(Int(origin.y))px;width:\(Int(origin.width))px;max-height:\(Int(origin.maxHeight))px"),
            "empty": .from(picker.emptyText),
            "rows": .array(picker.rows.enumerated().map { i, row in
                .object([
                    "group": picker.startsGroup(at: i) ? .string(row.kind.groupLabel) : .null,
                    "title": .string(row.title),
                    "extra": .string(row.detail),
                    "highlight": .bool(i == picker.highlight),
                    "color": .string(p.meta.color(of: row.projectID)),
                ])
            }),
        ])
        p.expectSame(swift, p.ts.at("pickerRendered", view), "pickerRendered[\(view)]")
        #expect(picker.rows.count > 4)
    }

    // MARK: EnvelopeRail.tsx

    func railJSON(_ rail: EnvelopeRailModel) -> JSON {
        .object([
            "budgetHref": .string(rail.budgetHref),
            "supply": rail.supply.map { s in
                .object([
                    "over": .bool(s.isOvercommitted),
                    "title": .string(s.tooltip),
                    "rows": .array([
                        .from([s.supplyLabel, s.supply]), .from([s.assignedLabel, s.assigned]), .from([s.toAssignLabel, s.toAssign]),
                    ]),
                ])
            } ?? .null,
            "empty": .from(rail.emptyText),
            "groups": .array(rail.groups.map { g in
                .object([
                    "head": .string(g.category),
                    "rows": .array(g.rows.map { r in
                        var classes = ["rail-row", "st-\(r.state.rawValue)"]
                        if r.isSub { classes.append("rail-sub") }
                        classes.append("rail-\(r.row.envelopeType.rawValue)")
                        if r.isSnoozed { classes.append("rail-snoozed") }
                        if r.isDraggable { classes.append("rail-draggable") }
                        let w = r.bar?.widths
                        return .object([
                            "key": .string(r.id),
                            "classes": .from(classes),
                            "title": .string(r.tooltip),
                            "color": .string(r.color),
                            "name": .string(r.title),
                            "frac": r.showsFraction ? .string(r.fraction) : .null,
                            "note": .from(r.note),
                            "action": .from(r.action?.label),
                            "actionLabel": .from(r.actionLabel),
                            "actionTitle": .from(r.action?.tooltip),
                            "dots": .from(r.meter?.dotString),
                            "meterNum": .from(r.meter?.fraction),
                            "meterTitle": .from(r.meter?.tooltip),
                            "segs": w.map { .array([.number($0.confirmedIn), .number($0.confirmedOver), .number($0.schedIn), .number($0.schedOver)]) } ?? .array([]),
                            "mark": .from(r.bar?.markAt),
                            "hasBar": .bool(r.bar != nil),
                        ])
                    }),
                ])
            }),
        ])
    }

    func rail(_ view: CategoryView, readOnly: Bool = false, viewMode: WeekViewMode = .timeline, collapsed: Bool = false) -> EnvelopeRailModel {
        EnvelopeRailModel(envelopes: p.envelopes, supply: p.week.supply, meta: p.meta, view: view, weekStart: p.weekStart, collapsed: collapsed, readOnly: readOnly, viewMode: viewMode)
    }

    @Test("the envelope rail as rendered, per view", arguments: Parity.views)
    func railRendered(_ view: String) {
        p.expectSame(railJSON(rail(CategoryView(rawValue: view))), p.ts.at("rail", view), "rail[\(view)]")
    }

    @Test("the rail read-only (a finished week), without block drags (compact view), and collapsed")
    func railVariants() {
        p.expectSame(railJSON(rail(.all, readOnly: true)), p.ts.at("rail", "readOnly"), "rail[readOnly]")
        p.expectSame(railJSON(rail(.all, viewMode: .compact)), p.ts.at("rail", "noDrag"), "rail[noDrag]")
        let collapsed = rail(.work, collapsed: true)
        #expect(collapsed.isCollapsed)
        p.expectSame(
            .object(["strip": .string(collapsed.stripText), "over": .bool(collapsed.isOvercommitted)]),
            p.ts.at("rail", "collapsed"),
            "rail[collapsed]"
        )
    }

    // MARK: SyncBadge.tsx

    @Test("the sync badge: never, stale, fresh, hours old, not covering, warned")
    func syncBadge() throws {
        let names = ["never", "recorded", "fresh", "hours", "uncovered", "warned"]
        for name in names {
            let recorded = p.ts.at("syncCases", name)
            let lastSync: LastSync? = recorded == .null ? nil : try recorded.decode()
            let badge = SyncBadgeModel(lastSync: lastSync, now: p.now)
            let swift = JSON.object([
                "classes": .from(["sync-badge"] + (badge.tone == .fresh ? [] : [badge.tone.rawValue])),
                "title": .string(badge.tooltip),
                "text": .string(badge.text),
            ])
            p.expectSame(swift, p.ts.at("sync", name), "sync[\(name)]")
        }
    }

    // MARK: lib/weekdays.ts, CompactGrid.tsx

    func compactJSON(_ days: [CompactDayModel]) -> JSON {
        .array(days.map { d in
            .object([
                "today": .bool(d.isToday),
                "name": .string(d.name),
                "hours": .string(d.hours),
                "empty": .from(d.emptyText),
                "blocks": .array(d.blocks.map { b in
                    var classes = ["block"]
                    switch b.kind {
                    case .meeting: classes.append("meeting")
                    case .habit: classes.append("habit"); if b.isComplete { classes.append("complete") }
                    case .placement: if b.stripe == .dashed { classes.append("goal") }
                    case .deadline: classes.append("deadline")
                    case .logged: classes.append("logged")
                    }
                    if b.needsReview { classes.append("overdue-review") }
                    return .object([
                        "classes": .from(classes),
                        "state": .string(b.state.rawValue),
                        "title": .string(b.title),
                        "meta": .string(b.meta),
                        "dot": .from(b.dotColor),
                        "chip": .from(b.goalChip),
                    ])
                }),
            ])
        })
    }

    @Test("the compact grid as rendered, per view", arguments: Parity.views)
    func compact(_ view: String) {
        let v = CategoryView(rawValue: view)
        let days = CompactGrid.days(data: v.filter(p.week, meta: p.meta), weekStart: p.weekStart, meta: p.meta, goals: p.week.goals, envelopes: p.week.envelopes, now: p.now, timeZone: p.timeZone)
        p.expectSame(compactJSON(days), p.ts.at("compact", view), "compact[\(view)]")
        // buildDays: the same ids land on the same local days.
        let recorded = p.ts.at("days", view).array
        #expect(days.map(\.date) == recorded.compactMap { $0.at("date").string })
        #expect(days.map(\.totalMinutes) == recorded.compactMap { $0.at("totalMin").int })
        for (day, r) in zip(days, recorded) {
            let ids = r.at("meetings").array.compactMap(\.string).map { "m-\($0)" }
                + r.at("habits").array.compactMap(\.int).map { "h-\($0)" }
                + r.at("placed").array.compactMap(\.int).map { "p-\($0)" }
                + r.at("deadlines").array.compactMap(\.int).map { "d-\($0)" }
                + r.at("logs").array.compactMap(\.int).map { "l-\($0)" }
            #expect(day.blocks.map(\.id) == ids, "\(view) \(day.date)")
        }
    }

    @Test("the compact grid for the previous (finished) week")
    func compactPrev() throws {
        let prev = try Fixtures.decode(WeekPayload.self, get: "week-prev")
        let days = CompactGrid.days(data: prev, weekStart: "2026-10-05", meta: p.meta, now: p.now, timeZone: p.timeZone)
        p.expectSame(compactJSON(days), p.ts.at("compact", "prev"), "compact[prev]")
        #expect(days.map(\.totalMinutes) == p.ts.at("daysPrev").array.compactMap { $0.at("totalMin").int })
        #expect(days.contains { $0.blocks.contains(where: \.needsReview) } == p.ts.at("compact", "prev").description.contains("overdue-review"))
    }

    @Test("goal chips")
    func goalChips() {
        let swift = JSON.array(p.week.goals.map { .array([.number(Double($0.id)), .string(CompactGrid.goalChip($0.progress))]) })
        p.expectSame(swift, p.ts.at("goalChips"), "goalChips")
    }

    // MARK: wrapped

    @Test("wrapped copy, share spec and number tokens for every recorded year slice", arguments: ["wrapped-all", "wrapped-work", "wrapped-personal", "wrapped-default", "wrapped-empty-year"])
    func wrapped(_ name: String) throws {
        let payload = try Fixtures.decode(WrappedPayload.self, get: name)
        let swift = JSON.array(WrappedDeck.build(payload).map { card in
            let spec = WrappedShare.spec(for: card, payload)
            return .object([
                "id": .string(card.id.rawValue),
                "copy": .object([
                    "kicker": .string(card.copy.kicker), "headline": .string(card.copy.headline),
                    "body": .string(card.copy.body), "footnote": .from(card.copy.footnote),
                ]),
                "share": .object([
                    "title": .string(spec.title), "kicker": .string(spec.kicker), "headline": .string(spec.headline),
                    "body": .string(spec.body), "footnote": .from(spec.footnote), "footer": .string(spec.footer),
                    "bars": spec.bars.map { .array($0.map { .number(Double($0)) }) } ?? .null,
                    "filename": .string(spec.filename),
                ]),
                "tokens": .array(WrappedShare.splitNumbers(card.copy.body).map { .object(["text": .string($0.text), "numeric": .bool($0.numeric)]) }),
            ])
        })
        p.expectSame(swift, p.ts.at("wrapped", name), "wrapped[\(name)]")
    }

    @Test("wrapped word helpers")
    func wrappedWords() throws {
        let w = p.ts.at("wrappedWords")
        for pair in w.at("hoursWord").array { #expect(Copy.Wrapped.hoursWord(try pair.array[0].reqInt()) == pair.array[1].string, "hoursWord(\(pair.array[0]))") }
        for pair in w.at("asWorkdays").array { #expect(Copy.Wrapped.asWorkdays(try pair.array[0].reqInt()) == pair.array[1].string, "asWorkdays(\(pair.array[0]))") }
        for pair in w.at("clockWord").array { #expect(Copy.Wrapped.clockWord(try pair.array[0].reqDouble()) == pair.array[1].string, "clockWord(\(pair.array[0]))") }
        for pair in w.at("hourRange").array { #expect(Copy.Wrapped.hourRange(try pair.array[0].reqInt()) == pair.array[1].string) }
        for pair in w.at("pct").array { #expect(Copy.Wrapped.pct(try pair.array[0].reqDouble()) == pair.array[1].string, "pct(\(pair.array[0]))") }
        for pair in w.at("dayWord").array { #expect(Copy.Wrapped.dayWord(try pair.array[0].reqString()) == pair.array[1].string) }
        for pair in w.at("archetypeName").array { #expect(Copy.Wrapped.archetypeName(try pair.array[0].reqString()) == pair.array[1].string, "archetypeName(\(pair.array[0]))") }
    }
}
