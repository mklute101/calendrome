// Regression tests for the review findings in the panels, the place
// picker and the server supervisor.

import Foundation
import Testing
import CalendromeKit
@testable import CalendromeUI

@MainActor
@Suite struct ReviewPanelsTests {
    func loaded() async throws -> (AppContext, PanelsState) {
        let context = try AppContext.fixtures()
        context.store.categoryView = .all
        await context.store.refetch()
        return (context, PanelsState.of(context))
    }

    // MARK: Rail editors never outlive their row

    @Test func anOpenCoverListDoesNotHoldThePollAfterLeavingTheWeek() async throws {
        let (context, state) = try await loaded()
        let over = try #require(context.store.week.value?.envelopes.first { $0.funding == .overspent })
        state.toggleCover(over)
        #expect(context.store.isPollingPaused)
        context.router.go(.tasks)
        #expect(state.coverKey == nil)
        #expect(!context.store.isPollingPaused)
    }

    @Test func anOpenCoverListDoesNotHoldThePollWhenItsRowIsFilteredAway() async throws {
        let (context, state) = try await loaded()
        let rows = context.store.week.value?.envelopes ?? []
        func shown() -> Set<String> { Set(state.railModel()?.groups.flatMap(\.rows).map(\.id) ?? []) }
        let all = shown()
        context.store.categoryView = .work
        let work = shown()
        context.store.categoryView = .all
        let row = try #require(rows.first { all.contains(Envelopes.key($0)) && !work.contains(Envelopes.key($0)) })
        state.toggleCover(row)
        context.store.categoryView = .work
        #expect(!context.store.isPollingPaused)
    }

    @Test func collapsingTheRailOrChangingTheWeekClosesTheAssignField() async throws {
        let (context, state) = try await loaded()
        let row = try #require(context.store.week.value?.envelopes.first { ($0.assigned ?? 0) > 0 })
        state.beginAssign(row)
        context.store.railCollapsed = true
        #expect(state.assignKey == nil && !context.store.isPollingPaused)

        state.beginAssign(row)
        #expect(state.assignKey != nil)
        context.store.showNextWeek()
        #expect(state.assignKey == nil && !context.store.isPollingPaused)

        // The same row still on screen keeps its editor.
        context.store.showToday()
        await context.store.refetch()
        state.beginAssign(row)
        state.reconcileEditors()
        #expect(state.assignKey == Envelopes.key(row))
        state.closeEditors()
        #expect(!context.store.isPollingPaused)
    }

    // MARK: Rail assign: blur and the week

    @Test func anUntouchedAssignFieldPostsNothingOnBlur() async throws {
        let (context, state) = try await loaded()
        let uncapped = try #require(context.store.week.value?.envelopes.first { $0.assigned == nil })
        state.beginAssign(uncapped)
        #expect(state.assignText == "0")
        await state.blurAssign(uncapped)
        #expect(state.assignKey == nil)
        #expect(context.toasts.toasts.isEmpty)   // nothing ran: no "Assigned 0h" toast
        #expect(context.store.week.value?.envelopes.first { Envelopes.key($0) == Envelopes.key(uncapped) }?.assigned == nil)

        // A changed value still commits on blur.
        state.beginAssign(uncapped)
        state.assignText = "2"
        await state.blurAssign(uncapped)
        #expect(context.toasts.toasts.last?.message == Copy.Toast.assigned(Format.hours(120), to: uncapped.title))
    }

    @Test func anAssignGoesToTheWeekItsEditorOpenedOn() async throws {
        let (context, state) = try await loaded()
        let row = try #require(context.store.week.value?.envelopes.first { ($0.assigned ?? 0) > 0 })
        // The explicit week wins over the selected one, and the overlay
        // is not painted onto another week's rows.
        context.store.showNextWeek()
        await context.store.refetch()
        await state.assign(row, minutes: 600, week: "2026-10-12")
        #expect(context.store.weekStart == "2026-10-19")
        let mutation = BudgetFlows.assign(row, minutes: 600, week: "2026-10-12")
        guard case .assignEnvelope(_, _, let week, _) = mutation.call else {
            Issue.record("assign is an assignEnvelope call")
            return
        }
        #expect(week == "2026-10-12")
    }

    // MARK: Decimal comma

    @Test func aDecimalCommaIsReadAsADecimal() {
        #expect(AssignInput.parse("7,5") == .commit(minutes: 450))
        #expect(AssignInput.parse(" 0,25 ") == .commit(minutes: 15))
        #expect(AssignInput.parse("7.5") == .commit(minutes: 450))
        #expect(AssignInput.parse("") == .commit(minutes: 0))
        // Still JS `Number()` everywhere else.
        #expect(AssignInput.parse("1,234.5") == .cancel)
        #expect(AssignInput.parse("1,2,3") == .cancel)
        #expect(AssignInput.parse("1.5h") == .cancel)
        #expect(AssignInput.parse("-1") == .cancel)
        #expect(AssignInput.rejection("1.5h") != nil)
        #expect(AssignInput.rejection("-1") == nil)
        #expect(AssignInput.rejection("7,5") == nil)
    }

    // MARK: Place picker

    @Test func thePickerClosesWhenTheWeekOrRouteChanges() async throws {
        let (context, _) = try await loaded()
        let slot = try #require(PlaceSlot(day: "2026-10-14", startMinutes: 16 * 60, zone: context.store.zone))
        let anchor = TimelinePickerAnchor(dayIndex: 2, startMinutes: 16 * 60, point: .zero, slot: slot)
        context.picker.open(anchor, at: .zero)
        context.store.showNextWeek()
        #expect(!context.picker.isOpen)

        context.store.showToday()
        context.picker.open(anchor, at: .zero)
        context.router.go(.insights)
        #expect(!context.picker.isOpen)

        context.router.go(.timeline)
        context.picker.open(anchor, at: .zero)
        context.router.go(.compact)
        #expect(!context.picker.isOpen)

        // The rail collapsing is not a reason to close it.
        context.router.go(.timeline)
        context.picker.open(anchor, at: .zero)
        context.store.railCollapsed.toggle()
        #expect(context.picker.isOpen)
    }

    @Test func aPickNeverLandsInAWeekThatIsNotOnScreen() async throws {
        let (context, _) = try await loaded()
        let slot = try #require(PlaceSlot(day: "2026-10-14", startMinutes: 16 * 60, zone: context.store.zone))
        let anchor = TimelinePickerAnchor(dayIndex: 2, startMinutes: 16 * 60, point: .zero, slot: slot)
        let task = try #require(context.store.tasks.value?.first)
        let days = try #require(context.store.dayBuckets)
        #expect(TimelinePlanner.pick(.task(task), at: anchor, days: days, zone: context.store.zone) != nil)
        let next = WeekDays.buildDays(try #require(context.store.week.value), weekStart: "2026-10-19", zone: context.store.zone)
        #expect(TimelinePlanner.pick(.task(task), at: anchor, days: next, zone: context.store.zone) == nil)
    }
}

@MainActor
@Suite struct ReviewDeepLinkTests {
    /// A link can arrive from anywhere: it navigates, and nothing else.
    @Test func aLinkRunsNavigationCommandsOnly() async throws {
        let context = try AppContext.fixtures()
        await context.store.refetch()
        #expect(context.store.categoryView == .work)
        let terminals = context.terminal.sessions.count
        let refused = [
            "view.category.all", "week.lock", "week.mode.light", "block.confirm", "block.complete", "block.skip",
            "tasks.complete", "tasks.unplace", "timeline.primary", "timeline.remove", "terminal.newShell",
            "terminal.new", "terminal.continue", "terminal.planWeek", "terminal.today", "terminal.onboard",
            "view.terminal", "view.palette",
        ]
        for id in refused {
            #expect(!context.router.open(URL(string: "calendrome://command/\(id)")!), "\(id)")
        }
        #expect(context.store.categoryView == .work)
        #expect(context.prefs.categoryView == .work)
        #expect(context.terminal.sessions.count == terminals)
        #expect(context.toasts.toasts.isEmpty)
        #expect(!context.layout.terminalVisible)
        // Every registered command is either navigation or refused.
        for command in context.commands.commands where DeepLink.allowsCommand(command.id) {
            #expect(command.id.hasPrefix("go.") || command.id.hasPrefix("week."), "\(command.id)")
        }
        #expect(context.router.open(URL(string: "calendrome://command/go.budget")!))
        #expect(context.router.destination == .budget)
        #expect(context.router.open(URL(string: "calendrome://command/week.next")!))
        #expect(context.store.weekStart == "2026-10-19")
    }
}

@Suite struct ReviewNarrowLayoutTests {
    /// A two-line title in a column under 80pt breaks inside a word; it
    /// becomes one line with an ellipsis, as the SPA's title is.
    @Test func aNarrowBlockKeepsItsTitleOnOneLine() {
        let content = TimelineBlockContent(height: 60, title: "Saturday farmers market with a long name")
        #expect(content.titleLines == 2)
        #expect(content.titleLines(forWidth: 60) == 1)
        #expect(content.titleLines(forWidth: TimelineBlockContent.narrowWidth) == 2)
        #expect(content.titleLines(forWidth: 140) == 2)
        let short = TimelineBlockContent(height: 60, title: "Deck")
        #expect(short.titleLines(forWidth: 60) == 1 && short.titleLines(forWidth: 140) == 1)
    }
}

@MainActor
@Suite struct ReviewOnboardingTests {
    private func context(onboarded: Bool) throws -> AppContext {
        var options = LaunchOptions(environment: [:])
        options.skipOnboarding = false
        let prefs = Prefs.ephemeral()
        prefs.onboarded = onboarded
        return AppContext(
            options: options, prefs: prefs, transport: try FixtureTransport(set: "demo"),
            clockSource: .fixed(AppContext.demoNow), zone: AppContext.demoZone, monitorsEscape: false
        )
    }

    /// Skip works from any step, and keeps the folder chosen on the way.
    @Test func leavingFromALaterStepKeepsWhatWasChosen() throws {
        let context = try context(onboarded: false)
        let model = ShellServices.of(context).onboarding
        model.begin()
        #expect(!model.isReplay)
        model.advance()
        model.advance()
        #expect(model.canGoBack)
        let folder = FileManager.default.temporaryDirectory
        model.claudeDirectory = folder
        model.skip()
        #expect(context.prefs.onboarded)
        #expect(!context.layout.onboardingPresented)
        #expect(context.endpoint.claudeDirectory == folder)
        #expect(context.terminalPane?.tabs.isEmpty == true)
    }

    @Test func aReplayIsGreetedAsAReturningUser() throws {
        let context = try context(onboarded: true)
        let model = ShellServices.of(context).onboarding
        model.begin()
        #expect(model.isReplay)
        #expect(model.step == .welcome)
    }

    /// The empty-setup copy no longer says there are no categories above
    /// a box that lists two.
    @Test func theEmptySetupCopyDoesNotDenyTheSeededCategories() {
        #expect(!ShellCopy.Onboarding.setupWhyEmpty.contains("No categories"))
        #expect(ShellCopy.Onboarding.setupWhyEmpty.hasPrefix("No projects yet."))
    }
}

@MainActor
@Suite struct ReviewEmptyWeekTests {
    @Test func onlyAWeekWithNothingOnTheGridShowsTheHint() async throws {
        let context = try AppContext.fixtures()
        context.store.categoryView = .all
        await context.store.refetch()
        #expect(context.store.timelineModel()?.isEmptyWeek == false)
        let empty = try AppContext.fixtures(set: "empty")
        await empty.store.refetch()
        #expect(empty.store.timelineModel()?.isEmptyWeek == true)
    }
}
