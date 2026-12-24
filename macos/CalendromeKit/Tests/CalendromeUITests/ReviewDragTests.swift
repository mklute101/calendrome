// Regression tests for the review findings in the placement drag and
// the notification schedule.

import AppKit
import SwiftUI
import Foundation
import Testing
import CalendromeKit
@testable import CalendromeUI

@MainActor
@Suite struct ReviewDragTests {
    func dragContext() async throws -> AppContext {
        let context = try AppContext.fixtures(registersFeatures: false)
        await context.store.refetch()
        return context
    }

    // MARK: A drop needs its slot on screen

    /// Kit: the pointer is at 09:00 of a grid scrolled to 13:30.
    @Test func aSlotScrolledOutOfSightIsNotADropTarget() async throws {
        let context = try await dragContext()
        let grid = TimelineGrid(width: 744)
        let source = TimelineDragSource.place(try #require(context.store.tasks.value?.first), meta: context.store.meta)
        func y(_ minutes: Int) -> CGFloat { grid.bodyTop + TimelineGeometry.minutesToOffset(minutes) }
        let visible = y(13 * 60 + 30)...y(19 * 60)
        var session = TimelineDragSession(source: source, at: CGPoint(x: 900, y: y(15 * 60)), grid: grid, zone: AppContext.demoZone)

        let hidden = CGPoint(x: grid.dayX(3) + 20, y: y(9 * 60))
        #expect(session.move(to: hidden, grid: grid, visibleY: visible)?.valid == false)
        #expect(session.end() == .cancelled)
        // The same point on an unscrolled grid is a drop, as before.
        #expect(session.move(to: hidden, grid: grid)?.valid == true)
        // Just above the visible top is still within the SPA's 20px slack.
        let slack = CGPoint(x: grid.dayX(3) + 20, y: visible.lowerBound - 10)
        #expect(session.move(to: slack, grid: grid, visibleY: visible)?.valid == true)
        // On screen: a drop.
        let shown = CGPoint(x: grid.dayX(3) + 20, y: y(15 * 60))
        #expect(session.move(to: shown, grid: grid, visibleY: visible)?.valid == true)
        // Below the visible bottom: not a drop either.
        let below = CGPoint(x: grid.dayX(3) + 20, y: visible.upperBound + 60)
        #expect(session.move(to: below, grid: grid, visibleY: visible)?.valid == false)
    }

    /// The coordinator: the grid's content is scrolled 390pt under a
    /// viewport that starts at y 160 in the window.
    @Test func aReleaseOverThePinnedHeaderCancels() async throws {
        let context = try await dragContext()
        let grid = TimelineGrid(width: 744)
        context.drag.registerGrid(frame: CGRect(x: 300, y: 100 - 390, width: 744, height: 934), grid: grid)
        context.drag.registerViewport(frame: CGRect(x: 300, y: 160, width: 744, height: 500))
        let task = try #require(context.store.tasks.value?.first)
        var drops = 0
        context.drag.onDrop = { _, _ in drops += 1 }

        // 09:00 is far above the viewport: the pointer is over the toolbar.
        let hidden = try #require(context.drag.windowPoint(dayIndex: 3, minutes: 9 * 60))
        #expect(hidden.y < 160 - 20)
        context.drag.begin(.place(task, meta: context.store.meta), at: CGPoint(x: 1100, y: 300))
        context.drag.move(to: hidden)
        #expect(context.drag.ghost?.valid == false)
        #expect(context.drag.end() == .cancelled)
        #expect(drops == 0)

        // A slot inside the viewport still drops.
        let shown = try #require(context.drag.windowPoint(dayIndex: 3, minutes: 15 * 60))
        #expect(shown.y > 160 && shown.y < 660)
        context.drag.begin(.place(task, meta: context.store.meta), at: CGPoint(x: 1100, y: 300))
        context.drag.move(to: shown)
        guard case .drop = context.drag.end() else {
            Issue.record("a visible slot is a drop")
            return
        }
        #expect(drops == 1)
    }

    // MARK: A row removed mid-drag

    @Observable @MainActor final class Shown { var row = true }

    struct Host: View {
        let coordinator: PlacementDragCoordinator
        let shown: Shown
        let source: TimelineDragSource
        var body: some View {
            VStack {
                if shown.row {
                    Color.red.frame(width: 100, height: 40)
                        .placementDragSource(coordinator) { source }
                } else {
                    Color.blue.frame(width: 100, height: 40)
                }
            }
            .frame(width: 200, height: 200)
            .coordinateSpace(PlacementDragCoordinator.coordinateSpace)
        }
    }

    /// SwiftUI never delivers `onEnded` to a removed view: the row ends
    /// its own session when it disappears.
    @Test func aRowRemovedMidDragEndsItsSession() async throws {
        let context = try await dragContext()
        context.drag.registerGrid(frame: CGRect(x: 300, y: 100, width: 744, height: 934), grid: TimelineGrid(width: 744))
        let task = try #require(context.store.tasks.value?.first)
        let shown = Shown()
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: -3000, width: 200, height: 200),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(
            coordinator: context.drag, shown: shown, source: .place(task, meta: context.store.meta)
        ))
        window.orderFrontRegardless()
        defer { window.close() }
        func pump() async { try? await Task.sleep(for: .milliseconds(150)) }
        func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseUp ? 0 : 1
            )
        }
        await pump()
        window.sendEvent(try #require(event(.leftMouseDown, CGPoint(x: 100, y: 100))))
        await pump()
        window.sendEvent(try #require(event(.leftMouseDragged, CGPoint(x: 120, y: 110))))
        await pump()
        try #require(context.drag.session != nil, "synthetic events did not reach the gesture")
        #expect(context.store.isDragging)

        shown.row = false       // a refetch took the row away
        await pump()
        window.sendEvent(try #require(event(.leftMouseUp, CGPoint(x: 120, y: 110))))
        await pump()
        #expect(context.drag.session == nil)
        #expect(context.drag.ghost == nil)
        #expect(!context.store.isDragging)
        await context.store.settlePause()
        #expect(!context.store.isPollingPaused)
    }
}

final class MovingNow: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date
    init(_ date: Date) { value = date }
    var now: Date { lock.withLock { value } }
    func advance(_ seconds: TimeInterval) { lock.withLock { value = value.addingTimeInterval(seconds) } }
}

actor DelayRecordingClient: NotificationClient {
    private(set) var added: [(PlannedNotification, TimeInterval)] = []
    func authorization() -> NotificationAuthorization { .authorized }
    func requestAuthorization() -> Bool { true }
    func pending() -> [PendingNotification] { [] }
    func add(_ notification: PlannedNotification, delay: TimeInterval) { added.append((notification, delay)) }
    func remove(ids: [String]) {}
}

@MainActor
@Suite struct ReviewNotificationTests {
    /// The minute tick is up to 59 s behind the wall clock; the trigger
    /// counts from the wall clock.
    @Test func aNotificationFiresAtItsFireDateNotUpToAMinuteLate() async throws {
        let moving = MovingNow(AppContext.demoNow)
        let context = AppContext(
            prefs: .ephemeral(), transport: try FixtureTransport(set: "demo"),
            clockSource: ClockSource { moving.now }, zone: AppContext.demoZone,
            monitorsEscape: false, registersFeatures: false
        )
        await context.store.load([.projects, .week])
        let client = DelayRecordingClient()
        let scheduler = NotificationScheduler(context: context, client: client, isLive: false)
        moving.advance(40)                        // wall clock moved, AppClock has not ticked
        await scheduler.sync()
        let added = await client.added
        #expect(!added.isEmpty)
        for (notification, delay) in added {
            let firesAt = moving.now.addingTimeInterval(delay)
            #expect(abs(firesAt.timeIntervalSince(notification.fireDate)) < 1)
        }
    }
}

@MainActor
@Suite struct ReviewShortcutTests {
    private func keyDown(_ characters: String, code: UInt16) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        ))
    }

    /// The shortcuts that sit on text-editing keys hand the key back to
    /// a focused field instead of running.
    @Test func aFocusedTextFieldKeepsItsEditingKeys() throws {
        let context = try AppContext.fixtures()
        let conflicting = context.commands.commands.filter { $0.shortcut.map(CommandKeyRouting.isTextEditingChord) == true }
        let ids = Set(conflicting.map(\.id))
        for id in ["week.previous", "week.next", "tasks.selectNext", "tasks.selectPrevious", "timeline.primary", "timeline.remove"] {
            #expect(ids.contains(id), "\(id)")
        }
        // Nothing sits on the pasteboard or undo letters.
        for command in context.commands.commands {
            guard let shortcut = command.shortcut, shortcut.modifiers == .command else { continue }
            #expect(!"acvxz".contains(shortcut.key.character), "\(command.id)")
        }

        var ran = 0
        let previous = AppCommand(id: "week.previous", title: "Previous", shortcut: KeyboardShortcut(.leftArrow, modifiers: .command)) { ran += 1 }
        let left = try keyDown(String(UnicodeScalar(NSLeftArrowFunctionKey)!), code: 123)

        // A text view with the caret at the end: Cmd-Left is "start of line".
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        text.string = "hello world"
        text.setSelectedRange(NSRange(location: 11, length: 0))
        #expect(CommandKeyRouting.yieldToTextInput(previous, event: left, responder: text))
        #expect(text.selectedRange().location == 0)
        #expect(ran == 0)

        // No text input focused, or fired from the menu with the mouse: it runs.
        #expect(!CommandKeyRouting.yieldToTextInput(previous, event: left, responder: NSView()))
        #expect(!CommandKeyRouting.yieldToTextInput(previous, event: nil, responder: text))
        // A shortcut that is not an editing chord never yields.
        let today = AppCommand(id: "week.today", title: "Today", shortcut: KeyboardShortcut("t", modifiers: .command)) {}
        #expect(!CommandKeyRouting.yieldToTextInput(today, event: try keyDown("t", code: 17), responder: text))
        #expect(!CommandKeyRouting.isTextEditingChord(KeyboardShortcut(.return, modifiers: [.command, .option])))
        #expect(CommandKeyRouting.isTextEditingChord(KeyboardShortcut(.delete, modifiers: .command)))
    }
}

@MainActor
@Suite struct ReviewBackgroundUndoTests {
    /// Skip deletes a time entry: from a banner it brings the window
    /// forward, where its Undo toast is.
    @Test func aSkipFromABannerHappensInFrontOfTheUser() async throws {
        #expect(NotificationAction.skip.opensApp)
        #expect(NotificationAction.open.opensApp)
        #expect(!NotificationAction.confirm.opensApp && !NotificationAction.done.opensApp && !NotificationAction.snooze.opensApp)

        let context = try AppContext.fixtures(registersFeatures: false)
        context.store.categoryView = .all
        await context.store.load([.projects, .week, .currentWeek])
        let scheduler = NotificationScheduler(context: context, client: RecordingNotificationClient(), isLive: false)
        var shown = 0
        scheduler.showMainWindow = { shown += 1 }
        let planned = try #require(scheduler.desired().first { $0.category == .placementStart })

        await scheduler.handle(
            actionID: NotificationAction.skip.rawValue, blockID: planned.blockID,
            title: planned.title, body: planned.body, categoryID: planned.category.rawValue
        )
        #expect(shown == 1)
        #expect(context.toasts.toasts.contains { $0.hasUndo })
    }
}
