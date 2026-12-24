// Shapes the demo week never produces (Fixtures/rare), recorded from a
// sandbox by macos/scripts/record-rare-shapes.sh: nulls, empty databases,
// snoozed and floor envelopes, skipped habits, odd-second spans, wrapped
// cards that need a long history. Each file is one request + response.
//
// CALENDROME_AUDIT_DIR=<dir> also checks every *.json exchange in a
// scratch directory, for ad-hoc contract sweeps against a sandbox.

import Foundation
import Testing
@testable import CalendromeKit

enum Rare {
    static let dir = Fixtures.root.appendingPathComponent("rare")

    static func names(in dir: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasSuffix(".json") }
            .map { String($0.dropLast(5)) }
            .sorted()
    }

    static let all = names(in: dir)

    static func load(_ name: String, in dir: URL = dir) throws -> Exchange {
        let data = try Data(contentsOf: dir.appendingPathComponent("\(name).json"))
        return try JSONDecoder().decode(Exchange.self, from: data)
    }

    static func body<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try JSONDecoder().decode(T.self, from: try load(name).response.body.data)
    }

    static let auditDir = ProcessInfo.processInfo.environment["CALENDROME_AUDIT_DIR"].map { URL(fileURLWithPath: $0) }
}

@Suite("Rare shapes")
struct RareShapeTests {
    @Test("every route of server.ts has a model", arguments: RouteTypes.routes.map { "\($0.method) \($0.path)" })
    func routeTable(_ route: String) throws {
        let parts = route.split(separator: " ")
        _ = try RouteTypes.model(method: String(parts[0]), path: String(parts[1]))
    }

    @Test("a recorded rare shape decodes into its route's model", arguments: Rare.all)
    func decodes(_ name: String) throws {
        let exchange = try Rare.load(name)
        if exchange.response.status == 200 {
            // "lossy-" fixtures hold values the models normalize on purpose
            // (a fractional minute count); they are asserted field by field below.
            let problem = RouteTypes.problem(
                method: exchange.request.method, path: exchange.request.path,
                body: try exchange.response.body.data, exact: !name.hasPrefix("lossy-"))
            #expect(problem == nil, "\(name): \(problem ?? "")")
        } else {
            #expect(exchange.response.body["error"]?.string?.isEmpty == false)
        }
    }

    @Test("a recorded rare error reaches the caller as .http with the server's words",
          arguments: Rare.all.filter { $0.hasPrefix("error-") })
    func errors(_ name: String) async throws {
        let exchange = try Rare.load(name)
        let message = try #require(exchange.response.body["error"]?.string)
        let transport = try StubTransport(status: exchange.response.status, json: exchange.response.body)
        let api = makeAPI(transport)
        let error = await #expect(throws: CalendromeAPIError.self) {
            if exchange.request.method == "GET" {
                _ = try await api.get(exchange.request.path, as: JSON.self)
            } else if let body = exchange.request.body {
                _ = try await api.post(exchange.request.path, body: body, as: JSON.self)
            } else {
                _ = try await api.post(exchange.request.path, as: JSON.self)
            }
        }
        #expect(error == .http(status: exchange.response.status, message: message))
        // The server's rule: 404 only when the message says "not found", else 409; 400 for a malformed request.
        #expect(error?.isNotFound == (exchange.response.status == 404))
        #expect(error?.isConflict == (exchange.response.status == 409))
        #expect(error?.isServerUnreachable == false)
    }

    @Test("ad-hoc sweep of CALENDROME_AUDIT_DIR", .enabled(if: Rare.auditDir != nil))
    func auditSweep() throws {
        let dir = try #require(Rare.auditDir)
        var checked = 0
        for name in Rare.names(in: dir) {
            let exchange = try Rare.load(name, in: dir)
            guard exchange.response.status == 200 else { continue }
            checked += 1
            let problem = RouteTypes.problem(
                method: exchange.request.method, path: exchange.request.path,
                body: try exchange.response.body.data, exact: !name.hasPrefix("lossy-"))
            if let problem { Issue.record("\(name) [\(exchange.request.method) \(exchange.request.path)]: \(problem)") }
        }
        print("audit sweep: \(checked) responses checked in \(dir.path)")
    }

    // MARK: - Field values

    @Test("a fractional minute count rounds instead of failing the payload")
    func fractionalMinutes() throws {
        // POST /confirm stores actual_minutes as given; 37.5 comes back everywhere.
        let confirmed = try Rare.body(ConfirmPlacementResult.self, "lossy-confirm-fractional-minutes")
        #expect(confirmed.timeEntry.actualMinutes == 38)
        #expect(try Rare.body(ConfirmPlacementResult.self, "lossy-confirm-goal-fractional-minutes").timeEntry.actualMinutes == 12)

        let raw = try Rare.load("lossy-week-fractional-minutes").response.body
        let rawLogs = try #require(raw["time_logs"])
        guard case .array(let logs) = rawLogs else { Issue.record("time_logs is not an array"); return }
        let fractional = logs.compactMap { $0["duration_minutes"] }.filter {
            if case .number(let v) = $0 { v.rounded() != v } else { false }
        }
        #expect(fractional.count == 2) // the fixture really holds 37.5 and 12.25

        let week = try Rare.body(WeekPayload.self, "lossy-week-fractional-minutes")
        let luxe = try #require(week.timeLogs.first { $0.id == confirmed.timeEntry.id })
        #expect(luxe.durationMinutes == 38)
        #expect(week.timeLogs.contains { $0.goalTitle == "Compost" && $0.durationMinutes == 12 })

        let wrapped = try Rare.body(WrappedPayload.self, "lossy-wrapped-fractional-minutes")
        #expect(wrapped.totals.workMinutes == 4393) // 4392.5
        #expect(wrapped.totals.goalMinutes == 757) // 757.25
        #expect(wrapped.goals?.goals.last?.confirmedMinutes == 12)
        #expect(wrapped.topProjects?.projects.first?.minutes == 2738) // 2737.5
        #expect(wrapped.topProjects?.projects.first?.share == 0.6232214001138304) // ratios stay exact
    }

    @Test("lenient integers: whole numbers exact, halves away from zero, junk still fails")
    func lenientIntRules() throws {
        struct Box: Decodable { var n: Int; var m: Int? }
        func box(_ json: String) throws -> Box { try JSONDecoder().decode(Box.self, from: Data(json.utf8)) }
        // The shadowed keyed decode only exists inside CalendromeKit, so go through a model.
        func minutes(_ literal: String) throws -> Int {
            let json = #"{"assigned_minutes":\#(literal),"confirmed_minutes":0,"scheduled_minutes":0}"#
            let summary = try JSONDecoder().decode(EnvelopeSummary.self, from: Data(json.utf8))
            return summary.assignedMinutes
        }
        #expect(try minutes("90") == 90)
        #expect(try minutes("90.0") == 90)
        #expect(try minutes("37.5") == 38)
        #expect(try minutes("37.49") == 37)
        #expect(try minutes("-0.5") == -1)
        #expect(try minutes("9007199254740991") == 9_007_199_254_740_991) // 2^53 - 1 survives exactly
        #expect(throws: DecodingError.self) { _ = try minutes(#""90""#) }
        #expect(throws: DecodingError.self) { _ = try minutes("null") }
        #expect(throws: DecodingError.self) { _ = try minutes("true") }
        #expect(throws: DecodingError.self) { _ = try minutes("1e300") }
        // Optional minutes: null and absent are nil, a fraction rounds.
        let budget = try JSONDecoder().decode(Budget.self, from: Data(
            #"{"project_id":"x","assigned_minutes":null,"confirmed_minutes":10.5,"scheduled_minutes":0,"snoozed":false,"available_minutes":89.5}"#.utf8))
        #expect(budget.assignedMinutes == nil)
        #expect(budget.confirmedMinutes == 11)
        #expect(budget.availableMinutes == 90)
        // The shadowing extension is internal: it reaches this target only
        // through @testable, and never an app that imports CalendromeKit.
        #expect(try box(#"{"n":1.5}"#).n == 2)
        #expect(try box(#"{"n":1}"#).m == nil)
    }

    @Test("every wrapped card and every roast kind, from real server output")
    func wrappedCards() throws {
        let y2025 = try Rare.body(WrappedPayload.self, "rare-wrapped-2025")
        #expect(y2025.deck == [.intro, .topProjects, .archetype, .shape, .deepHour, .gotAway, .roast, .outro])
        let archetype = try #require(y2025.archetype)
        #expect(archetype.letters == "ILDM")
        #expect(archetype.axes.planning.placementShare == 0)
        #expect(archetype.axes.planning.manualMinutes == 1000)
        #expect(archetype.axes.chronotype.medianStartHour == 11)
        #expect(archetype.axes.estimate.ratio == 3.7)
        #expect(archetype.axes.estimate.tasks == 6)
        #expect(archetype.axes.focus.workedDays == 6)
        let gotAway = try #require(y2025.gotAway)
        #expect(gotAway.sessions == 5)
        #expect(gotAway.ratio == 12.5)
        #expect(gotAway.estimateMinutes == 20)
        #expect(gotAway.spanDays == 0)
        #expect(gotAway.firstSession == "2025-03-03")
        #expect(gotAway.runnerUp == WrappedRunnerUp(title: "LUXE: archive pass 2", sessions: 3))

        let miss = try #require(y2025.roast)
        #expect(miss.kind == .estimateMiss)
        #expect(miss.count == 12.5) // a ratio for this kind
        #expect(miss.minutes == 250)
        let backlog = try #require(try Rare.body(WrappedPayload.self, "rare-wrapped-2024").roast)
        #expect(backlog.kind == .reviewBacklog)
        #expect(backlog.count == 10)
        #expect(backlog.minutes == 300)
        #expect(backlog.projectID == nil)
        let snoozed = try #require(try Rare.body(WrappedPayload.self, "rare-wrapped-2023").roast)
        #expect(snoozed.kind == .snoozedEnvelope)
        #expect(snoozed.minutes == nil)
        #expect(snoozed.projectID == "pitch")
        let skipper = try #require(try Rare.body(WrappedPayload.self, "rare-wrapped-2026").roast)
        #expect(skipper.kind == .skippedHabit)
        #expect(skipper.title == "Water plants")
        #expect(skipper.count == 5)
        for name in ["rare-wrapped-2023", "rare-wrapped-2024", "rare-wrapped-2025", "rare-wrapped-2026"] {
            #expect(try Rare.body(WrappedPayload.self, name).roast?.kind.isUnknown == false)
        }

        // Reading a past week materialized habit blocks; the same year now roasts the backlog.
        #expect(try Rare.body(WrappedPayload.self, "rare-wrapped-2025-after-week-read").roast?.kind == .reviewBacklog)
        // An unknown category is not an error: an almost empty deck.
        let nowhere = try Rare.body(WrappedPayload.self, "rare-wrapped-unknown-category")
        #expect(nowhere.categoryID == "nowhere")
        #expect(nowhere.topProjects == nil)
    }

    @Test("a snoozed floor umbrella cascades to its activities")
    func umbrellaSnooze() throws {
        let snooze = try Rare.body(SnoozeEnvelopeResult.self, "rare-snooze-floor-umbrella")
        #expect(snooze.cascadesTo.map(\.title) == ["Raised beds", "Compost", "Water plants"])
        #expect(snooze.cascadesTo.map(\.envelopeType) == [.goal, .goal, .habit])
        #expect(snooze.relocked == false)
        #expect(snooze.surplusInstances == [])

        let envelopes = try Rare.body(EnvelopesPayload.self, "rare-envelopes-umbrella-snoozed").envelopes
        let garden = try #require(envelopes.first { $0.envelopeType == .project && $0.envelopeID == "garden" })
        #expect(garden.funding == .snoozed)
        #expect(garden.assigned == nil)
        #expect(garden.direction == .floor)
        #expect(garden.billable == true)
        #expect(garden.assignmentOrigin == .snooze)
        #expect(garden.standingMinutes == 120)
        let water = try #require(envelopes.first { $0.title == "Water plants" })
        #expect(water.umbrellaID == "garden")
        #expect(water.assignmentOrigin == nil) // snoozed through the umbrella, no row of its own
        #expect(water.weekScore == WeekScore(done: 1, target: 0))
        #expect(water.available == -75)
        // An uncapped, never-assigned project: assigned and standing both null, still on track.
        let loose = try #require(envelopes.first { $0.envelopeID == "loose" })
        #expect(loose.assigned == nil)
        #expect(loose.standingMinutes == nil)
        #expect(loose.funding == .onTrack)
        #expect(Set(envelopes.map(\.id)).count == envelopes.count)

        let budgets = try Rare.body(WeekPayload.self, "rare-week-umbrella-snoozed").budgets
        let gardenBudget = try #require(budgets.first { $0.projectID == "garden" })
        #expect(gardenBudget.snoozed)
        #expect(gardenBudget.assignedMinutes == nil)
        let looseBudget = try #require(budgets.first { $0.projectID == "loose" })
        #expect(!looseBudget.snoozed)
        #expect(looseBudget.availableMinutes == nil)

        let undo = try Rare.body(UnsnoozeEnvelopeResult.self, "rare-unsnooze-floor-umbrella")
        #expect(undo.cleared)
        #expect(undo.restoredMinutes == nil)
        #expect(try Rare.body(UnsnoozeEnvelopeResult.self, "rare-unsnooze-not-snoozed").cleared == false)
    }

    @Test("the week payload's rare rows")
    func weekRows() throws {
        let week = try Rare.body(WeekPayload.self, "rare-week")
        // Unmapped, non-meeting, odd-second and day-long calendar events.
        let dentist = try #require(week.calendarEvents.first { $0.id == "rare-dentist" })
        #expect(dentist.projectID == nil)
        #expect(dentist.calendarID == "")
        #expect(!dentist.isMeetingEvent)
        #expect(dentist.end == "2026-10-15T18:50:30Z")
        #expect(dentist.durationMinutes == 50)
        let holiday = try #require(week.calendarEvents.first { $0.id == "rare-holiday" })
        #expect(holiday.summary == "")
        #expect(holiday.durationMinutes == 1440)
        // Both availability kinds.
        let block = try #require(week.availability.first { !$0.isOpen })
        #expect(block.categoryID == nil)
        #expect(block.reason == nil)
        #expect(week.availability.contains { $0.isOpen && $0.categoryID == "work" })
        // A windowed sync that missed this week, with a warning.
        let sync = try #require(week.lastSync)
        #expect(sync.windowFrom == "2026-10-19T00:00:00-04:00")
        #expect(sync.coversRange == false)
        #expect(sync.warnings.count == 1)
        // Goal-linked, zero-length and bare-project logs.
        #expect(week.timeLogs.contains { $0.goalTitle == "Raised beds" && $0.taskID == nil && $0.durationMinutes == 70 })
        let marker = try #require(week.timeLogs.first { $0.notes == "Zero-length marker" })
        #expect(marker.durationMinutes == 0)
        #expect(marker.startedAt == marker.stoppedAt)
        #expect(week.timeLogs.contains { $0.projectID == "quest" && $0.notes == nil && $0.taskTitle == nil })
        // By-date and refill goals.
        let beds = try #require(week.goals.first { $0.title == "Raised beds" })
        #expect(beds.progress.flavor == .byDate)
        #expect(beds.progress.remainingMinutes == 530)
        #expect(beds.progress.weeksLeft == 1)
        let compost = try #require(week.goals.first { $0.title == "Compost" })
        #expect(compost.progress.flavor == .refill)
        #expect(compost.progress.remainingMinutes == nil)
        #expect(compost.progress.weeksLeft == nil)
        #expect(compost.minChunkMinutes == nil)
        #expect(compost.notes == "Turn it weekly")
        // Agent lane: every state the server can send, placement- and run-keyed.
        #expect(Set(week.agentLaneItems.map(\.state)) == [.queued, .running, .review, .failed])
        let cancelled = try #require(week.agentLaneItems.first { $0.key == "r-5" })
        #expect(cancelled.state == .failed) // cancelled renders as failed
        #expect(cancelled.timeEntryID == nil)
        #expect(cancelled.agent == nil)
        #expect(cancelled.minutes == 0)
        #expect(Set(week.agentLaneItems.map(\.id)).count == week.agentLaneItems.count)

        // After the writes: a skipped instance has no entry and falls back to its slot.
        let after = try Rare.body(WeekPayload.self, "rare-week-after-writes")
        let skipped = try #require(after.habitInstances.first { $0.status == .skipped && $0.habitTitle == "Water plants" && $0.scheduledStart >= "2026-10-12" })
        #expect(skipped.timeEntryID == nil)
        #expect(skipped.startAt == skipped.scheduledStart)
        // A moved instance keeps its slot identity; display truth is the entry.
        let moved = try #require(after.habitInstances.first { $0.startAt == "2026-10-16T21:00:00Z" })
        #expect(moved.scheduledStart == "2026-10-13T11:00:00Z")
        #expect(moved.endAt == "2026-10-16T21:25:00Z")
        #expect(moved.habitDuration == 10)
        #expect(Set(after.habitInstances.map(\.id)).count == after.habitInstances.count)
        #expect(Set(after.placements.map(\.id)).count == after.placements.count)
        #expect(Set(after.timeLogs.map(\.id)).count == after.timeLogs.count)

        // A mid-week start still answers (the server normalizes to the Monday for budgets).
        let midweek = try Rare.body(WeekPayload.self, "rare-week-midweek-start")
        #expect(midweek.start == "2026-10-14")
        #expect(midweek.end == "2026-10-20")
        #expect(midweek.supply.weekStart == "2026-10-12")
        // A week with no data still carries envelopes, supply and generated habit instances.
        let future = try Rare.body(WeekPayload.self, "rare-week-future")
        #expect(future.placements.isEmpty)
        #expect(future.timeLogs.isEmpty)
        #expect(!future.habitInstances.isEmpty)
        #expect(!future.envelopes.isEmpty)
    }

    @Test("an empty database answers every route with empty shapes")
    func emptyDatabase() throws {
        let week = try Rare.body(WeekPayload.self, "empty-week")
        #expect(week.tasks.isEmpty && week.placements.isEmpty && week.habitInstances.isEmpty)
        #expect(week.budgets.isEmpty && week.envelopes.isEmpty && week.goals.isEmpty)
        #expect(week.agentLane == [])
        #expect(week.lastSync == nil)
        #expect(week.envelopeSummary == EnvelopeSummary(assignedMinutes: 0, confirmedMinutes: 0, scheduledMinutes: 0))
        // The server seeds work and personal categories, so supply is never empty.
        #expect(week.supply.byCategory?.map(\.categoryID) == ["work", "personal"])
        #expect(try Rare.body([Project].self, "empty-projects").isEmpty)
        #expect(try Rare.body([ProjectCategory].self, "empty-categories").count == 2)
        #expect(try Rare.body(TasksPayload.self, "empty-tasks").tasks.isEmpty)
        #expect(try Rare.body(MovesPayload.self, "empty-moves").moves.isEmpty)
        let plan = try Rare.body(WeekPlanPayload.self, "empty-week-plan")
        #expect(plan.summary.kept == nil)
        #expect(plan.summary.envelopes.isEmpty)
        #expect(plan.lockedAt == nil)
        let wrapped = try Rare.body(WrappedPayload.self, "empty-wrapped")
        #expect(wrapped.deck == [.intro, .outro])
        #expect(wrapped.totals.firstDay == nil)
        let insights = try Rare.body(InsightsPayload.self, "empty-insights")
        #expect(insights.goals.isEmpty && insights.habits.isEmpty && insights.trend.projects.isEmpty)
        #expect(insights.trend.weeks.count == 6)
        let runs = try Rare.body(AgentRunsPayload.self, "empty-agent-runs")
        #expect(runs.runs.isEmpty)
        #expect(runs.counts == AgentRunCounts(running: 0, reviewOpen: 0))
        let lock = try Rare.body(WeekLockResult.self, "empty-week-lock")
        #expect(lock.intents == [])
        #expect(lock.alreadyLocked == false)
        let mode = try Rare.body(WeekModeResult.self, "empty-week-mode")
        #expect(mode.changed.isEmpty && mode.skippedNoTarget == [] && mode.surplusInstances == [])
    }

    @Test("tasks, agent rows and week-plan results the demo never shows")
    func otherRareRows() throws {
        let tasks = try Rare.body(TasksPayload.self, "rare-tasks").tasks
        let paperwork = try #require(tasks.first { $0.title == "LOOSE: file the co-op paperwork" })
        #expect(paperwork.priority == .critical)
        #expect(paperwork.status == .new)
        #expect(paperwork.notes?.contains("caf\u{e9}") == true)
        #expect(paperwork.notes?.contains("\n") == true)
        let forms = try #require(tasks.first { $0.title == "LOOSE: mail the forms" })
        #expect(forms.dependsOn == paperwork.id)
        #expect(forms.snoozeUntil == "2026-10-20")
        #expect(tasks.contains { $0.status == .inProgress && !$0.isAgentTask })
        #expect(tasks.contains { $0.isAgentTask })
        #expect(tasks.first?.priority == .critical) // CRITICAL sorts first

        // One agent task placed twice: the task id repeats, the placement id does not.
        let due = try Rare.body(AgentTasksPayload.self, "rare-agent-tasks").tasks
        #expect(Set(due.map(\.id)).count < due.count)
        #expect(Set(due.map(\.timeEntryID)).count == due.count)
        let windowed = try Rare.body(AgentTasksPayload.self, "rare-agent-tasks-window").tasks
        #expect(windowed.allSatisfy { $0.startAt >= "2026-10-15T00:00:00Z" && $0.startAt <= "2026-10-17T00:00:00Z" })

        let runs = try Rare.body(AgentRunsPayload.self, "rare-agent-runs").runs
        let cancelled = try #require(runs.first { $0.status == .cancelled })
        #expect(cancelled.agent == nil)
        #expect(cancelled.outputs == [AgentRunOutput(kind: "log", ref: "runs/archive.log")])
        #expect(cancelled.notes?.contains("Stopped by hand") == true)
        #expect(cancelled.startedAt == cancelled.finishedAt)
        let running = try #require(runs.first { $0.status == .running && $0.timeEntryID != nil })
        #expect(running.finishedAt == nil)
        #expect(running.reviewOpen == false)
        #expect(running.placementStartAt == "2026-10-16T12:15:00Z")
        #expect(try Rare.body(AgentRunsPayload.self, "rare-agent-runs-limit").runs.count == 1)
        let none = try Rare.body(AgentRunsPayload.self, "rare-agent-runs-no-match")
        #expect(none.runs.isEmpty)
        #expect(none.counts.running == 2) // counts ignore the filters

        // Unplacing a task with no placement: `was` is null. SCHEDULED downgrades to NEW.
        #expect(try Rare.body(UnplaceTaskResult.self, "rare-unplace-task-without-placement").was == nil)
        #expect(try Rare.body(TaskResult.self, "rare-reopen-task-scheduled-downgrades").task.status == .new)
        #expect(try Rare.body(TaskResult.self, "rare-reopen-task-in-progress").task.status == .inProgress)
        // snooze_until is stored as sent, offset and all.
        let snoozed = try Rare.body(TaskResult.self, "rare-snooze-task-timestamp").task
        #expect(snoozed.snoozeUntil == "2026-10-21T09:00:00-04:00")
        // Skips: a task placement names its task, a habit entry does not.
        #expect(try Rare.body(SkipPlacementResult.self, "rare-skip-task-placement").deleted.taskID != nil)
        #expect(try Rare.body(SkipPlacementResult.self, "rare-skip-habit-entry-as-placement").deleted.taskID == nil)
        #expect(try Rare.body(MovePlacementResult.self, "rare-move-habit-entry-as-placement").placement.source == .habit)
        // Confirm is idempotent: the second call's actual_minutes is ignored.
        #expect(try Rare.body(ConfirmPlacementResult.self, "rare-confirm-again").timeEntry.actualMinutes == nil)
        // Odd inputs come back canonical: whole seconds, UTC.
        let odd = try Rare.body(PlaceBlockResult.self, "rare-block-fractional-duration").entry
        #expect(odd.endAt == "2026-10-16T22:22:30Z")
        #expect(odd.endAtDate != nil)
        let offset = try Rare.body(PlaceBlockResult.self, "rare-block-offset-timestamps").entry
        #expect(offset.startAt == "2026-10-16T23:00:00Z")
        #expect(offset.endAt == "2026-10-16T23:20:10Z")

        // A 0h assignment is a real zero, not a snooze; a release has no destination.
        let zero = try Rare.body(AssignEnvelopeResult.self, "rare-assign-zero").assignment
        #expect(zero.minutes == 0)
        #expect(zero.priorMinutes == nil)
        let release = try Rare.body(PullEnvelopeResult.self, "rare-pull-release-to-supply").move
        #expect(release.fromType == .project)
        #expect(release.toType == nil)
        #expect(release.toID == nil)

        // Lock intents, revisions after the lock, and a mode switch over manual rows.
        let lock = try Rare.body(WeekLockResult.self, "rare-week-lock")
        #expect(lock.intents?.isEmpty == false)
        #expect(lock.plan?.lockedAt == "2026-10-16T12:45:00Z")
        let revised = try Rare.body(WeekPlanPayload.self, "rare-week-plan-revised")
        #expect(revised.lockedAt != nil)
        let light = try Rare.body(WeekModeResult.self, "rare-week-mode-light")
        #expect(light.keptManual.contains { $0.title == "Agency ops" && $0.minutes == 0 })
        #expect(light.skippedNoTarget?.contains { $0.envelopeID == "quest" } == true)
        #expect(light.surplusInstances?.isEmpty == false)
        #expect(light.relocked)
        let forced = try Rare.body(WeekModeResult.self, "rare-week-mode-override-manual")
        #expect(forced.keptManual.isEmpty)
        #expect(forced.restored.map(\.title) == ["Saturday farmers market"])
        let lightPlan = try Rare.body(WeekPlanPayload.self, "rare-week-plan-light")
        #expect(lightPlan.mode == .light)
        #expect(lightPlan.factor == 0.5)
        #expect(lightPlan.revisions == 5)
        #expect(lightPlan.summary.envelopes.allSatisfy { !$0.status.isUnknown })
        let statuses = Set(try ["rare-week-plan", "rare-week-plan-past", "rare-week-plan-light", "rare-week-plan-future"]
            .flatMap { try Rare.body(WeekPlanPayload.self, $0).summary.envelopes.map(\.status) })
        #expect(statuses.isSuperset(of: [.kept, .missed, .over, .snoozed, .noTarget]))
        #expect(try Rare.body(WeekPlanPayload.self, "rare-week-plan-before-history").summary.kept == nil)

        // Insights outside the current week: no look-ahead window, history as asked.
        let past = try Rare.body(InsightsPayload.self, "rare-insights-past")
        #expect(past.lookahead.inWeek == false)
        #expect(past.trend.weeks.count == 12)
        #expect(try Rare.body(InsightsPayload.self, "rare-insights-one-week").trend.weeks == ["2026-10-12"])
        let now = try Rare.body(InsightsPayload.self, "rare-insights")
        #expect(now.lookahead.dueUnplaced.map(\.title).contains("LOOSE: file the co-op paperwork"))
        #expect(now.lookahead.days.first?.openByCategory["side"] == 0)
        #expect(now.goals.contains { $0.pace == .behind })

        // Structure rows: a windowless UTC category, a floor billable project, a bare one.
        let categories = try Rare.body([ProjectCategory].self, "rare-categories")
        let side = try #require(categories.first { $0.id == "side" })
        #expect(side.defaultWindow == nil)
        #expect(side.timezone == "UTC")
        let projects = try Rare.body([Project].self, "rare-projects")
        let garden = try #require(projects.first { $0.id == "garden" })
        #expect(garden.targetDirection == .floor)
        #expect(garden.isBillable)
        #expect(garden.color == nil)
        let loose = try #require(projects.first { $0.id == "loose" })
        #expect(loose.weeklyBudgetMinutes == nil)
        #expect(loose.categoryID == "work") // the server defaults a missing category to work
    }
}

