// Decodes every recorded GET fixture (Fixtures/get) and checks the client
// builds the path it was recorded from. Fixture facts are the demo story
// in demo/README.md, pinned to Friday 2026-10-16 12:45Z, plus the agent
// rows macos/scripts/seed-agent-fixtures.mjs adds.

import Foundation
import Testing
@testable import CalendromeKit

/// One GET fixture: how to ask the client for it. The call's arguments
/// come from the recorded path's query, so re-recording cannot desync them.
struct GetCase: Sendable, CustomTestStringConvertible {
    var name: String
    var call: @Sendable (CalendromeAPI, [String: String]) async throws -> any Codable & Sendable

    var testDescription: String { name }

    static func week(_ name: String) -> GetCase {
        GetCase(name: name) { api, q in try await api.fetchWeek(start: q["start"]!) }
    }

    static func wrapped(_ name: String) -> GetCase {
        GetCase(name: name) { api, q in
            try await api.fetchWrapped(year: q["year"].flatMap(Int.init), category: q["category"])
        }
    }

    static let all: [GetCase] = [
        GetCase(name: "version") { api, _ in try await api.fetchVersion() },
        GetCase(name: "health") { api, _ in try await api.fetchHealth() },
        GetCase(name: "projects") { api, _ in try await api.fetchProjects() },
        GetCase(name: "categories") { api, _ in try await api.fetchCategories() },
        .week("week"),
        .week("week-prev"),
        .week("week-after-writes"),
        GetCase(name: "tasks") { api, _ in try await api.fetchTasks() },
        GetCase(name: "envelopes") { api, q in try await api.fetchEnvelopes(week: q["week"]!) },
        GetCase(name: "envelopes-prev") { api, q in try await api.fetchEnvelopes(week: q["week"]!) },
        GetCase(name: "moves") { api, q in try await api.fetchMoves(week: q["week"]!) },
        GetCase(name: "moves-after-writes") { api, q in try await api.fetchMoves(week: q["week"]!) },
        GetCase(name: "supply") { api, q in try await api.fetchSupply(week: q["week"]!) },
        GetCase(name: "insights") { api, q in
            try await api.fetchInsights(week: q["week"]!, weeks: Int(q["weeks"]!)!)
        },
        GetCase(name: "week-plan") { api, q in try await api.fetchWeekPlan(week: q["week"]!) },
        GetCase(name: "week-plan-prev") { api, q in try await api.fetchWeekPlan(week: q["week"]!) },
        GetCase(name: "week-plan-after-writes") { api, q in try await api.fetchWeekPlan(week: q["week"]!) },
        .wrapped("wrapped-all"),
        .wrapped("wrapped-work"),
        .wrapped("wrapped-personal"),
        .wrapped("wrapped-default"),
        .wrapped("wrapped-empty-year"),
        GetCase(name: "agent-tasks") { api, _ in try await api.fetchAgentTasks() },
        GetCase(name: "agent-runs") { api, _ in try await api.fetchAgentRuns() },
        GetCase(name: "agent-runs-review-open") { api, q in
            try await api.fetchAgentRuns(reviewOpen: q["review_open"].map { $0 == "1" })
        },
    ]
}

func queryItems(of path: String) -> [String: String] {
    var out: [String: String] = [:]
    for item in URLComponents(string: path)?.queryItems ?? [] { out[item.name] = item.value }
    return out
}

@Suite("GET fixtures")
struct GetFixtureTests {
    @Test("every recorded GET fixture has a client call")
    func indexIsCovered() throws {
        let recorded = Set(try Fixtures.getIndex().keys)
        #expect(recorded == Set(GetCase.all.map(\.name)))
    }

    @Test("client asks the recorded path and keeps every field", arguments: GetCase.all)
    func decodes(_ c: GetCase) async throws {
        let path = try #require(try Fixtures.getIndex()[c.name])
        let body = try Fixtures.get(c.name)
        let transport = StubTransport(body: body)
        let value = try await c.call(makeAPI(transport), queryItems(of: path))

        let request = try #require(await transport.last)
        #expect(request.httpMethod == "GET")
        #expect(request.pathAndQuery == path)
        #expect(request.httpBody == nil)

        // Nothing the server sent was dropped by the model.
        let original = try JSON(data: body).strippingNulls
        let kept = try JSON(encoding: value).strippingNulls
        #expect(JSON.firstDifference(original, kept) == nil)
    }

    // MARK: - Field values

    @Test func version() throws {
        let v = try Fixtures.decode(VersionPayload.self, get: "version")
        #expect(v.db == "/sandbox/fixtures.db")
        #expect(!v.stamp.isEmpty)
    }

    @Test func health() throws {
        let h = try Fixtures.decode(HealthReport.self, get: "health")
        #expect(h.ok)
        #expect(h.failing == 0)
        #expect(h.checks.count == 6)
        #expect(h.checks.first?.name == "time_entry_canonical_utc")
    }

    @Test func projects() throws {
        let projects = try Fixtures.decode([Project].self, get: "projects")
        #expect(projects.map(\.id) == ["hollow", "luxe", "ops", "pitch", "wellness"])
        let luxe = try #require(projects.first { $0.id == "luxe" })
        #expect(luxe.prefix == "LUXE")
        #expect(luxe.color == "#c2410c")
        #expect(luxe.categoryID == "work")
        #expect(luxe.weeklyBudgetMinutes == 1200)
        #expect(luxe.targetDirection == .ceiling)
        #expect(luxe.isBillable == false)
        let hollow = try #require(projects.first { $0.id == "hollow" })
        #expect(hollow.weeklyBudgetMinutes == nil)
        #expect(hollow.calendarID == nil)
    }

    @Test func categories() throws {
        let categories = try Fixtures.decode([ProjectCategory].self, get: "categories")
        #expect(categories.map(\.id) == ["work", "personal"])
        #expect(categories[0].timezone == "America/New_York")
        #expect(categories[0].defaultWindow == CategoryWindow(days: [1, 2, 3, 4, 5], start: "09:00", end: "18:00"))
        #expect(categories[1].defaultWindow?.days == [0, 6])
    }

    @Test func week() throws {
        let w = try Fixtures.decode(WeekPayload.self, get: "week")
        #expect(w.start == "2026-10-12")
        #expect(w.end == "2026-10-18")
        #expect(w.tasks.count == 27)
        #expect(w.placements.count == 6)
        #expect(w.habitInstances.count == 6)
        #expect(w.timeLogs.count == 7)
        #expect(w.calendarEvents.count == 3)

        let handoff = try #require(w.placements.first { $0.taskTitle == "LUXE: handoff notes" })
        #expect(handoff.timeEntryID == 58)
        #expect(handoff.id == 58)
        #expect(handoff.status == .unconfirmed)
        #expect(handoff.startAt == "2026-10-16T17:00:00Z")
        #expect(handoff.durationMinutes == 90)
        #expect(handoff.priority == .medium)
        #expect(handoff.projectID == "luxe")
        #expect(handoff.goalID == nil)
        let start = try #require(handoff.startAtDate)
        let end = try #require(handoff.endAtDate)
        #expect(end.timeIntervalSince(start) == 90 * 60)

        // A goal block: no task, no priority, named by its notes.
        let cider = try #require(w.placements.first { $0.notes == "Cider stop on the drive up" })
        #expect(cider.taskID == nil)
        #expect(cider.goalID == 1)
        #expect(cider.goalTitle == "Pumpkin patch season")
        #expect(cider.priority == nil)

        let run = try #require(w.habitInstances.first)
        #expect(run.habitTitle == "Morning run")
        #expect(run.status == .complete)
        #expect(run.origin == .generated)
        #expect(run.habitDuration == 30)
        #expect(run.completedAt == "2026-10-12T23:30:00Z")
        // A moved instance keeps its slot identity but displays on the entry's day.
        let moved = try #require(w.habitInstances.first { $0.scheduledStart != $0.startAt })
        #expect(moved.habitTitle == "Call Aunt Dot")

        let log = try #require(w.timeLogs.first { $0.goalID == 2 })
        #expect(log.notes == "Pie: full bake (rescheduled)")
        #expect(log.durationMinutes == 45)
        #expect(log.startedAt == "2026-10-11T19:00:00Z") // the one-day fetch slack (#133)

        let ops = try #require(w.budgets.first { $0.projectID == "ops" })
        #expect(ops.snoozed)
        #expect(ops.assignedMinutes == nil)
        let pitch = try #require(w.budgets.first { $0.projectID == "pitch" })
        #expect(pitch.assignedMinutes == 720)
        #expect(pitch.confirmedMinutes == 1020)
        #expect(pitch.overspent == true)

        let final = try #require(w.calendarEvents.first { $0.id == "w3-pitch-final" })
        #expect(final.summary == "Holiday pitch presentation")
        #expect(final.status == .unconfirmed)
        #expect(final.isMeetingEvent)
        #expect(final.timeEntryID == 53)

        let open = try #require(w.availability.first)
        #expect(open.isOpen)
        #expect(open.categoryID == "personal")
        #expect(open.reason == "Drive up to Maple Hollow after the pitch")

        let pumpkin = try #require(w.goals.first { $0.id == 1 })
        #expect(pumpkin.minChunkMinutes == 180)
        #expect(pumpkin.due == "2026-11-02")
        #expect(pumpkin.progress.flavor == .byDate)
        #expect(pumpkin.progress.weeklyAsk == 80)
        #expect(pumpkin.progress.weeksLeft == 3)
        #expect(pumpkin.progress.status == .funded)
        let pie = try #require(w.goals.first { $0.id == 2 })
        #expect(pie.progress.flavor == .refill)
        #expect(pie.progress.remainingMinutes == nil)
        #expect(pie.refillPeriod != nil)

        #expect(w.habitScores.map(\.target) == [1, 2, 3])
        #expect(w.habitScores.map(\.done) == [0, 1, 2])
        #expect(w.envelopeSummary == EnvelopeSummary(assignedMinutes: 2090, confirmedMinutes: 1335, scheduledMinutes: 810))
        #expect(w.supply.toBeAssignedMinutes == 2455)
        #expect(w.supply.supplyMinutes(forCategory: "work") == 2640)

        let sync = try #require(w.lastSync)
        #expect(sync.coversRange)
        #expect(sync.deleted == 1)
        #expect(sync.warnings.isEmpty)
    }

    @Test func weekEnvelopes() throws {
        let w = try Fixtures.decode(WeekPayload.self, get: "week")
        #expect(w.envelopes.count == 10)
        #expect(Set(w.envelopes.map(\.id)).count == 10)
        let pitch = try #require(w.envelopes.first { $0.id == "project:pitch" })
        #expect(pitch.funding == .overspent)
        #expect(pitch.assigned == 720)
        #expect(pitch.assignmentOrigin == .manual)
        #expect(pitch.standingMinutes == 480)
        #expect(pitch.direction == .ceiling)
        #expect(pitch.weekScore == nil)
        let ops = try #require(w.envelopes.first { $0.id == "project:ops" })
        #expect(ops.funding == .snoozed)
        #expect(ops.assigned == nil)
        #expect(ops.statusLine == "Snoozed this week")
        #expect(ops.assignmentOrigin == .snooze)
        let hollow = try #require(w.envelopes.first { $0.id == "project:hollow" })
        #expect(hollow.assigned == nil)
        #expect(hollow.funding == .onTrack) // uncapped, not snoozed
        let pie = try #require(w.envelopes.first { $0.id == "goal:2" })
        #expect(pie.funding == .underfunded)
        #expect(pie.neededMinutes == 45)
        #expect(pie.projectID == "hollow")
        #expect(pie.direction == .floor)
        let run = try #require(w.envelopes.first { $0.id == "habit:3" })
        #expect(run.weekScore == WeekScore(done: 2, target: 3))
        #expect(run.projectID == "wellness")
    }

    @Test func weekAgentLane() throws {
        let w = try Fixtures.decode(WeekPayload.self, get: "week")
        let lane = w.agentLaneItems
        #expect(lane.map(\.key) == ["p-77", "p-76", "p-74", "p-75", "r-2"])
        #expect(lane.map(\.state) == [.review, .failed, .review, .queued, .running])
        let feeding = try #require(lane.first { $0.key == "p-74" })
        #expect(feeding.feedsTimeEntryID == 58)
        #expect(feeding.feedsTitle == "LUXE: handoff notes")
        #expect(feeding.feedsStartAt == "2026-10-16T17:00:00Z")
        #expect(feeding.agent == "claude-code")
        let queued = try #require(lane.first { $0.state == .queued })
        #expect(queued.runID == nil)
        #expect(queued.agent == nil)
        let loose = try #require(lane.first { $0.key == "r-2" })
        #expect(loose.timeEntryID == nil)
        #expect(loose.minutes == 15)
        // Agent tasks ride in `tasks` with their actor; agent time is not in placements.
        #expect(w.tasks.filter(\.isAgentTask).count == 5)
        #expect(!w.placements.contains { $0.timeEntryID == 74 })
    }

    @Test func weekPrev() throws {
        let w = try Fixtures.decode(WeekPayload.self, get: "week-prev")
        #expect(w.start == "2026-10-05")
        #expect(w.placements.isEmpty)
        #expect(w.timeLogs.count == 14)
        #expect(w.habitInstances.contains { $0.status == .skipped })
        #expect(w.lastSync?.coversRange == false)
        let dinner = try #require(w.availability.first)
        #expect(dinner.isOpen == false)
        #expect(dinner.categoryID == nil)
    }

    @Test func weekAfterWrites() throws {
        let w = try Fixtures.decode(WeekPayload.self, get: "week-after-writes")
        // A task-less project block: no task, no goal, named by notes.
        let block = try #require(w.placements.first { $0.taskID == nil && $0.goalID == nil })
        #expect(block.notes == "Aurelia Luxe rebrand")
        #expect(block.projectID == "luxe")
        #expect(block.taskTitle == nil)
    }

    @Test func tasks() throws {
        let t = try Fixtures.decode(TasksPayload.self, get: "tasks")
        #expect(t.tasks.count == 26)
        #expect(t.tasks.first?.title == "LUXE: brand audit")
        #expect(t.tasks.first?.priority == .high)
        #expect(t.tasks.last?.priority == .low)
        #expect(t.tasks.allSatisfy { [.new, .scheduled, .inProgress].contains($0.status) })
        let agent = try #require(t.tasks.first { $0.title == "OPS: reconcile timesheet gaps" })
        #expect(agent.actor == .agent)
        #expect(agent.createdAtDate != nil)
    }

    @Test func envelopes() throws {
        let e = try Fixtures.decode(EnvelopesPayload.self, get: "envelopes")
        #expect(e.week == "2026-10-12")
        #expect(e.envelopes.map(\.envelopeType) == [.project, .project, .project, .project, .project, .goal, .goal, .habit, .habit, .habit])
        let prev = try Fixtures.decode(EnvelopesPayload.self, get: "envelopes-prev")
        let luxe = try #require(prev.envelopes.first { $0.id == "project:luxe" })
        #expect(luxe.funding == .overspent)
        #expect(luxe.statusLine == "Overspent: 24h of 23h")
        #expect(luxe.assigned == 1380)
        let market = try #require(prev.envelopes.first { $0.id == "habit:1" })
        #expect(market.funding == .underfunded)
    }

    @Test func moves() throws {
        let m = try Fixtures.decode(MovesPayload.self, get: "moves")
        #expect(m.week == "2026-10-12")
        let move = try #require(m.moves.first)
        #expect(move.fromType == .project)
        #expect(move.fromID == "luxe")
        #expect(move.toID == "pitch")
        #expect(move.minutes == 240)
        #expect(move.note == "Pitch week: Aurelia on maintenance")

        let after = try Fixtures.decode(MovesPayload.self, get: "moves-after-writes")
        #expect(after.moves.map(\.id) == [4, 3, 2]) // newest first
        #expect(after.moves[0].fromType == nil) // funded from unassigned supply
        #expect(after.moves[0].fromID == nil)
    }

    @Test func supply() throws {
        let s = try Fixtures.decode(SupplyPayload.self, get: "supply")
        #expect(s.weekStart == "2026-10-12")
        #expect(s.totalSupplyMinutes == 4545)
        #expect(s.assignedMinutes == 2090)
        #expect(s.toBeAssignedMinutes == 2455)
        let personal = try #require(s.byCategory?.first { $0.categoryID == "personal" })
        #expect(personal.supplyMinutes == 1905)
        #expect(personal.openedMinutes == 300)
        #expect(personal.scheduledOutsideMinutes == 165)
    }

    @Test func insights() throws {
        let i = try Fixtures.decode(InsightsPayload.self, get: "insights")
        #expect(i.weekStart == "2026-10-12")
        #expect(i.goals.map(\.pace) == [.funded, .behind])
        let pumpkin = try #require(i.goals.first)
        #expect(pumpkin.title == "Pumpkin patch season")
        #expect(pumpkin.progress.weeklyAsk == 80)
        #expect(pumpkin.expectedMinutes == 50)
        #expect(pumpkin.elapsed > 0.62 && pumpkin.elapsed < 0.63)
        #expect(pumpkin.recent.map(\.weeklyAsk) == [90, 103, 120, 144, 120, 80])
        #expect(pumpkin.recent.map(\.met) == [false, false, false, true, true, false])
        #expect(i.habits.map(\.streakWeeks) == [0, 2, 0])
        #expect(i.habits[1].recent.count == 6)
        #expect(i.trend.weeks.count == 6)
        #expect(i.trend.weeks.last == "2026-10-12")
        #expect(i.trend.projects.count == 5)
        #expect(i.trend.projects[0].points.first?.assigned == nil)
        #expect(i.trend.totals.last == WeekTotals(weekStart: "2026-10-12", supply: 4545, assigned: 2090, confirmed: 1335, scheduled: 810))

        let look = i.lookahead
        #expect(look.now == "2026-10-16T12:45:00Z")
        #expect(look.inWeek)
        #expect(look.days.map(\.date) == ["2026-10-16", "2026-10-17", "2026-10-18"])
        #expect(look.remaining.count == 8)
        #expect(look.remainingSupplyByCategory == ["work": 450, "personal": 1740])
        #expect(look.headroomMinutes == 1500)
        #expect(look.awaitingReview == AwaitingReview(count: 1, minutes: 30))
        #expect(look.asks == [AskAtRisk(type: .goal, id: "2", title: "Learn the Hollow Inn pie", projectID: "hollow", neededMinutes: 45)])
        #expect(look.atRisk.unmetAskMinutes == 45)
        #expect(look.atRisk.overbookedDays.isEmpty)
        let friday = try #require(look.days.first)
        #expect(friday.openByCategory == ["work": 450, "personal": 300])
        #expect(friday.meetingMinutes == 90)
        #expect(friday.entries.first?.kind == .task)
        #expect(Set(look.remaining.map(\.kind)).isSuperset(of: [.task, .goal, .habit]))
    }

    @Test func weekPlan() throws {
        let p = try Fixtures.decode(WeekPlanPayload.self, get: "week-plan")
        #expect(p.week == "2026-10-12")
        #expect(p.mode == .normal)
        #expect(p.factor == 1)
        #expect(p.factor(for: .light) == 0.5)
        #expect(p.factor(for: .ambitious) == 1.25)
        #expect(p.lockedAt == nil)
        #expect(p.finished == false)
        #expect(p.summary.inProgress)
        #expect(p.summary.counted == 7)
        #expect(p.summary.keptCount == 1)
        #expect(p.summary.kept == false)
        let byID = Dictionary(uniqueKeysWithValues: p.summary.envelopes.map { ($0.id, $0) })
        #expect(byID["project:pitch"]?.status == .over)
        #expect(byID["project:pitch"]?.line == "Set a limit of 12h, did 17h. 5h over.")
        #expect(byID["project:ops"]?.status == .snoozed)
        #expect(byID["project:hollow"]?.status == .noTarget)
        #expect(byID["project:hollow"]?.intendedMinutes == nil)
        #expect(byID["project:luxe"]?.status == .kept)
        #expect(byID["goal:1"]?.direction == .floor)

        let prev = try Fixtures.decode(WeekPlanPayload.self, get: "week-plan-prev")
        #expect(prev.finished)
        #expect(prev.summary.line == "Week not kept: 5 of 8.")
        #expect(prev.summary.inProgress == false)

        let locked = try Fixtures.decode(WeekPlanPayload.self, get: "week-plan-after-writes")
        #expect(locked.lockedAt == "2026-10-16T12:45:00Z")
        #expect(locked.lockedAtDate != nil)
        #expect(locked.summary.locked)
    }

    @Test func wrapped() throws {
        let all = try Fixtures.decode(WrappedPayload.self, get: "wrapped-all")
        #expect(all.year == 2026)
        #expect(all.categoryID == nil)
        #expect(all.deck == [.intro, .topProjects, .shape, .deepHour, .habits, .goals, .weeksKept, .agents, .outro])
        #expect(all.totals.workMinutes == 4170)
        #expect(all.totals.firstDay == "2026-09-28")
        let top = try #require(all.topProjects)
        #expect(top.projects.map(\.projectID) == ["luxe", "pitch", "ops"])
        #expect(abs(top.projects.map(\.share).reduce(0, +) - 1) < 1e-9)
        let shape = try #require(all.shape)
        #expect(shape.weeks.count == 53)
        #expect(shape.peak == WrappedWeek(weekStart: "2026-10-05", minutes: 1620))
        #expect(shape.quietest?.minutes == 1500)
        let deep = try #require(all.deepHour)
        #expect(deep.byHour.count == 24)
        #expect(deep.peakHour == 13)
        #expect(deep.peakShare == 0.157)
        #expect(all.habits?.best == WrappedBestHabit(habitID: 2, longestStreakWeeks: 2))
        #expect(all.goals?.goals.map(\.flavor) == [.byDate, .refill])
        #expect(all.weeksKept?.tally(for: .normal) == WrappedModeTally(total: 3, kept: 0))
        #expect(all.agents?.topAgent == "claude-code")
        #expect(all.agents?.reviewOpen == 2)
        // Cards the skip rules dropped are null, not missing shapes.
        #expect(all.archetype == nil)
        #expect(all.gotAway == nil)
        #expect(all.roast == nil)
    }

    @Test func wrappedByCategory() throws {
        let work = try Fixtures.decode(WrappedPayload.self, get: "wrapped-work")
        #expect(work.categoryID == "work")
        #expect(work.habits == nil)
        #expect(work.goals == nil)
        #expect(work.topProjects != nil)
        let personal = try Fixtures.decode(WrappedPayload.self, get: "wrapped-personal")
        #expect(personal.categoryID == "personal")
        #expect(personal.deck == [.intro, .habits, .goals, .weeksKept, .outro])
        #expect(personal.topProjects == nil)
        #expect(personal.agents == nil)
        let bare = try Fixtures.decode(WrappedPayload.self, get: "wrapped-default")
        #expect(bare.year == 2026) // the server's pinned clock picks the year
        let empty = try Fixtures.decode(WrappedPayload.self, get: "wrapped-empty-year")
        #expect(empty.deck == [.intro, .outro])
        #expect(empty.totals.firstDay == nil)
        #expect(empty.weeksKept == nil)
    }

    @Test func agentTasks() throws {
        let a = try Fixtures.decode(AgentTasksPayload.self, get: "agent-tasks")
        #expect(a.tasks.map(\.title) == [
            "LUXE: export asset inventory", "LUXE: summarize client feedback", "OPS: reconcile timesheet gaps",
        ])
        #expect(a.tasks.allSatisfy { $0.actor == .agent })
        let due = try #require(a.tasks.last)
        #expect(due.status == .scheduled)
        #expect(due.timeEntryID == 75)
        #expect(due.startAt == "2026-10-16T12:30:00Z")
    }

    @Test func agentRuns() throws {
        let r = try Fixtures.decode(AgentRunsPayload.self, get: "agent-runs")
        #expect(r.counts == AgentRunCounts(running: 1, reviewOpen: 2))
        #expect(r.runs.map(\.id) == [4, 3, 2, 1]) // newest first
        #expect(r.runs.map(\.status) == [.succeeded, .failed, .running, .succeeded])
        let handedBack = r.runs[0]
        #expect(handedBack.reviewOpen)
        #expect(handedBack.taskStatus == .complete)
        #expect(handedBack.reviewTaskTitle == "Review: PITCH: proofread deck")
        #expect(handedBack.reviewTaskStatus == .scheduled)
        #expect(handedBack.reviewStartAt == "2026-10-16T19:00:00Z")
        #expect(handedBack.handedBackAt != nil)
        #expect(handedBack.outputs == [
            AgentRunOutput(kind: "branch", ref: "agent/proofread-deck"),
            AgentRunOutput(kind: "url", ref: "https://example.com/deck/review", label: "Diff"),
        ])
        let running = r.runs[2]
        #expect(running.finishedAt == nil)
        #expect(running.timeEntryID == nil)
        #expect(running.agent == "overnight/research")
        let feeding = r.runs[3]
        #expect(feeding.feedsStatus == .unconfirmed)
        #expect(feeding.feedsTitle == "LUXE: handoff notes")
        #expect(feeding.reviewTaskID == nil)

        let open = try Fixtures.decode(AgentRunsPayload.self, get: "agent-runs-review-open")
        #expect(open.runs.map(\.id) == [4, 1])
        #expect(open.runs.allSatisfy { $0.reviewOpen })
    }
}
