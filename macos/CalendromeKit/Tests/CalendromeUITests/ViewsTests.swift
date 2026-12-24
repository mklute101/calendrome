// The secondary views: the Budget write path, the Wrapped deck and its
// share image, the views' commands and snapshot entries. Offline on the
// fixtures, plus one opt-in suite against a sandbox server:
//   CALENDROME_LIVE_URL=http://127.0.0.1:<port> CALENDROME_LIVE_SUITE=views swift test --filter ViewsLive

import Foundation
import AppKit
import Testing
import CalendromeKit
@testable import CalendromeUI

@MainActor
private func viewsContext(on destination: AppDestination, category: CategoryView = .all) async throws -> (AppContext, ScriptedTransport) {
    let transport = try ScriptedTransport()
    let context = AppContext(
        prefs: .ephemeral(), transport: transport, clockSource: .fixed(AppContext.demoNow),
        zone: AppContext.demoZone, monitorsEscape: false
    )
    context.store.categoryView = category
    context.router.go(destination)
    await context.store.refetch()
    return (context, transport)
}

@MainActor
@Suite struct BudgetViewTests {
    @Test func theModelGroupsEnvelopesAndFlagsTheOverspentOne() async throws {
        let (context, _) = try await viewsContext(on: .budget)
        let actions = BudgetActions(context: context)
        let model = try #require(actions.model)
        #expect(model.groups.count >= 2)
        let pullable = try #require(actions.firstPullable)
        #expect(pullable.funding == .overspent)
        #expect(!pullable.sources.isEmpty)
        #expect(model.groups.flatMap(\.rows).contains { $0.state == .snoozed })
        #expect(model.groups.flatMap(\.rows).contains { $0.weekScore != nil })
    }

    @Test func assignPostsOnceShowsTheNewValueAndClosesTheEditor() async throws {
        let (context, transport) = try await viewsContext(on: .budget)
        let actions = BudgetActions(context: context)
        let state = ViewsState.of(context)
        let row = try #require(actions.model?.groups.first?.rows.first)

        actions.beginAssign(row)
        #expect(state.editingKey == row.id)
        #expect(actions.model?.pausesPolling == true)

        await transport.hold("POST /api/assign")
        let write = Task { await actions.commitAssign(row, text: "2.5") }
        await eventually { await transport.count("POST /api/assign") == 1 }
        // Optimistic: the cell already reads the new assignment.
        #expect(actions.model?.groups.first?.rows.first?.assigned == "2.5h")
        #expect(state.editingKey == nil)
        await transport.open("POST /api/assign")
        await write.value
        // The blur that follows a commit must not post again.
        await actions.blurAssign(row, text: "2.5")
        #expect(await transport.count("POST /api/assign") == 1)
        #expect(context.toasts.toasts.last?.kind == .info)
    }

    @Test func aBadOrUntouchedAssignPostsNothing() async throws {
        let (context, transport) = try await viewsContext(on: .budget)
        let actions = BudgetActions(context: context)
        let state = ViewsState.of(context)
        let row = try #require(actions.model?.groups.first?.rows.first)

        actions.beginAssign(row)
        await actions.commitAssign(row, text: "lots")
        #expect(state.editingKey == nil)

        actions.beginAssign(row)
        await actions.blurAssign(row, text: row.assignInitial)
        #expect(state.editingKey == nil)

        actions.beginAssign(row)
        actions.cancelAssign()
        #expect(state.editingKey == nil)
        #expect(await transport.count("POST /api/assign") == 0)
    }

    @Test func coveringAnOveragePullsFromTheDonorWithAnUndo() async throws {
        let (context, transport) = try await viewsContext(on: .budget)
        let actions = BudgetActions(context: context)
        let state = ViewsState.of(context)
        let row = try #require(actions.firstPullable)
        let source = try #require(row.sources.first)

        actions.togglePull(row)
        #expect(state.pullOpenKey == row.id)
        await actions.cover(row, from: source)
        #expect(state.pullOpenKey == nil)
        #expect(await transport.count("POST /api/pull") == 1)
        #expect(context.toasts.toasts.last?.hasUndo == true)
    }

    @Test func aFailedAssignToastsTheErrorAndServerTruthReturns() async throws {
        let (context, transport) = try await viewsContext(on: .budget)
        let actions = BudgetActions(context: context)
        let row = try #require(actions.model?.groups.first?.rows.first)
        let before = row.assigned
        await transport.fail("POST /api/assign", status: 400)
        actions.beginAssign(row)
        await actions.commitAssign(row, text: "9")
        #expect(context.toasts.toasts.last?.kind == .error)
        #expect(actions.model?.groups.first?.rows.first?.assigned == before)
    }

    @Test func onlyAnOverspentPillOpensThePullMenu() async throws {
        let (context, _) = try await viewsContext(on: .budget)
        let actions = BudgetActions(context: context)
        let calm = try #require(actions.model?.groups.flatMap(\.rows).first { !$0.isPullable })
        actions.togglePull(calm)
        #expect(ViewsState.of(context).pullOpenKey == nil)
    }
}

@MainActor
@Suite struct WrappedViewTests {
    @Test func keysClicksAndSwipesMoveTheDeck() async throws {
        let (context, _) = try await viewsContext(on: .wrapped)
        let actions = WrappedActions(context: context)
        let state = ViewsState.of(context)
        let count = actions.model.count
        #expect(count >= 5)

        actions.handle(.right)
        actions.handle(.space)
        #expect(state.wrappedIndex == 2)
        #expect(state.wrappedDirection == 1)
        actions.handle(.left)
        #expect(state.wrappedIndex == 1)
        #expect(state.wrappedDirection == -1)
        actions.handle(.end)
        #expect(state.wrappedIndex == count - 1)
        actions.handle(.right)
        #expect(state.wrappedIndex == count - 1)
        actions.handle(.home)
        #expect(state.wrappedIndex == 0)

        // A click on the right two thirds advances, on the left third goes back.
        actions.pointer(down: CGPoint(x: 400, y: 300), up: CGPoint(x: 401, y: 300), stageWidth: 600)
        #expect(state.wrappedIndex == 1)
        actions.pointer(down: CGPoint(x: 100, y: 300), up: CGPoint(x: 100, y: 301), stageWidth: 600)
        #expect(state.wrappedIndex == 0)
        // A drag to the left is "next"; a short drag is nothing.
        actions.pointer(down: CGPoint(x: 400, y: 300), up: CGPoint(x: 300, y: 310), stageWidth: 600)
        #expect(state.wrappedIndex == 1)
        actions.pointer(down: CGPoint(x: 400, y: 300), up: CGPoint(x: 380, y: 300), stageWidth: 600)
        #expect(state.wrappedIndex == 1)

        actions.handle(.escape)
        #expect(context.router.destination == .timeline)
    }

    @Test func autoplayStepsThroughAndStopsAtTheEnd() async throws {
        let (context, _) = try await viewsContext(on: .wrapped)
        let actions = WrappedActions(context: context)
        let state = ViewsState.of(context)
        let count = actions.model.count

        actions.advanceAutoplay(by: 10)
        #expect(state.wrappedIndex == 0, "nothing auto-advances until asked")

        actions.toggleAutoplay()
        actions.advanceAutoplay(by: WrappedActions.autoplaySeconds / 2)
        #expect(state.wrappedIndex == 0)
        #expect(abs(state.wrappedAutoplayProgress - 0.5) < 0.001)
        actions.advanceAutoplay(by: WrappedActions.autoplaySeconds / 2)
        #expect(state.wrappedIndex == 1)
        #expect(state.wrappedAutoplayProgress == 0)

        // The share panel holds the card.
        actions.presentShare()
        actions.advanceAutoplay(by: 100)
        #expect(state.wrappedIndex == 1)
        actions.dismissShare()

        for _ in 0..<(count * 2) { actions.advanceAutoplay(by: WrappedActions.autoplaySeconds) }
        #expect(state.wrappedIndex == count - 1)
        #expect(!state.wrappedAutoplay)

        // Play on the last card starts over.
        actions.toggleAutoplay()
        #expect(state.wrappedIndex == 0)
        #expect(state.wrappedAutoplay)
    }

    @Test func aNewYearStartsOnTheFirstCard() async throws {
        let (context, transport) = try await viewsContext(on: .wrapped)
        let actions = WrappedActions(context: context)
        actions.handle(.end)
        actions.showYear(2019)
        #expect(ViewsState.of(context).wrappedIndex == 0)
        // The store refetches by itself once started; a test's store is not.
        await context.store.refetch()
        #expect(context.store.wrapped.value?.year == 2019)
        #expect(await transport.count("GET /api/wrapped?year=2019") >= 1)
        #expect(actions.model.count == 2)
    }

    @Test func theShareImageIsA1080By1920PNGPerCard() async throws {
        let (context, _) = try await viewsContext(on: .wrapped)
        let actions = WrappedActions(context: context)
        let directory = FileManager.default.temporaryDirectory.appending(path: "calendrome-share-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        // Keep the PNGs when asked, to look at them.
        let keep = ProcessInfo.processInfo.environment["CALENDROME_SHARE_OUT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let keep { try FileManager.default.createDirectory(at: keep, withIntermediateDirectories: true) }

        for (index, card) in actions.model.cards.enumerated() {
            ViewsState.of(context).wrappedIndex = index
            let spec = try #require(actions.shareSpec)
            #expect(spec.kicker == card.copy.kicker)
            for theme in [Theme.light, Theme.dark] {
                let image = try #require(actions.renderShare(theme: theme))
                let rep = try #require(NSBitmapImageRep(data: image.png))
                #expect(rep.pixelsWide == 1080)
                #expect(rep.pixelsHigh == 1920)
                #expect(image.filename == spec.filename)
                if let keep { try image.write(to: keep.appending(path: "\(theme.scheme.rawValue)-\(image.filename)")) }
            }
        }

        // Save writes the file and says so; Copy puts a PNG on the pasteboard given.
        ViewsState.of(context).wrappedIndex = 1
        let target = directory.appending(path: "card.png")
        actions.saveShare(theme: .light, to: target)
        let saved = try Data(contentsOf: target)
        #expect(saved.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        #expect(context.toasts.toasts.last?.message == Copy.WrappedNative.saved("card.png"))

        let pasteboard = NSPasteboard(name: NSPasteboard.Name("calendrome-test-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        actions.copyShare(theme: .dark, to: pasteboard)
        #expect(pasteboard.data(forType: .png)?.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true)
        #expect(!ViewsState.of(context).shareBusy)
    }

    @Test func theShareImageBlursNumbersAndFollowsTheTheme() async throws {
        let (context, _) = try await viewsContext(on: .wrapped)
        let actions = WrappedActions(context: context)
        let light = try #require(actions.renderShare(theme: .light))
        let dark = try #require(actions.renderShare(theme: .dark))
        #expect(light.png != dark.png)
        func corner(_ data: Data) throws -> CGFloat {
            let rep = try #require(NSBitmapImageRep(data: data))
            return try #require(rep.colorAt(x: 1070, y: 1900)?.usingColorSpace(.deviceRGB)).brightnessComponent
        }
        #expect(try corner(light.png) > 0.7)
        #expect(try corner(dark.png) < 0.3)
    }
}

@MainActor
@Suite struct ViewsFeatureTests {
    @Test func theViewsRegisterTheirCommands() async throws {
        let (context, _) = try await viewsContext(on: .timeline)
        let ids = Set(context.commands.commands.map(\.id))
        for id in [
            "budget.moves", "budget.cover", "budget.assign",
            "wrapped.next", "wrapped.previous", "wrapped.first", "wrapped.last", "wrapped.autoplay",
            "wrapped.share", "wrapped.previousYear", "wrapped.nextYear",
            "insights.section.goals", "insights.section.lookahead",
        ] {
            #expect(ids.contains(id), "missing \(id)")
        }
        // Route commands are off elsewhere, so the palette hides them.
        #expect(!context.commands.perform("budget.moves"))
        #expect(!context.commands.perform("wrapped.next"))
        #expect(!context.commands.search("recent moves").contains { $0.id == "budget.moves" })
    }

    @Test func theBudgetCommandsDriveTheView() async throws {
        let (context, _) = try await viewsContext(on: .budget)
        let state = ViewsState.of(context)
        #expect(context.commands.perform("budget.moves"))
        #expect(state.movesOpen)
        #expect(context.commands.perform("budget.cover"))
        #expect(state.pullOpenKey == BudgetActions(context: context).firstPullable?.id)
        #expect(context.commands.perform("budget.assign"))
        #expect(state.editingKey != nil)
        #expect(state.pullOpenKey == nil)
    }

    @Test func theWrappedAndInsightsCommandsDriveTheirViews() async throws {
        let (context, _) = try await viewsContext(on: .wrapped)
        let state = ViewsState.of(context)
        #expect(!context.commands.perform("wrapped.previous"))
        #expect(context.commands.perform("wrapped.next"))
        #expect(state.wrappedIndex == 1)
        #expect(context.commands.perform("wrapped.last"))
        #expect(!context.commands.perform("wrapped.next"))
        #expect(context.commands.perform("wrapped.share"))
        #expect(state.sharePresented)
        #expect(context.commands.perform("wrapped.autoplay"))
        #expect(state.wrappedAutoplay)

        #expect(context.commands.perform("insights.section.goals"))
        #expect(context.router.destination == .insights)
        #expect(state.scrollTarget == InsightsSection.goals.rawValue)
    }

    @Test func everyViewsSnapshotRenders() async throws {
        var request = SnapshotRequest()
        request.scale = 1
        request.settle = 0.1
        let names = ViewsFeature.snapshots.map(\.name)
        #expect(Set(names).count == names.count)
        for required in ["compact", "budget", "budget/all", "budget/pull-menu", "insights", "insights/hover", "wrapped", "wrapped/share", "wrapped/archetype"] {
            #expect(names.contains(required), "missing \(required)")
        }
        for entry in ViewsFeature.snapshots {
            var sized = request
            sized.size = CGSize(width: min(entry.size.width, 700), height: min(entry.size.height, 700))
            let data = try await SnapshotRunner.render(entry, sized)
            #expect(data.count > 2000, "\(entry.name) rendered nothing")
        }
    }
}

/// Opt-in: the Budget view's writes against a sandbox server. Never 3737.
enum ViewsLive {
    static let env = ProcessInfo.processInfo.environment
    static let url: URL? = env["CALENDROME_LIVE_URL"].flatMap(URL.init(string:))
    static let enabled = url != nil && env["CALENDROME_LIVE_SUITE"] == "views"
}

@MainActor
@Suite(.enabled(if: ViewsLive.enabled)) struct ViewsLiveTests {
    private func liveContext() throws -> AppContext {
        let url = try #require(ViewsLive.url)
        let port = try #require(url.port)
        try #require(port != CalendromeAPI.defaultPort, "3737 is the real server")
        var options = LaunchOptions(environment: ["CALENDROME_GUI_PORT": String(port)])
        options.skipOnboarding = true
        options.week = ViewsLive.env["CALENDROME_LIVE_WEEK"] ?? "2026-10-12"
        let context = AppContext(
            options: options, prefs: .ephemeral(), clockSource: .fixed(AppContext.demoNow),
            zone: AppContext.demoZone, monitorsEscape: false
        )
        context.store.categoryView = .all
        context.router.go(.budget)
        return context
    }

    private func row(_ actions: BudgetActions, _ id: String) -> BudgetRowModel? {
        actions.model?.groups.flatMap(\.rows).first { $0.id == id }
    }

    @Test func assignAndPullReachTheServerAndComeBack() async throws {
        let context = try liveContext()
        await context.store.refetch()
        let actions = BudgetActions(context: context)
        let target = try #require(actions.firstPullable, "the demo week has an overspent envelope")
        let donor = try #require(target.sources.first)
        let donorBefore = try #require(row(actions, donor.id))
        let assignedBefore = try #require(target.row.assigned)
        let movesBefore = actions.model?.moves.count ?? 0

        // Pull: cover the overage from the first donor.
        await actions.cover(target, from: donor)
        #expect(context.toasts.toasts.last?.hasUndo == true)
        let afterPull = try #require(row(actions, target.id))
        #expect(afterPull.row.assigned == assignedBefore + donor.minutes)
        #expect(row(actions, donor.id)?.row.assigned == (donorBefore.row.assigned ?? 0) - donor.minutes)
        #expect(actions.model?.moves.count == movesBefore + 1)

        // Undo the recorded move from Recent Moves: back where it started.
        let model = try #require(actions.model)
        let move = try #require(model.moves.first { $0.move.minutes == donor.minutes && $0.note != nil })
        await actions.undo(move, in: model)
        #expect(row(actions, target.id)?.row.assigned == assignedBefore)

        // Assign: a new number on the donor, then the old one again.
        let fresh = try #require(row(actions, donor.id))
        let original = fresh.assignInitial
        actions.beginAssign(fresh)
        await actions.commitAssign(fresh, text: "3.25")
        #expect(row(actions, donor.id)?.row.assigned == 195)
        #expect(row(actions, donor.id)?.assigned == "3.3h" || row(actions, donor.id)?.assigned == "3.25h")
        let changed = try #require(row(actions, donor.id))
        actions.beginAssign(changed)
        await actions.commitAssign(changed, text: original)
        #expect(row(actions, donor.id)?.row.assigned == donorBefore.row.assigned)

        // Soft caps warn, never block: assigning below the activity is accepted.
        let over = try #require(row(actions, target.id))
        actions.beginAssign(over)
        await actions.commitAssign(over, text: "1")
        #expect(context.toasts.toasts.last?.kind == .info)
        #expect(row(actions, target.id)?.funding == .overspent)
        let restored = try #require(row(actions, target.id))
        actions.beginAssign(restored)
        await actions.commitAssign(restored, text: JSNumber.trimmed(Double(assignedBefore) / 60, 2))
        #expect(row(actions, target.id)?.row.assigned == assignedBefore)
    }
}
