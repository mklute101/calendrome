// Shared inputs for the timeline tests: the recorded demo week, the
// TypeScript golden outputs, and small builders.

import CoreGraphics
import Foundation
import Testing
@testable import CalendromeKit

enum TL {
    /// The demo week every fixture was recorded in.
    static let week = "2026-10-12"
    /// The sandbox clock: Fri 2026-10-16 07:45 in Chicago.
    static let now = Date(timeIntervalSince1970: 1_792_154_700) // 2026-10-16T12:45:00Z
    static let chicago = TimelineZone(TimeZone(identifier: "America/Chicago")!)
    static let utc = TimelineZone(TimeZone(identifier: "UTC")!)

    static func zone(_ id: String) -> TimelineZone { TimelineZone(TimeZone(identifier: id)!) }

    static func payload(_ name: String = "week") throws -> WeekPayload {
        try JSONDecoder().decode(WeekPayload.self, from: Fixtures.get(name))
    }

    static func meta() throws -> TimelineProjectMeta {
        TimelineProjectMeta(projects: try JSONDecoder().decode([Project].self, from: Fixtures.get("projects")))
    }

    static func model(
        _ payload: WeekPayload? = nil, categoryView: String = "all", now: Date = TL.now,
        zone: TimelineZone = TL.chicago, dragOrigin: TimelineDragSource? = nil
    ) throws -> TimelineModel {
        TimelineModel(
            payload: try payload ?? TL.payload(), meta: try meta(), weekStart: week,
            categoryView: categoryView, now: now, zone: zone, dragOrigin: dragOrigin
        )
    }

    /// A 744px grid: 100px day columns after the 44px gutter.
    static func grid(lane: Bool = false) -> TimelineGrid { TimelineGrid(width: 744, showsAgentLane: lane) }

    /// A grid point in day `day`, `y` px below the top of the body.
    static func point(day: Int, y: CGFloat, grid: TimelineGrid = TL.grid(), dx: CGFloat = 20) -> CGPoint {
        CGPoint(x: grid.dayX(day) + dx, y: grid.bodyTop + y)
    }

    static func placement(
        id: Int = 1, taskID: Int? = 10, goalID: Int? = nil, start: String, minutes: Int,
        title: String? = "Block", project: String? = "acme", zone: TimelineZone = TL.chicago
    ) -> Placement {
        Placement(
            timeEntryID: id, taskID: taskID, goalID: goalID, startAt: start,
            endAt: zone.resizeEndISO(startAt: start, durationMinutes: minutes) ?? start,
            status: .unconfirmed, durationMinutes: minutes, taskTitle: title, projectID: project
        )
    }

    static func task(id: Int = 10, title: String = "Write report", minutes: Int = 60, project: String = "acme", due: String? = nil, status: TaskStatus = .new) -> TaskItem {
        TaskItem(id: id, projectID: project, title: title, priority: .medium, status: status, durationMinutes: minutes, due: due)
    }

    /// An empty week payload to overlay rows on.
    static func emptyPayload() throws -> WeekPayload {
        var p = try payload()
        p.tasks = []; p.placements = []; p.habitInstances = []; p.timeLogs = []
        p.calendarEvents = []; p.agentLane = []; p.goals = []; p.habitScores = []; p.envelopes = []
        return p
    }
}

/// The golden outputs of the TypeScript lib, per timezone.
enum Golden {
    nonisolated(unsafe) static let all: [String: [String: Any]] = {
        let data = Data(TimelineGolden.json.utf8)
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: [String: Any]] ?? [:]
    }()

    static func zone(_ tz: String) throws -> [String: Any] {
        try #require(all[tz], "no golden data for \(tz)")
    }

    static func rows(_ tz: String, _ key: String) throws -> [[Any]] {
        try #require(try zone(tz)[key] as? [[Any]], "golden \(key) is not rows")
    }

    static func objects(_ tz: String, _ key: String) throws -> [[String: Any]] {
        try #require(try zone(tz)[key] as? [[String: Any]], "golden \(key) is not objects")
    }

    static func double(_ any: Any) -> Double { (any as? NSNumber)?.doubleValue ?? .nan }
    static func int(_ any: Any) -> Int { (any as? NSNumber)?.intValue ?? Int.min }
}

/// SplitMix64: a seeded generator so property tests are reproducible.
struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
