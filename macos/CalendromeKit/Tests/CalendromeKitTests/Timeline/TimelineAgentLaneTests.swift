// Ports the client half of tests/gui-agent-lane.test.ts (lane geometry
// and labels, day buckets, the category filter). The server half of that
// file (buildAgentLane, runState) is server code and stays in vitest.

import CoreGraphics
import Foundation
import Testing
@testable import CalendromeKit

@Suite("Timeline agent lane")
struct TimelineAgentLaneTests {
    private func item(
        key: String = "p-1", start: String = "2026-07-15T10:00:00", end: String = "2026-07-15T11:00:00",
        state: AgentLaneState = .queued, agent: String? = nil, summary: String? = nil,
        feeds: Int? = nil, feedsStart: String? = nil, feedsTitle: String? = nil
    ) -> AgentLaneItem {
        AgentLaneItem(
            key: key, timeEntryID: 1, runID: nil, taskID: 1, title: "Work", projectID: "acme",
            startAt: start, endAt: end, minutes: 60, state: state, agent: agent, summary: summary,
            feedsTimeEntryID: feeds, feedsStartAt: feedsStart, feedsTitle: feedsTitle
        )
    }

    @Test("places in-hours work by time and stacks out-of-hours work as chips")
    func layout() throws {
        // Local-time timestamps: geometry reads the viewer's local clock.
        let boxes = TimelineAgentLane.layout([
            item(key: "a", start: "2026-07-15T01:00:00", end: "2026-07-15T02:00:00"),
            item(key: "b", start: "2026-07-15T03:00:00", end: "2026-07-15T03:30:00"),
            item(key: "c", start: "2026-07-15T09:00:00", end: "2026-07-15T10:30:00"),
            item(key: "d", start: "2026-07-15T23:00:00", end: "2026-07-15T23:30:00"),
            item(key: "e", start: "2026-07-15T06:30:00", end: "2026-07-15T08:00:00"),
        ], zone: TL.chicago)
        let k = Dictionary(uniqueKeysWithValues: boxes.map { ($0.item.key, $0) })
        let chip = TimelineAgentLane.chipPx
        #expect(k["a"]?.chip == .early)
        #expect(k["a"]?.top == 2)
        #expect(k["a"]?.height == chip)
        #expect(k["b"]?.chip == .early)
        #expect(k["b"]?.top == 2 + chip + 2)
        #expect(k["c"]?.chip == nil)
        #expect(k["c"]?.top == 120)
        #expect(k["c"]?.height == 90)
        #expect(k["d"]?.chip == .late)
        #expect(k["d"]?.top == TimelineGeometry.timelineHeight - (chip + 2))
        #expect(k["e"]?.chip == nil)
        #expect(k["e"]?.top == 0) // clipped at 7a
        #expect(k["e"]?.height == 60)
    }

    @Test("fed blocks show the most urgent state feeding them")
    func fed() {
        let fed = TimelineAgentLane.fedStates([
            item(key: "a", state: .reviewed, feeds: 9),
            item(key: "b", state: .failed, feeds: 9),
            item(key: "c", state: .running, feeds: 7),
            item(key: "d"),
        ])
        #expect(fed == [9: .failed, 7: .running])
        #expect(TimelineAgentLane.fedTag(.failed) == .init(text: "▲ agent failed", tone: .failed))
        #expect(TimelineAgentLane.fedTag(.queued).tone == .waiting)
        #expect(TimelineAgentLane.fedTag(.running).text == "○ waiting on agent")
        #expect(TimelineAgentLane.fedTag(.review) == .init(text: "◆ from agent", tone: .done))
        #expect(TimelineAgentLane.fedTag(.reviewed).tone == .done)
    }

    @Test("labels say it is agent time and name the fed block")
    func label() {
        let label = TimelineAgentLane.label(
            item(state: .review, agent: "local-tick", feeds: 3, feedsStart: "2026-07-16T14:00:00", feedsTitle: "Client call")
        ) { String($0.dropFirst(11).prefix(5)) }
        #expect(label == "Done, needs review: Work\n10:00 to 11:00 (agent time, not your hours)\nFeeds: Client call at 14:00\nAgent: local-tick")
    }

    @Test("glyphs and labels per state")
    func states() {
        #expect(AgentLaneState.allKnown.map(TimelineAgentLane.glyph) == ["○", "▶", "◆", "✓", "▲"])
        #expect(AgentLaneState.allKnown.map { TimelineAgentLane.label($0) } == [
            "Queued", "Running", "Done, needs review", "Done, reviewed", "Failed",
        ])
    }

    // MARK: Against the TypeScript, on the recorded week

    @Test("lane boxes, labels and fed states match JS on the demo week", arguments: TimelineGolden.zones)
    func matchesJS(tz: String) throws {
        let zone = TL.zone(tz)
        let payload = try TL.payload()
        let days = TimelineWeekDays.buildDays(payload, weekStart: TL.week, zone: zone)
        let lanes = try #require(try Golden.zone(tz)["lanes"] as? [[[String: Any]]])
        for (day, want) in zip(days, lanes) {
            let got = TimelineAgentLane.layout(day.agent, zone: zone)
            #expect(got.count == want.count, "\(tz) \(day.date)")
            for (g, w) in zip(got, want) {
                #expect(g.item.key == w["key"] as? String)
                #expect(abs(Double(g.top) - Golden.double(w["top"]!)) < 1e-9, "\(tz) \(g.item.key) top")
                #expect(abs(Double(g.height) - Golden.double(w["height"]!)) < 1e-9, "\(tz) \(g.item.key) height")
                #expect(g.chip?.rawValue == w["chip"] as? String, "\(tz) \(g.item.key) chip")
            }
        }
        let labels = try #require(try Golden.zone(tz)["laneLabels"] as? [String])
        #expect(payload.agentLaneItems.map { TimelineAgentLane.label($0, zone: zone) } == labels)
        let fed = try Golden.rows(tz, "fed")
        let got = TimelineAgentLane.fedStates(payload.agentLaneItems)
        #expect(got.count == fed.count)
        for row in fed {
            #expect(got[Golden.int(row[0])]?.rawValue == row[1] as? String)
        }
    }

    @Test("agent work stays out of placements and human hours, and in the lane")
    func bucketsKeepAgentTimeApart() throws {
        let payload = try TL.payload()
        let agentEntryIDs = Set(payload.agentLaneItems.compactMap(\.timeEntryID))
        #expect(Set(payload.placements.map(\.timeEntryID)).isDisjoint(with: agentEntryIDs))
        let days = TimelineWeekDays.buildDays(payload, weekStart: TL.week, zone: TL.chicago)
        let fri = try #require(days.first { $0.date == "2026-10-16" })
        // Human total: 90 + 30 + 30 + 60 placed, one 90 min meeting.
        #expect(fri.totalMin == 300)
        #expect(fri.agent.map(\.key) == ["p-74", "p-75", "r-2"])
        #expect(fri.agentMin == fri.agent.reduce(0) { $0 + $1.minutes })

        // The work view hides personal agent work like any personal block.
        var withPersonal = payload
        var personal = payload.agentLaneItems[0]
        personal.key = "p-999"
        personal.projectID = "hollow"
        withPersonal.agentLane = payload.agentLaneItems + [personal]
        let work = TimelineWeekDays.filter(withPersonal, categoryView: "work", meta: try TL.meta())
        #expect(work.agentLaneItems.map(\.key) == payload.agentLaneItems.map(\.key))
        #expect(TimelineWeekDays.filter(withPersonal, categoryView: "all", meta: try TL.meta()) == withPersonal)
    }
}
