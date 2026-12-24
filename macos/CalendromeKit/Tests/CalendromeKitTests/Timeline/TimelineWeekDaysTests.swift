// Ports tests/gui-weekdays-tz.test.ts (#82) and checks buildDays /
// findOverlap / goalChip (src/gui/app/lib/weekdays.ts) against the
// TypeScript on the recorded week.

import Foundation
import Testing
@testable import CalendromeKit

@Suite("Timeline day buckets")
struct TimelineWeekDaysTests {
    private func days(_ payload: WeekPayload) -> [TimelineDayBucket] {
        TimelineWeekDays.buildDays(payload, weekStart: "2026-07-13", zone: TL.chicago)
    }

    // MARK: tests/gui-weekdays-tz.test.ts

    @Test("files a 7pm CT placement (stored 00:00Z next day) under local Monday, not Tuesday")
    func eveningBucketsLocally() throws {
        var payload = try TL.emptyPayload()
        payload.placements = [TL.placement(id: 1, start: "2026-07-14T00:00:00Z", minutes: 30, title: "evening block")]
        let d = days(payload)
        #expect(d.first { $0.date == "2026-07-13" }?.placed.map(\.timeEntryID) == [1])
        #expect(d.first { $0.date == "2026-07-14" }?.placed.isEmpty == true)
    }

    @Test("keeps a daytime entry on its own day (no over-correction)")
    func daytimeStays() throws {
        var payload = try TL.emptyPayload()
        payload.placements = [TL.placement(id: 2, start: "2026-07-15T14:00:00Z", minutes: 60, title: "morning block")]
        #expect(days(payload).first { $0.date == "2026-07-15" }?.placed.map(\.timeEntryID) == [2])
    }

    @Test("files a deadline on the due date as written, not the local day of UTC midnight")
    func deadlineOnDueDate() throws {
        var payload = try TL.emptyPayload()
        payload.tasks = [
            TL.task(id: 20, due: "2026-07-16"),
            TL.task(id: 21, due: "2026-07-16T00:00:00Z"),
            // A due with a real time is an instant: 02:00Z on the 17th is the 16th in Chicago.
            TL.task(id: 22, due: "2026-07-17T02:00:00Z"),
            TL.task(id: 23, due: "2026-07-16", status: .archived),
        ]
        let d = days(payload)
        #expect(d.first { $0.date == "2026-07-16" }?.deadlines.map(\.id) == [20, 21, 22])
        #expect(d.first { $0.date == "2026-07-15" }?.deadlines.isEmpty == true)
        #expect(d.first { $0.date == "2026-07-17" }?.deadlines.isEmpty == true)
    }

    // MARK: More of buildDays

    @Test("only an in-week placement suppresses its task's deadline marker")
    func outOfWeekPlacementKeepsDeadline() throws {
        var payload = try TL.emptyPayload()
        payload.tasks = [TL.task(id: 10, due: "2026-07-16"), TL.task(id: 11, due: "2026-07-17")]
        payload.placements = [
            // Next Monday: in the payload's slack day, not in the rendered week.
            TL.placement(id: 1, taskID: 10, start: "2026-07-20T15:00:00Z", minutes: 30),
            TL.placement(id: 2, taskID: 11, start: "2026-07-14T15:00:00Z", minutes: 30),
        ]
        let d = days(payload)
        #expect(d.flatMap(\.deadlines).map(\.id) == [10])
        #expect(d.flatMap(\.placed).map(\.timeEntryID) == [2])
    }

    @Test("a SKIPPED habit instance never renders or counts")
    func skippedHabit() throws {
        var payload = try TL.payload()
        let before = TimelineWeekDays.buildDays(payload, weekStart: TL.week, zone: TL.chicago)
        payload.habitInstances[1].status = .skipped // Tue morning run, 30 min
        let after = TimelineWeekDays.buildDays(payload, weekStart: TL.week, zone: TL.chicago)
        #expect(after[1].habits.count == before[1].habits.count - 1)
        #expect(after[1].totalMin == before[1].totalMin - 30)
    }

    @Test("buckets match JS on the demo week", arguments: TimelineGolden.zones)
    func bucketsMatchJS(tz: String) throws {
        let zone = TL.zone(tz)
        let got = TimelineWeekDays.buildDays(try TL.payload(), weekStart: TL.week, zone: zone)
        let want = try Golden.objects(tz, "days")
        #expect(got.count == 7)
        for (g, w) in zip(got, want) {
            #expect(g.date == w["date"] as? String)
            #expect(g.placed.map(\.timeEntryID) == w["placed"] as? [Int], "\(tz) \(g.date) placed")
            #expect(g.deadlines.map(\.id) == w["deadlines"] as? [Int], "\(tz) \(g.date) deadlines")
            #expect(g.habits.map(\.id) == w["habits"] as? [Int], "\(tz) \(g.date) habits")
            #expect(g.logs.map(\.id) == w["logs"] as? [Int], "\(tz) \(g.date) logs")
            #expect(g.meetings.map(\.id) == w["meetings"] as? [String], "\(tz) \(g.date) meetings")
            #expect(g.agent.map(\.key) == w["agent"] as? [String], "\(tz) \(g.date) agent")
            #expect(g.totalMin == Golden.int(w["totalMin"]!), "\(tz) \(g.date) totalMin")
            #expect(g.agentMin == Golden.int(w["agentMin"]!), "\(tz) \(g.date) agentMin")
        }
    }

    @Test("findOverlap matches JS across the demo week", arguments: TimelineGolden.zones)
    func overlapMatchesJS(tz: String) throws {
        let zone = TL.zone(tz)
        let days = TimelineWeekDays.buildDays(try TL.payload(), weekStart: TL.week, zone: zone)
        var clashes = 0
        for row in try Golden.rows(tz, "overlaps") {
            let (day, s, e) = (Golden.int(row[0]), Golden.int(row[1]), Golden.int(row[2]))
            let got = TimelineWeekDays.findOverlap(in: days[day], startMin: s, endMin: e, zone: zone)
            #expect(got == row[3] as? String, "\(tz) day \(day) \(s)-\(e)")
            if got != nil { clashes += 1 }
        }
        #expect(clashes > 0)
    }

    @Test("a moving block does not collide with itself")
    func overlapExcludesSelf() throws {
        let days = TimelineWeekDays.buildDays(try TL.payload(), weekStart: TL.week, zone: TL.chicago)
        let fri = days[4]
        // Entry 58 sits 12:00-13:30 in Chicago.
        #expect(TimelineWeekDays.findOverlap(in: fri, startMin: 720, endMin: 780, zone: TL.chicago) == "LUXE: handoff notes")
        #expect(TimelineWeekDays.findOverlap(in: fri, startMin: 720, endMin: 780, excludeEntryID: 58, zone: TL.chicago) == nil)
        // Touching edges do not overlap.
        #expect(TimelineWeekDays.findOverlap(in: fri, startMin: 660, endMin: 720, excludeEntryID: nil, zone: TL.chicago) == nil)
        // A goal block has no task title: it reads "placement".
        #expect(TimelineWeekDays.findOverlap(in: fri, startMin: 990, endMin: 1020, zone: TL.chicago) == "placement")
        // A habit excludes itself by its linked entry.
        let sat = days[5]
        #expect(TimelineWeekDays.findOverlap(in: sat, startMin: 480, endMin: 510, zone: TL.chicago) == "Saturday farmers market")
        #expect(TimelineWeekDays.findOverlap(in: sat, startMin: 480, endMin: 510, excludeEntryID: 60, zone: TL.chicago) == nil)
    }

    @Test("goal chips match JS; labels fall back task, goal, notes, untitled")
    func labels() throws {
        let payload = try TL.payload()
        let chips = try #require(try Golden.zone("UTC")["goalChips"] as? [String])
        #expect(payload.goals.map { TimelineWeekDays.goalChip($0.progress) } == chips)
        #expect(TimelineWeekDays.placementLabel(taskTitle: "T", goalTitle: "G", notes: "N") == "T")
        #expect(TimelineWeekDays.placementLabel(taskTitle: nil, goalTitle: "G", notes: "N") == "G")
        #expect(TimelineWeekDays.placementLabel(taskTitle: nil, goalTitle: nil, notes: "N") == "N")
        #expect(TimelineWeekDays.placementLabel(taskTitle: nil, goalTitle: nil, notes: nil) == "(untitled)")
    }

    @Test("the category filter keeps unassigned rows and drops the other category")
    func filter() throws {
        let payload = try TL.payload()
        let meta = try TL.meta()
        let work = TimelineWeekDays.filter(payload, categoryView: "work", meta: meta)
        let personal = TimelineWeekDays.filter(payload, categoryView: "personal", meta: meta)
        #expect(work.placements.map(\.timeEntryID) == [58, 59, 78])
        #expect(personal.placements.map(\.timeEntryID) == [73, 67, 68])
        #expect(work.placements.count + personal.placements.count == payload.placements.count)
        #expect(work.habitInstances.isEmpty)
        #expect(personal.habitInstances.count == payload.habitInstances.count)
        #expect(work.goals.isEmpty && personal.goals.count == 2)
        // Envelopes are not filtered: block stripes read the full set.
        #expect(work.envelopes == payload.envelopes)
        var unassigned = payload
        unassigned.placements[0].projectID = nil
        #expect(TimelineWeekDays.filter(unassigned, categoryView: "personal", meta: meta).placements.map(\.timeEntryID).contains(58))
    }

    @Test("overdue cues: started and still unconfirmed / planned")
    func overdue() throws {
        let payload = try TL.payload()
        let z = TL.chicago
        let meeting = try #require(payload.calendarEvents.first { $0.id == "w3-pitch-final" }) // 14:00Z, UNCONFIRMED
        #expect(!TimelineWeekDays.isOverdue(meeting, now: TL.now, zone: z))
        #expect(TimelineWeekDays.isOverdue(meeting, now: TL.now.addingTimeInterval(2 * 3600), zone: z))
        let confirmed = try #require(payload.calendarEvents.first { $0.status == .confirmed })
        #expect(!TimelineWeekDays.isOverdue(confirmed, now: TL.now.addingTimeInterval(86_400 * 30), zone: z))
        let planned = try #require(payload.habitInstances.first { $0.id == 17 }) // Tue, PLANNED
        #expect(TimelineWeekDays.isOverdue(planned, now: TL.now, zone: z))
        let complete = try #require(payload.habitInstances.first { $0.id == 16 })
        #expect(!TimelineWeekDays.isOverdue(complete, now: TL.now, zone: z))
        #expect(!TimelineWeekDays.isOverdue(payload.placements[0], now: TL.now, zone: z))
        #expect(TimelineWeekDays.isOverdue(payload.placements[0], now: TL.now.addingTimeInterval(5 * 3600), zone: z))
    }
}
