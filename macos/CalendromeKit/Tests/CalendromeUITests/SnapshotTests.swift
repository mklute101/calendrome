// The tooling every agent sees its work through: the snapshot renderer,
// the registry and the automation script.

import Foundation
import AppKit
import Testing
import CalendromeKit
@testable import CalendromeUI

@MainActor
@Suite struct SnapshotTests {
    /// Distinct colours in a PNG, sampled on a grid: a blank render has one.
    private func colours(_ data: Data) throws -> (size: CGSize, distinct: Int) {
        let rep = try #require(NSBitmapImageRep(data: data))
        var seen = Set<UInt32>()
        for x in stride(from: 0, to: rep.pixelsWide, by: max(1, rep.pixelsWide / 60)) {
            for y in stride(from: 0, to: rep.pixelsHigh, by: max(1, rep.pixelsHigh / 60)) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let r = UInt32(c.redComponent * 255), g = UInt32(c.greenComponent * 255), b = UInt32(c.blueComponent * 255)
                seen.insert(r << 16 | g << 8 | b)
            }
        }
        return (CGSize(width: rep.pixelsWide, height: rep.pixelsHigh), seen.count)
    }

    @Test func registryNamesAreUniqueAndCoverEveryFeature() {
        let names = SnapshotRegistry.entries.map(\.name)
        #expect(Set(names).count == names.count)
        for name in ["window", "window/drag", "theme", "timeline", "task-panel", "budget", "menu-bar", "terminal"] {
            #expect(names.contains(name), "missing \(name)")
        }
        #expect(SnapshotRegistry.entry(named: "nope") == nil)
    }

    @Test func rendersAViewToANonBlankPNGAtTheAskedSize() async throws {
        var request = SnapshotRequest()
        request.size = CGSize(width: 600, height: 400)
        request.scale = 1
        request.settle = 0.15
        let light = try colours(try await SnapshotRunner.render(view: "theme", request))
        #expect(light.size == CGSize(width: 600, height: 400))
        #expect(light.distinct > 12)

        request.appearance = .dark
        request.scale = 2
        let dark = try colours(try await SnapshotRunner.render(view: "theme", request))
        #expect(dark.size == CGSize(width: 1200, height: 800))
        #expect(dark.distinct > 12)
    }

    @Test func theTimelineSnapshotShowsTheFixtureWeek() async throws {
        var request = SnapshotRequest()
        request.scale = 1
        request.settle = 0.2
        let entry = try #require(SnapshotRegistry.entry(named: "timeline"))
        let picture = try colours(try await SnapshotRunner.render(entry, request))
        #expect(picture.size == entry.size)
        #expect(picture.distinct > 6)
    }

    @Test func aLiveSnapshotRefusesTheRealPort() async throws {
        var request = SnapshotRequest()
        request.source = .live(URL(string: "http://127.0.0.1:3737")!)
        await #expect(throws: SnapshotError.self) { try await SnapshotRunner.render(view: "theme", request) }
        await #expect(throws: SnapshotError.self) { try await SnapshotRunner.render(view: "nope") }
    }

    @Test func aScriptNavigatesRunsCommandsAndDrags() async throws {
        let context = try AppContext.fixtures(registersFeatures: false)
        await context.store.refetch()
        context.drag.registerGrid(frame: CGRect(x: 300, y: 100, width: 744, height: 934), grid: TimelineGrid(width: 744))
        let script = AppScript(context: context)
        script.echo = false
        let ok = await script.run("""
        # comments and blank lines are skipped

        expect route timeline
        route budget
        expect route budget
        week previous
        expect week 2026-10-05
        command week.today
        expect week 2026-10-12
        open calendrome://timeline
        category all
        expect category all
        panel terminal on
        command terminal.planWeek
        expect terminal-requests 1
        drag-begin task 21
        drag-move slot 4 14:30
        expect dragging true
        drag-cancel
        expect dragging false
        drag task 21 slot 4 14:30
        expect last-toast Placed “OPS: timesheets” on Oct 16 2:30 PM
        """)
        #expect(ok, "\(script.log.filter { $0.hasPrefix("FAIL") })")
        #expect(context.layout.terminalVisible)
    }

    @Test func aScriptReportsWhatFailed() async throws {
        let context = try AppContext.fixtures(registersFeatures: false)
        let script = AppScript(context: context)
        script.echo = false
        let ok = await script.run("""
        route nowhere
        command no.such.command
        expect route budget
        drag task 21 slot 1 10:00
        bogus
        expect route timeline
        """)
        #expect(!ok)
        #expect(script.log.filter { $0.hasPrefix("FAIL") }.count == 5)
        #expect(script.log.last == "ok expect route timeline")
    }
}
