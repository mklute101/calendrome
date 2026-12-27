// The Shell's pure logic: the notification planner and its diff, hotkey
// parsing, palette ranking, slot suggestions, the menu bar model and the
// onboarding flow.

import Foundation
import Testing
@testable import CalendromeKit
@testable import CalendromeUI

@MainActor
@Suite struct ShellLogicTests {
    static let zone = AppContext.demoZone
    static let base = AppContext.demoNow // Fri 2026-10-16 08:45 New York

    static func block(
        _ id: String, _ kind: NowPlaying.Block.Kind = .placement, start: Double, minutes: Double = 60,
        title: String = "Deep work", confirmed: Bool = false
    ) -> NowPlaying.Block {
        NowPlaying.Block(
            id: id, kind: kind, title: title, projectID: "ACME", color: "#336699",
            start: base.addingTimeInterval(start * 60), end: base.addingTimeInterval((start + minutes) * 60),
            isConfirmed: confirmed
        )
    }

    static func playing(current: NowPlaying.Block?, next: NowPlaying.Block?, upcoming: [NowPlaying.Block]) -> NowPlaying {
        var playing = NowPlaying(week: nil, meta: ProjectMeta(), now: base, zone: zone)
        playing.current = current
        playing.next = next
        playing.upcoming = upcoming
        return playing
    }

    func plan(_ blocks: [NowPlaying.Block], _ change: (inout NotificationSettings) -> Void = { _ in }) -> [PlannedNotification] {
        var settings = NotificationSettings()
        change(&settings)
        return NotificationPlanner.plan(blocks: blocks, now: Self.base, settings: settings, zone: Self.zone)
    }

    // MARK: Notification planner

    @Test func aBlockGetsAStartAndAnEnd() {
        let planned = plan([Self.block("placement-1", start: 30)])
        #expect(planned.map(\.id) == ["calendrome.start.placement-1", "calendrome.end.placement-1"])
        #expect(planned[0].fireDate == Self.base.addingTimeInterval(30 * 60))
        #expect(planned[0].title == "Deep work")
        #expect(planned[0].body == "Starts now · 9:15 AM – 10:15 AM · 1h")
        #expect(planned[0].category == .placementStart)
        #expect(planned[1].fireDate == Self.base.addingTimeInterval(90 * 60))
        #expect(planned[1].category == .placementEnd)
        #expect(planned[1].category.actions == [.confirm, .skip, .snooze, .open])
    }

    @Test func theLeadTimeMovesTheStartOnly() {
        let planned = plan([Self.block("placement-1", start: 30)]) { $0.leadMinutes = 10 }
        #expect(planned[0].fireDate == Self.base.addingTimeInterval(20 * 60))
        #expect(planned[0].body.hasPrefix("Starts in 10 min"))
        #expect(planned[1].fireDate == Self.base.addingTimeInterval(90 * 60))
        // A lead that reaches into the past drops the start, not the end.
        let late = plan([Self.block("placement-1", start: 5)]) { $0.leadMinutes = 10 }
        #expect(late.map(\.id) == ["calendrome.end.placement-1"])
    }

    @Test func whatIsOverOrAnsweredIsNotAnnounced() {
        #expect(plan([Self.block("placement-1", start: -120)]).isEmpty)
        // Running now: only the end is still ahead.
        #expect(plan([Self.block("placement-2", start: -20)]).map(\.id) == ["calendrome.end.placement-2"])
        // Confirmed: nothing to ask at the end.
        #expect(plan([Self.block("placement-3", start: 30, confirmed: true)]).map(\.id) == ["calendrome.start.placement-3"])
    }

    @Test func meetingsAreQuietUnlessAskedFor() {
        let blocks = [Self.block("meeting-a", .meeting, start: 30), Self.block("habit-4", .habit, start: 60)]
        #expect(plan(blocks).map(\.id) == ["calendrome.start.habit-4", "calendrome.end.habit-4"])
        let loud = plan(blocks) { $0.includeMeetings = true }
        // A meeting starts; it never asks "did it happen?".
        #expect(loud.map(\.id).contains("calendrome.start.meeting-a"))
        #expect(!loud.map(\.id).contains("calendrome.end.meeting-a"))
        #expect(loud.first { $0.blockID == "meeting-a" }?.category == .meeting)
        #expect(plan(blocks) { $0.includeHabits = false }.isEmpty)
        #expect(plan(blocks) { $0.enabled = false; $0.includeMeetings = true }.isEmpty)
        #expect(plan(blocks) { $0.atStart = false }.map(\.id) == ["calendrome.end.habit-4"])
        #expect(plan(blocks) { $0.atEnd = false }.map(\.id) == ["calendrome.start.habit-4"])
    }

    @Test func theNearestNotificationsWinTheLimit() {
        let blocks = (0..<40).map { Self.block("placement-\($0)", start: Double(30 + $0 * 90)) }
        let planned = NotificationPlanner.plan(blocks: blocks, now: Self.base, settings: NotificationSettings(), zone: Self.zone, limit: 5)
        #expect(planned.count == 5)
        #expect(planned.map(\.fireDate) == planned.map(\.fireDate).sorted())
        #expect(planned.last?.id == "calendrome.start.placement-2")
    }

    func pending(_ planned: [PlannedNotification]) -> [PendingNotification] {
        planned.map { PendingNotification(id: $0.id, signature: $0.signature) }
    }

    @Test func aMovedBlockIsRescheduledUnderTheSameID() {
        let before = plan([Self.block("placement-1", start: 30), Self.block("placement-2", start: 200)])
        // Nothing changed: nothing to do.
        #expect(NotificationPlanner.diff(desired: before, pending: pending(before)).isEmpty)

        let after = plan([Self.block("placement-1", start: 120), Self.block("placement-2", start: 200)])
        let diff = NotificationPlanner.diff(desired: after, pending: pending(before))
        // Re-adding under the same id replaces the old time: no stale fire.
        #expect(diff.add.map(\.id) == ["calendrome.start.placement-1", "calendrome.end.placement-1"])
        #expect(diff.add.first?.fireDate == Self.base.addingTimeInterval(120 * 60))
        #expect(diff.remove.isEmpty)
    }

    @Test func aRemovedBlockIsCancelledAndASnoozeIsLeftAlone() {
        let before = plan([Self.block("placement-1", start: 30), Self.block("placement-2", start: 200)])
        let snooze = PendingNotification(id: "calendrome.snooze.placement-9", signature: "x")
        let foreign = PendingNotification(id: "someone.else", signature: "y")
        let after = plan([Self.block("placement-2", start: 200)])
        let diff = NotificationPlanner.diff(desired: after, pending: pending(before) + [snooze, foreign])
        #expect(diff.add.isEmpty)
        #expect(diff.remove == ["calendrome.end.placement-1", "calendrome.start.placement-1"])
        // A retitled block is re-added.
        let renamed = plan([Self.block("placement-2", start: 200, title: "Review")])
        #expect(NotificationPlanner.diff(desired: renamed, pending: pending(after)).add.count == 2)
    }

    @Test func snoozeIsTheSameBannerTenMinutesOn() {
        let original = plan([Self.block("placement-1", start: 30)])[0]
        let snoozed = NotificationPlanner.snoozed(original, now: Self.base)
        #expect(snoozed.id == "calendrome.snooze.placement-1")
        #expect(snoozed.fireDate == Self.base.addingTimeInterval(600))
        #expect(snoozed.title == original.title)
        #expect(!PlannedNotification.isPlanned(snoozed.id))
        #expect(PlannedNotification.isPlanned(original.id))
    }

    @Test func aBannerButtonResolvesAgainstTheCurrentWeek() async throws {
        let context = try AppContext.fixtures()
        await context.store.load([.projects, .currentWeek])
        let week = try #require(context.store.todayWeek)
        let placement = try #require(week.placements.first { $0.status != .confirmed })
        let id = "placement-\(placement.timeEntryID)"
        #expect(NotificationResponder.effect(action: .confirm, blockID: id, week: week) == .run(TimelinePlanner.confirm(placement)))
        #expect(NotificationResponder.effect(action: .skip, blockID: id, week: week) == .run(TimelinePlanner.skip(placement)))
        #expect(NotificationResponder.effect(action: .snooze, blockID: id, week: week) == .snooze)
        #expect(NotificationResponder.effect(action: .open, blockID: id, week: week) == .open(week: week.start))
        #expect(NotificationResponder.effect(action: nil, blockID: id, week: week) == .open(week: week.start))
        // The block was deleted or moved to another week since.
        #expect(NotificationResponder.effect(action: .confirm, blockID: "placement-999999", week: week) == .stale)
        #expect(NotificationResponder.effect(action: .confirm, blockID: id, week: nil) == .stale)
    }

    @Test func theSchedulerKeepsPendingEqualToThePlan() async throws {
        let context = try AppContext.fixtures()
        await context.store.load([.projects, .currentWeek])
        let client = RecordingNotificationClient(state: .authorized)
        let scheduler = NotificationScheduler(context: context, client: client, isLive: false)
        await scheduler.sync()
        let first = await client.ids()
        #expect(!first.isEmpty)
        #expect(first == scheduler.desired().map(\.id).sorted())
        #expect(first.allSatisfy(PlannedNotification.isPlanned))
        // The work view never announces a personal block.
        let work = Set(first)
        context.store.categoryView = .all
        await scheduler.sync()
        let all = Set(await client.ids())
        #expect(all.isSuperset(of: work))
        #expect(all.count > work.count)
        context.store.categoryView = .work
        await scheduler.sync()
        #expect(Set(await client.ids()) == work)
        // Off: everything this app planned is cancelled.
        scheduler.settings.enabled = false
        await scheduler.sync()
        #expect(await client.ids().isEmpty)
        #expect(NotificationSettings(prefs: context.prefs).enabled == false)
    }

    @Test func nothingIsScheduledWithoutPermission() async throws {
        let context = try AppContext.fixtures()
        await context.store.load([.projects, .currentWeek])
        let client = RecordingNotificationClient(state: .notDetermined)
        let scheduler = NotificationScheduler(context: context, client: client, isLive: false)
        await scheduler.sync()
        #expect(await client.ids().isEmpty)
        #expect(await scheduler.requestPermission())
        await scheduler.sync()
        #expect(await !client.ids().isEmpty)
        #expect(scheduler.authorization == .authorized)
    }

    @Test func aSnoozedBannerComesBackOnce() async throws {
        let context = try AppContext.fixtures()
        await context.store.load([.projects, .currentWeek])
        let client = RecordingNotificationClient(state: .authorized)
        let scheduler = NotificationScheduler(context: context, client: client, isLive: false)
        await scheduler.handle(
            actionID: NotificationAction.snooze.rawValue, blockID: "placement-1", title: "Deep work", body: "Starts now",
            categoryID: NotificationCategory.placementStart.rawValue
        )
        #expect(await client.ids() == ["calendrome.snooze.placement-1"])
        // A sync does not sweep it away.
        await scheduler.sync()
        #expect(await client.ids().contains("calendrome.snooze.placement-1"))
    }

    // MARK: Hotkeys

    @Test func combosParseAndPrint() throws {
        let combo = try #require(HotKeyCombo("ctrl+opt+space"))
        #expect(combo.keyCode == 49)
        #expect(combo.modifiers == [.control, .option])
        #expect(combo.display == "⌃⌥Space")
        #expect(combo.stored == "ctrl+opt+space")
        #expect(HotKeyCombo("Command + Shift + K")?.display == "⇧⌘K")
        #expect(HotKeyCombo("alt+meta+k") == HotKeyCombo("opt+cmd+k"))
        #expect(HotKeyCombo("⌃⌥k") == nil) // glyphs need separators
        #expect(HotKeyCombo("⌃+⌥+k")?.stored == "ctrl+opt+k")
        #expect(HotKeyCombo("f5")?.display == "F5")
        #expect(HotKeyCombo("cmd+enter")?.display == "⌘↩")
        for text in ["", "cmd", "cmd+", "cmd+k+j", "cmd+nope", "k+cmd", "ctrl++"] {
            #expect(HotKeyCombo(text) == nil, "\(text) should not parse")
        }
        // Every key the recorder can produce survives the round trip.
        for key in HotKeyCombo.keys {
            let combo = HotKeyCombo(keyCode: key.code, modifiers: [.command, .shift])
            #expect(HotKeyCombo(combo.stored) == combo)
        }
    }

    @Test func combosAreValidatedBeforeTheyAreRegistered() throws {
        #expect(HotKeyCombo("k")?.problem() == .needsModifier)
        #expect(HotKeyCombo("shift+k")?.problem() == .needsModifier)
        #expect(HotKeyCombo("f5")?.problem() == nil)
        #expect(HotKeyCombo("cmd+space")?.problem() == .reserved("Spotlight"))
        #expect(HotKeyCombo("cmd+q")?.problem() == .reserved("Quit"))
        let summon = try #require(HotKeyCombo("ctrl+opt+space"))
        #expect(summon.problem() == nil)
        #expect(summon.problem(conflictingWith: summon) == .duplicate)
        let all: UInt32 = 0x0100 | 0x0200 | 0x0800 | 0x1000
        #expect(HotKeyCombo("ctrl+opt+shift+cmd+k")?.carbonModifiers == all)
    }

    @Test func theCenterStoresCombosAndRefusesBadOnes() throws {
        let prefs = Prefs.ephemeral()
        let center = HotKeyCenter(prefs: prefs, registersGlobally: false)
        #expect(center.combos.isEmpty) // opt-in: nothing until recorded
        #expect(center.set(HotKeyCombo("ctrl+opt+space"), for: .summon) == nil)
        #expect(center.set(HotKeyCombo("ctrl+opt+space"), for: .palette) == .duplicate)
        #expect(center.set(HotKeyCombo("k"), for: .palette) == .needsModifier)
        #expect(center.combos[.palette] == nil)
        #expect(prefs.string(HotKeyAction.summon.prefsKey) == "ctrl+opt+space")
        // The next launch reads it back.
        #expect(HotKeyCenter(prefs: prefs, registersGlobally: false).combos[.summon]?.display == "⌃⌥Space")
        center.set(nil, for: .summon)
        #expect(prefs.string(HotKeyAction.summon.prefsKey) == nil)
    }

    @Test func aGlobalShortcutRegistersAndUnregisters() throws {
        // A combination nothing uses; gone again before the test returns.
        let center = HotKeyCenter(prefs: .ephemeral(), registersGlobally: true)
        let combo = try #require(HotKeyCombo("ctrl+opt+shift+cmd+f12"))
        #expect(center.set(combo, for: .summon) == nil)
        #expect(center.failed.isEmpty)
        center.stop()
    }

    // MARK: Palette

    @Test func rankingPrefersWholeWordsAndStarts() throws {
        let whole = try #require(PaletteRanker.score("pro", in: "Review the proofs"))
        let scattered = try #require(PaletteRanker.score("pro", in: "Place round two"))
        #expect(whole > scattered)
        let start = try #require(PaletteRanker.score("bud", in: "Budget"))
        let middle = try #require(PaletteRanker.score("bud", in: "Rosebud"))
        #expect(start > middle)
        #expect(PaletteRanker.score("xyz", in: "Budget") == nil)
        #expect(PaletteRanker.score("budgets!", in: "Budget") == nil)
        // Shorter wins a tie.
        #expect(try #require(PaletteRanker.score("task", in: "Tasks")) > (try #require(PaletteRanker.score("task", in: "Task Panel"))))
        // Every word must land somewhere; the subtitle counts for less.
        #expect(PaletteRanker.score(query: "plan claude", title: "Plan This Week with Claude", subtitle: nil) != nil)
        #expect(PaletteRanker.score(query: "plan zebra", title: "Plan This Week with Claude", subtitle: nil) == nil)
        let inTitle = try #require(PaletteRanker.score(query: "terminal", title: "Terminal", subtitle: nil))
        let inSubtitle = try #require(PaletteRanker.score(query: "terminal", title: "Plan the Week", subtitle: "Run it in the terminal pane"))
        #expect(inTitle > inSubtitle)
    }

    func palette(_ query: String, view: CategoryView = .work, stage: PaletteStage = .root, slots: [SlotSuggestion] = []) async throws -> PaletteModel {
        let context = try AppContext.fixtures()
        await context.store.load([.projects, .tasks])
        return PaletteModel(
            stage: stage, query: query,
            commands: context.commands.search("").map { PaletteCommand(id: $0.id, title: $0.title, subtitle: $0.subtitle, symbol: $0.symbol) },
            tasks: context.store.tasks.value ?? [], slots: slots,
            meta: context.store.meta, view: view, today: "2026-10-16", zone: Self.zone
        )
    }

    @Test func anEmptyQueryBrowsesTheCommands() async throws {
        let model = try await palette("")
        #expect(!model.items.isEmpty)
        #expect(model.items.allSatisfy { $0.section == .commands })
        #expect(model.items.contains { $0.id == "command-go.budget" })
        #expect(model.items.contains { $0.id == "command-help.onboarding" })
        #expect(model.emptyText == nil)
    }

    @Test func aCommandIsFoundByItsStart() async throws {
        let model = try await palette("budg")
        #expect(model.items.first?.id == "command-go.budget")
        #expect((try await palette("zzzzqq")).emptyText == ShellCopy.Palette.noMatches("zzzzqq"))
    }

    @Test func aTaskNamedOutrightOffersPlacingCompletingAndClaude() async throws {
        let context = try AppContext.fixtures()
        await context.store.load([.projects, .tasks])
        let task = try #require(TaskSorting.visibleTasks(context.store.tasks.value ?? [], meta: context.store.meta, view: .work)
            .first { $0.status != .complete && $0.status != .archived })
        let model = try await palette(task.title)
        let ids = model.items.map(\.id)
        let place = try #require(ids.firstIndex(of: "place-\(task.id)"))
        #expect(ids[place + 1] == "complete-\(task.id)")
        #expect(ids[place + 2] == "claude-\(task.id)")
        #expect(model.items[place].keepsOpen)
        #expect(!model.items[place + 1].keepsOpen)
        // Other matches offer placing only.
        #expect(ids.filter { $0.hasPrefix("complete-") }.count == 1)
    }

    @Test func aLeadingVerbListsThatVerb() async throws {
        let model = try await palette("complete")
        let completes = model.items.filter { $0.id.hasPrefix("complete-") }
        #expect(completes.count > 1)
        #expect(PaletteModel.verb(of: "done luxe")?.0 == .complete)
        #expect(PaletteModel.verb(of: "done luxe")?.rest == "luxe")
        #expect(PaletteModel.verb(of: "ask")?.0 == .claude)
        #expect(PaletteModel.verb(of: "p") == nil)
        #expect(PaletteModel.verb(of: "budget") == nil)
    }

    @Test func aTaskOutsideTheCategoryViewIsNeverListed() async throws {
        let context = try AppContext.fixtures()
        await context.store.load([.projects, .tasks])
        // The demo's tasks are all work: a view of another category must not name one.
        let task = try #require((context.store.tasks.value ?? []).first { $0.status != .complete && $0.status != .archived })
        let other = CategoryView(rawValue: "personal")
        #expect(!other.shows(projectID: task.projectID, meta: context.store.meta))
        #expect(!(try await palette(task.title, view: other)).items.contains { $0.section == .tasks })
        #expect((try await palette(task.title, view: .work)).items.contains { $0.id == "place-\(task.id)" })
        #expect((try await palette(task.title, view: .all)).items.contains { $0.id == "place-\(task.id)" })
    }

    @Test func aTypedDatePinsItsWeek() async throws {
        let model = try await palette("oct 27")
        #expect(model.items.first?.id == "week-2026-10-26")
        #expect(model.items.first?.action == .week("2026-10-26"))
        let far = try await palette("2027-03-03")
        #expect(far.items.first?.id == "week-2027-03-01")
        // "Next Week" is also a command; the week itself is on the list.
        #expect((try await palette("next week")).items.contains { $0.id == "week-2026-10-19" })
    }

    @Test func datesParseInTheFormsPeopleType() {
        let today = "2026-10-16"
        #expect(PaletteDates.parse("2026-11-02", today: today) == "2026-11-02")
        #expect(PaletteDates.parse("10/27", today: today) == "2026-10-27")
        #expect(PaletteDates.parse("oct 27", today: today) == "2026-10-27")
        #expect(PaletteDates.parse("27 October", today: today) == "2026-10-27")
        // No year: the nearest one.
        #expect(PaletteDates.parse("jan 5", today: today) == "2027-01-05")
        #expect(PaletteDates.parse("dec 20", today: "2026-01-10") == "2025-12-20")
        #expect(PaletteDates.parse("13/40", today: today) == nil)
        #expect(PaletteDates.parse("budget", today: today) == nil)
        #expect(PaletteDates.relativeLabel(week: "2026-10-26", currentMonday: "2026-10-12") == "In 2 weeks")
        #expect(PaletteDates.relativeLabel(week: "2026-10-05", currentMonday: "2026-10-12") == "Last week")
    }

    @Test func theHighlightWraps() {
        #expect(PaletteModel.step(0, by: -1, count: 5) == 4)
        #expect(PaletteModel.step(4, by: 1, count: 5) == 0)
        #expect(PaletteModel.step(2, by: 1, count: 0) == 0)
    }

    // MARK: Slots

    @Test func gapsAreTheFirstFitBetweenBusyStretches() {
        // 9:00-17:00 with 10:00-11:30 and 13:00-15:30 taken, 60 minutes wanted.
        let taken = [600..<690, 780..<930]
        #expect(SlotSuggester.gaps(from: 540, to: 1020, taken: taken, length: 60) == [540, 690, 930])
        #expect(SlotSuggester.gaps(from: 540, to: 1020, taken: taken, length: 120) == [])
        #expect(SlotSuggester.gaps(from: 545, to: 1020, taken: [], length: 30) == [555])
        #expect(SlotSuggester.roundUp(541) == 555)
    }

    @Test func slotsAvoidWhatIsPlacedAndThePast() async throws {
        let context = try AppContext.fixtures()
        await context.store.load([.projects, .currentWeek])
        let week = try #require(context.store.todayWeek)
        let window = CategoryWindow(days: [1, 2, 3, 4, 5], start: "09:00", end: "18:00")
        let slots = SlotSuggester.suggest(durationMinutes: 60, week: week, window: window, now: Self.base, zone: Self.zone)
        #expect(!slots.isEmpty)
        #expect(slots.count <= SlotSuggester.maxSuggestions)
        let busy = SlotSuggester.busyIntervals(week, zone: Self.zone)
        for suggestion in slots {
            let start = try #require(Self.zone.date(suggestion.slot.startISO))
            #expect(start >= Self.base)
            let from = Self.zone.minutesOfDay(start)
            for interval in busy[suggestion.slot.day] ?? [] {
                #expect(!(interval.overlaps(from..<(from + 60))), "\(suggestion.title) overlaps \(interval)")
            }
        }
        // In-window slots come first, and a way out of the window is named as one.
        #expect(slots.first?.inWindow == true)
        #expect(slots.map(\.inWindow) == slots.map(\.inWindow).sorted { $0 && !$1 })
        #expect(slots.filter { !$0.inWindow }.allSatisfy { $0.detail.contains("outside") })
    }

    // MARK: Menu bar

    @Test func theMenuBarTitleIsShortAndCountsDown() {
        let long = Self.block("placement-1", start: -20, minutes: 45, title: "Quarterly planning workshop with the whole studio")
        let playing = Self.playing(current: long, next: nil, upcoming: [long])
        let model = MenuBarModel(playing: playing)
        #expect(model.label == "Quarterly planning work… · 25m left")
        #expect(model.current?.detail == "25m left")
        #expect(model.current?.time == "8:25 AM – 9:10 AM")
        #expect(model.focus?.id == "placement-1")
        #expect(MenuBarModel.shorten("Standup") == "Standup")
    }

    @Test func betweenBlocksTheNextOneLeads() {
        let next = Self.block("placement-2", start: 75, title: "Standup")
        let later = Self.block("habit-3", .habit, start: 300, title: "Spanish")
        let tomorrow = Self.block("placement-4", start: 60 * 26, title: "Tomorrow's thing")
        let playing = Self.playing(current: nil, next: next, upcoming: [next, later, tomorrow])
        let model = MenuBarModel(playing: playing)
        #expect(model.label == "Standup at 10:00 AM")
        #expect(model.current == nil)
        #expect(model.freeTitle == "Free until 10:00 AM")
        #expect(model.next?.detail == "in 1h 15m")
        #expect(model.later.map(\.id) == ["habit-3"]) // today only
        #expect(model.focus?.id == "placement-2")
        // Nothing today: the icon alone, and no block to act on.
        let empty = MenuBarModel(playing: Self.playing(current: nil, next: tomorrow, upcoming: [tomorrow]))
        #expect(empty.label == nil)
        #expect(empty.focus == nil)
        #expect(empty.freeTitle == ShellCopy.MenuBar.free)
    }

    @Test func theWorkViewKeepsPersonalBlocksOutOfTheMenuBar() async throws {
        let context = try AppContext.fixtures(now: ShellFeature.midBlock)
        await context.store.load([.projects, .currentWeek])
        let meta = context.store.meta
        let week = try #require(context.store.todayWeek)
        func titles(_ view: CategoryView) -> Set<String> {
            context.store.categoryView = view
            let model = MenuBarModel(playing: context.store.nowPlaying)
            return Set(([model.current, model.next].compactMap { $0 } + model.later).map(\.id))
        }
        let personal = Set(NowPlaying.blocks(in: week, meta: meta, view: .all, zone: Self.zone)
            .filter { block in block.projectID.map { !CategoryView.work.shows(projectID: $0, meta: meta) } ?? false }
            .map(\.id))
        #expect(!personal.isEmpty)
        #expect(titles(.work).isDisjoint(with: personal))
    }

    @Test func quickActionsMatchWhatTheBlockCanStillDo() async throws {
        let context = try AppContext.fixtures()
        await context.store.load([.projects, .currentWeek, .tasks])
        let week = try #require(context.store.todayWeek)
        let blocks = NowPlaying.blocks(in: week, meta: context.store.meta, view: .all, zone: Self.zone)
        let open = try #require(blocks.first { $0.kind == .placement && !$0.isConfirmed })
        let kinds = ShellBlockActions.actions(for: open, week: week, tasks: context.store.tasks.value, now: Self.base, zone: Self.zone).map(\.kind)
        #expect(kinds.contains(.confirm))
        #expect(kinds.contains(.skip))
        if let confirmed = blocks.first(where: { $0.kind == .placement && $0.isConfirmed }) {
            let kinds = ShellBlockActions.actions(for: confirmed, week: week, tasks: context.store.tasks.value, now: Self.base, zone: Self.zone).map(\.kind)
            #expect(!kinds.contains(.confirm))
            #expect(!kinds.contains(.skip))
        }
        if let meeting = blocks.first(where: { $0.kind == .meeting }) {
            #expect(ShellBlockActions.actions(for: meeting, week: week, tasks: nil, now: Self.base, zone: Self.zone).isEmpty)
        }
        #expect(ShellBlockActions.id("placement-12", prefix: "placement-") == 12)
        #expect(ShellBlockActions.id("habit-12", prefix: "placement-") == nil)
    }

    // MARK: Onboarding

    @Test func onboardingSkipsWhatIsAlreadyTrue() {
        #expect(OnboardingFlow.steps(serverReady: false, notifications: .notDetermined, databaseNeeded: true) == OnboardingStep.allCases)
        #expect(OnboardingFlow.steps(serverReady: true, notifications: .notDetermined) == [.welcome, .setup, .notifications, .claude, .handoff])
        #expect(OnboardingFlow.steps(serverReady: true, notifications: .authorized) == [.welcome, .setup, .claude, .handoff])
        // Denied is asked about again: the step explains where to turn it on.
        #expect(OnboardingFlow.steps(serverReady: true, notifications: .denied).contains(.notifications))
        let steps = OnboardingFlow.steps(serverReady: true, notifications: .authorized)
        #expect(OnboardingFlow.step(after: .welcome, in: steps) == .setup)
        #expect(OnboardingFlow.step(after: .handoff, in: steps) == nil)
        #expect(OnboardingFlow.step(before: .claude, in: steps) == .setup)
        #expect(OnboardingFlow.step(before: .welcome, in: steps) == nil)
    }

    @Test func theSummaryIsReadFromTheAPI() async throws {
        let context = try AppContext.fixtures()
        let model = ShellServices.of(context).onboarding
        #expect(model.summary == nil)
        await context.store.load([.projects, .categories, .envelopes])
        let summary = try #require(model.summary)
        #expect(!summary.isEmpty)
        #expect(summary.categories.map(\.id).contains("work"))
        #expect(summary.projects.count == min(OnboardingSummary.maxProjects, (context.store.projects.value ?? []).filter { $0.active != 0 }.count))
        #expect(summary.envelopeLine.contains("habit"))

        let empty = try AppContext.fixtures(set: "empty")
        await empty.store.load([.projects, .categories, .envelopes])
        let blank = try #require(ShellServices.of(empty).onboarding.summary)
        #expect(blank.isEmpty)
        #expect(blank.projects.isEmpty)
        #expect(blank.envelopeLine == "None yet")
    }

    @Test func windowsReadLikeSentences() {
        #expect(OnboardingSummary.daysLine([1, 2, 3, 4, 5]) == "Weekdays")
        #expect(OnboardingSummary.daysLine([0, 6]) == "Weekends")
        #expect(OnboardingSummary.daysLine([0, 1, 2, 3, 4, 5, 6]) == "Every day")
        #expect(OnboardingSummary.daysLine([0, 2, 4]) == "Tue Thu Sun")
        #expect(OnboardingSummary.windowLine(nil) == ShellCopy.Onboarding.windowNone)
        #expect(OnboardingSummary.windowLine(CategoryWindow(days: [1, 2, 3, 4, 5], start: "09:00", end: "17:00")) == "Weekdays, 09:00 to 17:00")
        #expect(ShellCopy.Onboarding.envelopeSummary(projects: 1, goals: 2, habits: 0) == "1 project cap, 2 goals")
    }

    @Test func onboardingWalksForwardAndHandsOffToClaude() async throws {
        var options = LaunchOptions(environment: [:])
        options.skipOnboarding = false
        let context = AppContext(
            options: options, prefs: .ephemeral(), transport: try FixtureTransport(set: "demo"),
            clockSource: .fixed(Self.base), zone: Self.zone, monitorsEscape: false
        )
        #expect(context.layout.onboardingPresented)
        let services = ShellServices.of(context)
        let model = services.onboarding
        services.supervisor.preview(.attached(db: "/tmp/demo.db"))
        model.begin()
        await eventually { model.claude != .looking }
        #expect(model.step == .welcome)
        model.advance()
        // The server answers: its step is skipped. Permission is not decided: asked.
        #expect(model.steps == [.welcome, .setup, .notifications, .claude, .handoff])
        #expect(model.step == .setup)
        model.back()
        #expect(model.step == .welcome)
        #expect(model.movedBack)
        model.advance()
        model.advance()
        #expect(model.step == .notifications)
        model.requestNotifications()
        await eventually { model.step == .claude }
        #expect(model.notificationAnswer == true)
        #expect(services.notifications.authorization == .authorized)
        model.claudeDirectory = FileManager.default.temporaryDirectory
        model.advance()
        #expect(model.isLast)
        model.finish(.onboard)
        #expect(!context.layout.onboardingPresented)
        #expect(context.prefs.onboarded)
        #expect(context.endpoint.claudeDirectory == FileManager.default.temporaryDirectory)
        // The real bridge is installed; in-memory prefs spawn nothing.
        let pane = try #require(context.terminalPane)
        #expect(pane.tabs.map(\.launch.commandLine) == ["claude /calendrome:onboard"])
        #expect(pane.tabs.first?.launch.kind == .claude)
        #expect(context.layout.terminalVisible)
    }

    @Test func skippingSetupChangesNothingElse() throws {
        var options = LaunchOptions(environment: [:])
        options.skipOnboarding = false
        let context = AppContext(
            options: options, prefs: .ephemeral(), transport: try FixtureTransport(set: "demo"),
            clockSource: .fixed(Self.base), zone: Self.zone, monitorsEscape: false
        )
        let before = context.endpoint
        ShellServices.of(context).onboarding.skip()
        #expect(context.prefs.onboarded)
        #expect(!context.layout.onboardingPresented)
        #expect(context.endpoint == before)
        #expect(context.terminalPane?.tabs.isEmpty == true)
    }

    // MARK: Commands

    @Test func theShellRegistersItsCommands() throws {
        let context = try AppContext.fixtures()
        for id in ["help.docs", "help.onboarding", "help.report", "server.reconnect", "terminal.onboard", "block.confirm", "block.skip", "window.main", "app.settings", "link.copy"] {
            #expect(context.commands.command(id) != nil, "\(id) is missing")
        }
        #expect(context.supervisor is ServerSupervisor)
        context.commands.perform("help.onboarding")
        #expect(context.layout.onboardingPresented)
        context.commands.perform("terminal.onboard")
        #expect(context.terminalPane?.tabs.last?.launch.commandLine == "claude /calendrome:onboard")
    }

    @Test func theDockMenuNamesTheCurrentBlock() async throws {
        let context = try AppContext.fixtures(now: ShellFeature.midBlock)
        await context.store.load([.projects, .currentWeek])
        let menu = ShellFeature.dockMenu(for: context)
        let titles = menu.items.map(\.title)
        let current = try #require(context.store.nowPlaying.currentTitle)
        #expect(titles.first?.hasPrefix("Now: \(current)") == true)
        #expect(titles.contains(ShellCopy.Dock.palette))
        #expect(menu.items.first?.isEnabled == false)
    }
}
