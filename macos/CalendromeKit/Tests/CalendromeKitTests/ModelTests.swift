// Model behaviours the fixtures cannot show: unknown enum values, absent
// vs null keys, timestamps, and wrapped cards the demo data never fills.

import Foundation
import Testing
@testable import CalendromeKit

@Suite("Models")
struct ModelTests {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    // MARK: - Open enums

    @Test func knownAndUnknownRawValues() {
        #expect(TaskStatus(rawValue: "IN_PROGRESS") == .inProgress)
        #expect(TaskStatus.inProgress.rawValue == "IN_PROGRESS")
        #expect(TimeEntrySource(rawValue: "gcal-sync") == .gcalSync)
        #expect(GoalFlavor(rawValue: "by_date") == .byDate)
        #expect(WrappedCardID.allKnown.count == 12)

        let paused = TaskStatus(rawValue: "PAUSED")
        #expect(paused == .unknown("PAUSED"))
        #expect(paused.isUnknown)
        #expect(paused.rawValue == "PAUSED")
        #expect(!TaskStatus.new.isUnknown)
        #expect("\(EnvelopeFunding.onTrack)" == "on_track")
    }

    @Test("an unknown enum value from a newer server decodes and re-encodes verbatim")
    func unknownEnumValuesSurviveDecoding() throws {
        let json = """
        {"id":1,"project_id":"luxe","title":"T","notes":null,"priority":"URGENT","status":"PAUSED",
         "duration_minutes":30,"due":null,"snooze_until":null,"actor":"robot"}
        """
        let task = try decode(TaskItem.self, json)
        #expect(task.priority == .unknown("URGENT"))
        #expect(task.status == .unknown("PAUSED"))
        #expect(task.actor == .unknown("robot"))
        #expect(task.isAgentTask == false)
        let back = try JSON(encoding: task)
        #expect(back["status"] == .string("PAUSED"))
        #expect(back["priority"] == .string("URGENT"))

        let lane = try decode([AgentLaneState].self, #"["queued","paused"]"#)
        #expect(lane == [.queued, .unknown("paused")])
        let deck = try decode([WrappedCardID].self, #"["intro","mystery_card","outro"]"#)
        #expect(deck == [.intro, .unknown("mystery_card"), .outro])
    }

    @Test func enumsWorkAsDictionaryKeysAndInSets() {
        let known: Set<EnvelopeType> = [.project, .goal, .habit]
        #expect(known.contains(EnvelopeType(rawValue: "goal")))
        #expect(!known.contains(EnvelopeType(rawValue: "team")))
    }

    // MARK: - Absent vs null

    @Test("server extras may be absent: a lean task decodes")
    func absentExtras() throws {
        // Exactly the fields src/gui/app/types.ts names, nothing more.
        let task = try decode(TaskItem.self, """
        {"id":1,"project_id":"luxe","title":"T","notes":null,"priority":"LOW","status":"NEW",
         "duration_minutes":30,"due":null,"snooze_until":null}
        """)
        #expect(task.actor == nil)
        #expect(task.createdAt == nil)
        #expect(task.dependsOn == nil)

        let project = try decode(Project.self, #"{"id":"p","name":"P","prefix":"P","color":null,"category_id":null}"#)
        #expect(project.weeklyBudgetMinutes == nil)
        #expect(project.isBillable == false)
    }

    @Test("a required key that is missing fails loudly")
    func missingRequiredKey() {
        #expect(throws: DecodingError.self) {
            _ = try decode(TaskItem.self, #"{"id":1,"title":"T"}"#)
        }
    }

    @Test("a week payload from a server without the agent lane decodes")
    func weekWithoutAgentLane() throws {
        var json = try JSON(data: Fixtures.get("week"))
        guard case .object(var dict) = json else { return }
        dict["agent_lane"] = nil
        dict["last_sync"] = .null
        json = .object(dict)
        let week = try JSONDecoder().decode(WeekPayload.self, from: json.data)
        #expect(week.agentLane == nil)
        #expect(week.agentLaneItems.isEmpty)
        #expect(week.lastSync == nil)
    }

    @Test func nilOptionalsEncodeAsAbsentKeys() throws {
        let body = try JSON(encoding: MoveBody(start: "2026-10-16T19:30:00Z"))
        #expect(body == .object(["start": .string("2026-10-16T19:30:00Z")]))
        let run = AgentRunOutput(kind: "branch", ref: "agent/x")
        #expect(try JSON(encoding: run)["label"] == nil)
    }

    @Test func modelsAreMutableValueTypes() throws {
        // Optimistic overlays patch a copy of the payload (useWeekData.applyLocal).
        var week = try Fixtures.decode(WeekPayload.self, get: "week")
        let original = week
        week.placements[0].startAt = "2026-10-16T18:00:00Z"
        #expect(week != original)
        #expect(original.placements[0].startAt == "2026-10-16T17:00:00Z")
    }

    // MARK: - Timestamps

    @Test func canonicalUTCParsing() throws {
        let date = try #require(CanonicalUTC.date(from: "2026-10-16T17:00:00Z"))
        #expect(date.timeIntervalSince1970 == 1_792_170_000)
        #expect(CanonicalUTC.string(from: date) == "2026-10-16T17:00:00Z")
        // Tolerated: fractional seconds and explicit offsets name the same instant.
        #expect(CanonicalUTC.date(from: "2026-10-16T17:00:00.000Z") == date)
        #expect(CanonicalUTC.date(from: "2026-10-16T13:00:00-04:00") == date)
        // Not an instant without a zone the client would have to guess.
        #expect(CanonicalUTC.date(from: "2026-10-16T17:00:00") == nil)
        #expect(CanonicalUTC.date(from: "2026-10-16") == nil)
        #expect(CanonicalUTC.date(from: "soon") == nil)
        #expect(CanonicalUTC.date(from: nil as String?) == nil)
        // Sub-second input formats back to whole seconds.
        #expect(CanonicalUTC.string(from: Date(timeIntervalSince1970: 1_792_170_000.75)) == "2026-10-16T17:00:00Z")
    }

    @Test func everyFixtureTimestampParses() throws {
        let week = try Fixtures.decode(WeekPayload.self, get: "week")
        #expect(week.placements.allSatisfy { $0.startAtDate != nil && $0.endAtDate != nil })
        #expect(week.habitInstances.allSatisfy { $0.startAtDate != nil && $0.scheduledStartDate != nil })
        #expect(week.timeLogs.allSatisfy { $0.startedAtDate != nil && $0.stoppedAtDate != nil })
        #expect(week.calendarEvents.allSatisfy { $0.startDate != nil && $0.endDate != nil })
        #expect(week.availability.allSatisfy { $0.startDate != nil && $0.endDate != nil })
        #expect(week.agentLaneItems.allSatisfy { $0.startAtDate != nil && $0.endAtDate != nil })
        #expect(week.lastSync?.syncedAtDate != nil)
    }

    // MARK: - Wrapped cards the demo never fills

    @Test("archetype, got_away and roast decode from the src/wrapped.ts shape")
    func wrappedSyntheticCards() throws {
        // Hand-written from the WrappedPayload interface: the demo year is
        // too short for these cards, so no recorded fixture has them.
        var json = try JSON(data: Fixtures.get("wrapped-all"))
        guard case .object(var dict) = json else { return }
        dict["archetype"] = try JSON(data: Data("""
        {"letters":"PLDM","axes":{
          "planning":{"letter":"P","placement_share":0.812,"placement_minutes":3900,"manual_minutes":900},
          "chronotype":{"letter":"L","median_start_hour":9.25},
          "estimate":{"letter":"D","ratio":1.31,"tasks":12,"estimated_minutes":2400,"actual_minutes":3144},
          "focus":{"letter":"M","mean_projects_per_day":1.42,"worked_days":17}}}
        """.utf8))
        dict["got_away"] = try JSON(data: Data("""
        {"task_id":12,"title":"LUXE: round 2 deck","project_id":"luxe","sessions":5,"minutes":540,
         "estimate_minutes":180,"ratio":3,"first_session":"2026-10-05","last_session":"2026-10-09",
         "span_days":5,"runner_up":{"title":"PITCH: final deck","sessions":4}}
        """.utf8))
        dict["roast"] = try JSON(data: Data("""
        {"kind":"estimate_miss","title":"LUXE: round 2 deck","count":2.5,"minutes":null,"project_id":"luxe"}
        """.utf8))
        json = .object(dict)

        let wrapped = try Fixtures.roundTrip(WrappedPayload.self, from: json.data, label: "wrapped synthetic")
        let archetype = try #require(wrapped.archetype)
        #expect(archetype.letters == "PLDM")
        #expect(archetype.axes.planning.placementShare == 0.812)
        #expect(archetype.axes.chronotype.medianStartHour == 9.25)
        #expect(archetype.axes.estimate.ratio == 1.31)
        #expect(archetype.axes.focus.meanProjectsPerDay == 1.42)
        let gotAway = try #require(wrapped.gotAway)
        #expect(gotAway.ratio == 3)
        #expect(gotAway.runnerUp == WrappedRunnerUp(title: "PITCH: final deck", sessions: 4))
        let roast = try #require(wrapped.roast)
        #expect(roast.kind == .estimateMiss)
        #expect(roast.count == 2.5) // a ratio here, not a whole count
        #expect(roast.minutes == nil)
    }
}
