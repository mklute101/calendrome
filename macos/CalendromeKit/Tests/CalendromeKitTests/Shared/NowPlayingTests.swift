// NowPlaying against the recorded demo week (Fri 2026-10-16, New York).

import Foundation
import Testing
@testable import CalendromeKit

@Suite struct NowPlayingTests {
    private let zone = ViewerZone(TimeZone(identifier: "America/New_York")!)

    private func load() throws -> (WeekPayload, ProjectMeta) {
        let week = try JSONDecoder().decode(WeekPayload.self, from: Fixtures.get("week"))
        let projects = try JSONDecoder().decode([Project].self, from: Fixtures.get("projects"))
        return (week, ProjectMeta(projects: projects))
    }

    private func at(_ iso: String, view: CategoryView = .work) throws -> NowPlaying {
        let (week, meta) = try load()
        return NowPlaying(week: week, meta: meta, view: view, now: try #require(zone.date(iso)), zone: zone)
    }

    @Test func beforeTheFirstBlockThereIsOnlyANext() throws {
        // 08:45: the pitch presentation is at 10:00.
        let playing = try at("2026-10-16T12:45:00Z")
        #expect(playing.current == nil)
        #expect(playing.next?.title == "Holiday pitch presentation")
        #expect(playing.next?.kind == .meeting)
        #expect(playing.minutesUntilNext == 75)
        #expect(playing.nextIsToday)
        #expect(playing.nextLine == "Next: Holiday pitch presentation at 10:00 AM")
        #expect(playing.menuBarTitle == "Holiday pitch presentation at 10:00 AM")
        #expect(playing.minutesLeft == nil)
        #expect(playing.progress == nil)
    }

    @Test func insideABlockItIsCurrentWithTimeLeft() throws {
        // 10:30, halfway through the 10:00-11:30 presentation.
        let playing = try at("2026-10-16T14:30:00Z")
        #expect(playing.current?.title == "Holiday pitch presentation")
        #expect(playing.minutesLeft == 60)
        #expect(playing.currentDetail == "1h left")
        #expect(abs((playing.progress ?? 0) - 1.0 / 3.0) < 0.001)
        #expect(playing.next?.title == "LUXE: handoff notes")
        #expect(playing.menuBarTitle == "Holiday pitch presentation · 1h left")
    }

    @Test func aBlockEndsExactlyAtItsEnd() throws {
        // 11:30 sharp: the presentation is over, nothing is current.
        let playing = try at("2026-10-16T15:30:00Z")
        #expect(playing.current == nil)
        #expect(playing.next?.title == "LUXE: handoff notes")
        // One second before, it still is, with a minute left.
        let before = try at("2026-10-16T15:29:59Z")
        #expect(before.current?.title == "Holiday pitch presentation")
        #expect(before.minutesLeft == 1)
    }

    @Test func blocksAreSortedAndCarryTheirProjectColour() throws {
        let (week, meta) = try load()
        let blocks = NowPlaying.blocks(in: week, meta: meta, view: .work, zone: zone)
        #expect(!blocks.isEmpty)
        #expect(blocks.map(\.start) == blocks.map(\.start).sorted())
        #expect(Set(blocks.map(\.id)).count == blocks.count)
        for block in blocks {
            #expect(block.end > block.start)
            #expect(block.color.hasPrefix("#"))
            #expect(block.color == meta.color(of: block.projectID))
        }
    }

    @Test func theWorkViewNeverNamesAPersonalBlock() throws {
        let (week, meta) = try load()
        let work = NowPlaying.blocks(in: week, meta: meta, view: .work, zone: zone)
        let all = NowPlaying.blocks(in: week, meta: meta, view: .all, zone: zone)
        #expect(all.count > work.count)
        for block in work {
            guard let project = block.projectID else { continue }
            #expect(meta.category(of: project) == "work")
        }
    }

    @Test func afterTheLastBlockNextIsNilOrAnotherDay() throws {
        // Friday 23:30: whatever is next is not today.
        let playing = try at("2026-10-17T03:30:00Z", view: .all)
        #expect(playing.current == nil)
        if let next = playing.next {
            #expect(!playing.nextIsToday)
            #expect(playing.nextLine?.contains(next.title) == true)
            #expect(playing.nextLine?.contains(" at ") == false)
        }
        #expect(playing.menuBarTitle == nil)
    }

    @Test func noPayloadIsEmpty() {
        let playing = NowPlaying(week: nil, meta: ProjectMeta(), now: Date(), zone: zone)
        #expect(playing.current == nil)
        #expect(playing.next == nil)
        #expect(playing.upcoming.isEmpty)
        #expect(playing.menuBarTitle == nil)
    }
}
