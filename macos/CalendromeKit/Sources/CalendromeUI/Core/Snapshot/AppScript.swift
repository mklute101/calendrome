// No React source: the debug automation hook behind `--script <file>`.
// A few store-level actions, one per line, so an end-to-end flow can be
// exercised and photographed without clicking. See macos/ARCHITECTURE.md.

import SwiftUI
import AppKit
import CalendromeKit

@MainActor
public final class AppScript {
    private let context: AppContext
    private let window: @MainActor () -> NSWindow?
    /// One line per executed step: `ok route budget`, `FAIL command nope: …`.
    public private(set) var log: [String] = []
    public var echo = true
    /// The stand-in window of a run under a locked screen.
    private var offscreen: OffscreenHost?

    public init(context: AppContext, window: @escaping @MainActor () -> NSWindow? = { nil }) {
        self.context = context
        self.window = window
    }

    /// Runs a script file. False when the file is missing or a step failed.
    public func run(file path: String) async -> Bool {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            record(false, "script \(path)", "cannot read file")
            return false
        }
        return await run(text)
    }

    /// Runs script text; a failed step does not stop the rest.
    @discardableResult
    public func run(_ text: String) async -> Bool {
        var ok = true
        hostOffscreenIfLocked()
        defer { offscreen?.close(); offscreen = nil }
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line == "quit" { break }
            do {
                try await step(line)
                record(true, line, nil)
            } catch {
                ok = false
                record(false, line, "\(error)")
            }
        }
        return ok
    }

    private func record(_ ok: Bool, _ line: String, _ detail: String?) {
        let entry = (ok ? "ok " : "FAIL ") + line + (detail.map { ": \($0)" } ?? "")
        log.append(entry)
        if echo { print("script: \(entry)") }
    }

    struct Failure: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }

    // MARK: Steps

    /// The whole vocabulary:
    ///
    ///     wait <seconds>                      settle
    ///     route <timeline|compact|tasks|budget|insights|wrapped>
    ///     week <YYYY-MM-DD|today|next|previous>
    ///     category <work|all|id>              command <id>
    ///     open <calendrome://…>               tick <ISO timestamp>
    ///     panel <tasks|terminal|rail|sidebar|palette> <on|off>
    ///     drag <kind> <id> <place>            begin, move, release
    ///     drag-begin <kind> <id>              drag-move <place>
    ///     drag-end                            drag-cancel
    ///     click-slot <dayIndex> <HH:MM>       pick <search text>
    ///     block <timeEntryID> <confirm|complete|skip|…>
    ///     task <id> complete|unplace|snooze <date|clear>
    ///     assign <type:id> <hours>            cover <type:id> <donor type:id>
    ///     expect <key> <value>                snapshot <path.png>
    ///     quit
    ///
    /// `<kind>` is task, goal, habit (rows), placement, resize or
    /// habit-instance (blocks). `<place>` is `slot <dayIndex> <HH:MM>` or
    /// `point <x>,<y>` in window coordinates.
    func step(_ line: String) async throws {
        let words = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        let args = Array(words.dropFirst())
        switch words[0] {
        case "wait":
            let seconds = args.first.flatMap(Double.init) ?? 0.5
            try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
        case "settle":
            await settle()
        case "route":
            guard let name = args.first,
                  let destination = AppDestination(rawValue: name == "week" ? "timeline" : name)
            else { throw Failure("unknown route") }
            context.router.go(destination)
            await settle()
        case "week":
            switch args.first {
            case "today": context.store.showToday()
            case "next": context.store.showNextWeek()
            case "previous": context.store.showPreviousWeek()
            case .some(let day) where RouteHash.normalizeWeek(day) != nil: context.store.setWeek(day)
            default: throw Failure("expected a date, today, next or previous")
            }
            await settle()
        case "category":
            guard let raw = args.first else { throw Failure("expected a category") }
            context.store.categoryView = CategoryView(rawValue: raw)
            await settle()
        case "command":
            guard let id = args.first else { throw Failure("expected a command id") }
            guard context.commands.perform(id) else { throw Failure("unknown or disabled command") }
            await settle()
        case "open":
            guard let url = args.first.flatMap(URL.init(string:)), context.router.open(url) else {
                throw Failure("not a calendrome:// link")
            }
            await settle()
        case "tick":
            guard let date = args.first.flatMap({ context.store.zone.date($0) }) else { throw Failure("expected a timestamp") }
            context.clock.tick(date)
            await settle()
        case "panel":
            guard args.count == 2, ["on", "off"].contains(args[1]) else { throw Failure("expected <name> <on|off>") }
            let on = args[1] == "on"
            switch args[0] {
            case "tasks": context.layout.taskPanelOpen = on
            case "terminal": context.layout.terminalVisible = on
            case "rail": context.store.railCollapsed = !on
            case "sidebar": context.layout.sidebarVisible = on
            case "palette": context.layout.paletteOpen = on
            default: throw Failure("unknown panel")
            }
            try? await Task.sleep(for: .milliseconds(300))
        case "drag":
            guard args.count >= 3 else { throw Failure("expected <kind> <id> <place>") }
            try beginDrag(kind: args[0], id: args[1])
            try await moveDrag(Array(args.dropFirst(2)))
            try endDrag()
            await settle()
        case "drag-begin":
            guard args.count >= 2 else { throw Failure("expected <kind> <id>") }
            try beginDrag(kind: args[0], id: args[1])
        case "drag-move":
            try await moveDrag(args)
        case "drag-end":
            try endDrag()
            await settle()
        case "drag-cancel":
            context.drag.cancel()
        case "click-slot":
            // An empty-slot click on the timeline: opens the place picker.
            guard args.count == 2, let day = Int(args[0]) else { throw Failure("expected <dayIndex> <HH:MM>") }
            let parts = args[1].split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2, let frame = context.drag.gridFrame, let grid = context.drag.grid,
                  let point = context.drag.windowPoint(dayIndex: day, minutes: parts[0] * 60 + parts[1]),
                  let model = context.store.timelineModel()
            else { throw Failure("no timeline grid is registered") }
            let local = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
            guard TimelineInteraction.of(context).emptyClick(at: local, model: model, grid: grid) else {
                throw Failure("the click did not land on empty space")
            }
            PanelsState.of(context).resetPicker()
        case "pick":
            // Types into the open picker and takes the first match.
            guard context.picker.isOpen else { throw Failure("the picker is not open") }
            let panels = PanelsState.of(context)
            panels.setPickerQuery(args.joined(separator: " "))
            guard panels.pickerModel()?.rows.isEmpty == false else { throw Failure("no picker row matches") }
            panels.pickerKey(.enter)
            await settle()
        case "block":
            // block <timeEntryID> <action>: a timeline block's own button.
            guard args.count == 2, let model = context.store.timelineModel() else { throw Failure("expected <id> <action>") }
            let blocks = model.days.flatMap(\.blocks)
            guard let block = blocks.first(where: {
                if case .placement(let placement) = $0.source { return String(placement.timeEntryID) == args[0] }
                return false
            }) else { throw Failure("no such placement on the grid") }
            guard let action = block.actions.first(where: { "\($0)" == args[1] }) else {
                throw Failure("the block offers \(block.actions.map { "\($0)" })")
            }
            TimelineInteraction.of(context).perform(action, on: block)
            await settle()
        case "task":
            // task <id> complete | unplace | snooze <YYYY-MM-DD|clear>
            guard args.count >= 2, let task = context.store.tasks.value?.first(where: { String($0.id) == args[0] }) else {
                throw Failure("no such task")
            }
            let panels = PanelsState.of(context)
            switch args[1] {
            case "complete": await panels.complete(task)
            case "unplace": await panels.unplace(task)
            case "snooze" where args.count == 3: await panels.snooze(task, until: args[2] == "clear" ? nil : args[2])
            default: throw Failure("expected complete, unplace or snooze <date|clear>")
            }
            await settle()
        case "assign":
            // assign <type:id> <hours>: the rail's inline editor, committed.
            guard args.count == 2, let hours = Double(args[1]), let row = envelope(args[0]) else {
                throw Failure("expected <type:id> <hours>")
            }
            await PanelsState.of(context).assign(row, minutes: Int((hours * 60).rounded()))
            await settle()
        case "cover":
            // cover <type:id> <donor type:id>: the rail's "Cover from" list.
            guard args.count == 2, let row = envelope(args[0]),
                  let target = PanelsState.of(context).budgetRow(for: row),
                  let source = target.sources.first(where: { $0.source.id == args[1] })
            else { throw Failure("no such overspent envelope or donor") }
            await PanelsState.of(context).cover(target, from: source)
            await settle()
        case "expect":
            guard args.count >= 2 else { throw Failure("expected <key> <value>") }
            let actual = try value(of: args[0])
            let wanted = args.dropFirst().joined(separator: " ")
            guard actual == wanted else { throw Failure("\(args[0]) is \(actual)") }
        case "snapshot":
            guard let path = args.first else { throw Failure("expected a path") }
            // The window may still be appearing (or a sheet sliding in).
            var written = false
            for _ in 0..<10 where !written {
                try? await Task.sleep(for: .milliseconds(250))
                if let offscreen {
                    written = Self.write(offscreen.png(), to: path)
                } else {
                    written = Self.writeSnapshot(of: window(), to: path)
                }
            }
            guard written else { throw Failure("could not write \(path)") }
        default:
            guard let extra = Self.extraSteps[words[0]] else { throw Failure("unknown step") }
            try await extra(context, args)
        }
    }

    /// Steps and `expect` keys a feature adds (the Shell: onboarding,
    /// the database choice, Connect).
    public static var extraSteps: [String: @MainActor (AppContext, [String]) async throws -> Void] = [:]
    public static var extraValues: [String: @MainActor (AppContext) -> String] = [:]

    /// Waits for writes and loads to finish (5 seconds at most), then one
    /// more beat for the views.
    public func settle() async {
        let store = context.store
        for _ in 0..<100 {
            try? await Task.sleep(for: .milliseconds(50))
            let loading = store.week.isLoading || store.tasks.isLoading || store.weekPlan.isLoading
                || store.envelopes.isLoading || store.insights.isLoading || store.wrapped.isLoading
                || store.projects.isLoading
            if !store.isMutating && !loading { break }
        }
        try? await Task.sleep(for: .milliseconds(150))
    }

    private func envelope(_ key: String) -> BudgetEnvelope? {
        (context.store.week.value?.envelopes ?? context.store.envelopes.value?.envelopes)?.first { $0.id == key }
    }

    /// What `expect` can read.
    func value(of key: String) throws -> String {
        let store = context.store
        switch key {
        case "route": return context.router.destination.rawValue
        case "week": return store.weekStart
        case "category": return store.categoryView.rawValue
        case "reachability": return store.reachability.isUp ? "up" : "down"
        case "placements": return String(store.filteredWeek?.placements.count ?? -1)
        case "tasks": return String(store.tasks.value?.count ?? -1)
        case "toasts": return String(context.toasts.toasts.count)
        case "last-toast": return context.toasts.toasts.last?.message ?? ""
        case "dragging": return String(context.drag.isDragging)
        case "onboarding": return String(context.layout.onboardingPresented)
        case "task-panel": return String(context.layout.taskPanelOpen)
        case "terminal": return String(context.layout.terminalVisible)
        case "view-mode": return store.viewMode.rawValue
        case "today": return context.clock.today
        case "terminal-requests":
            return String((context.terminal as? PendingTerminalBridge)?.requests.count ?? context.terminal.sessions.count)
        default:
            guard let extra = Self.extraValues[key] else { throw Failure("unknown key") }
            return extra(context)
        }
    }

    // MARK: Drags, through the coordinator

    private func beginDrag(kind: String, id raw: String) throws {
        let store = context.store
        let meta = store.meta
        guard let frame = context.drag.gridFrame, let grid = context.drag.grid else {
            throw Failure("no timeline grid is registered")
        }
        // A row starts beside the grid, where the task panel is.
        let beside = CGPoint(x: frame.maxX + 40, y: frame.minY + 120)
        let source: TimelineDragSource
        var start = beside
        func blockPoint(_ iso: String, extraMinutes: Int = 0, dy: CGFloat) throws -> CGPoint {
            guard let day = store.zone.dayIndex(iso), let minutes = store.zone.minutesOfDay(iso),
                  let point = context.drag.windowPoint(dayIndex: day, minutes: minutes + extraMinutes)
            else { throw Failure("block is not on the grid") }
            _ = grid
            return CGPoint(x: point.x, y: point.y + dy)
        }
        switch kind {
        case "task":
            guard let task = store.tasks.value?.first(where: { String($0.id) == raw }) else { throw Failure("no such task") }
            source = .place(task, meta: meta)
        case "goal":
            guard let goal = store.week.value?.goals.first(where: { String($0.id) == raw }) else { throw Failure("no such goal") }
            source = .placeGoal(goal, meta: meta)
        case "habit":
            guard let habit = store.week.value?.habitScores.first(where: { String($0.habitID) == raw }) else {
                throw Failure("no such habit")
            }
            source = .placeHabit(habit, meta: meta)
        case "placement", "resize":
            guard let placement = store.week.value?.placements.first(where: { String($0.timeEntryID) == raw }) else {
                throw Failure("no such placement")
            }
            if kind == "resize" {
                source = .resize(placement, meta: meta)
                start = try blockPoint(placement.startAt, extraMinutes: placement.durationMinutes, dy: -3)
            } else {
                source = .move(placement, meta: meta)
                start = try blockPoint(placement.startAt, dy: 6)
            }
        case "habit-instance":
            guard let instance = store.week.value?.habitInstances.first(where: { String($0.id) == raw }),
                  let made = TimelineDragSource.moveHabit(instance, meta: meta)
            else { throw Failure("no such movable habit instance") }
            source = made
            start = try blockPoint(instance.startAt, dy: 6)
        default:
            throw Failure("unknown drag kind")
        }
        guard context.drag.begin(source, at: start) else { throw Failure("the coordinator refused the drag") }
    }

    private func moveDrag(_ place: [String]) async throws {
        guard let from = context.drag.pointer else { throw Failure("no drag in progress") }
        let to: CGPoint
        if place.count == 3, place[0] == "slot", let day = Int(place[1]) {
            let parts = place[2].split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2, let point = context.drag.windowPoint(dayIndex: day, minutes: parts[0] * 60 + parts[1]) else {
                throw Failure("bad slot")
            }
            // A moved block is held 6pt below its top edge; a row is not,
            // and a resize follows the pointer itself: the slot is the new end.
            let session = context.drag.session
            let grab = session?.source.kind == .resize ? 0 : session?.grabOffsetY ?? 0
            to = CGPoint(x: point.x, y: point.y + grab + 1)
        } else if place.count == 2, place[0] == "point" {
            let parts = place[1].split(separator: ",").compactMap { Double($0) }
            guard parts.count == 2 else { throw Failure("bad point") }
            to = CGPoint(x: parts[0], y: parts[1])
        } else {
            throw Failure("expected slot <day> <HH:MM> or point <x>,<y>")
        }
        // A few intermediate positions, as a pointer would report.
        for step in 1...6 {
            let t = CGFloat(step) / 6
            context.drag.move(to: CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func endDrag() throws {
        guard context.drag.session != nil else { throw Failure("no drag in progress") }
        let result = context.drag.end()
        guard case .drop = result else { throw Failure("drag ended as \(result)") }
    }

    // MARK: Snapshot

    /// A locked screen composites no window: the script then lays the
    /// main window out in one that is never ordered in, on the same
    /// context, and photographs that. Liquid Glass draws flat there.
    private func hostOffscreenIfLocked() {
        guard offscreen == nil, SnapshotRenderer.screenLocked, let live = window() else { return }
        print("script: screen locked, snapshots come from an offscreen stand-in window")
        offscreen = OffscreenHost(
            MainWindowView().appContext(context),
            size: live.frame.size,
            appearance: live.appearance ?? NSApp.appearance
        )
    }

    @discardableResult
    public static func writeSnapshot(of window: NSWindow?, to path: String) -> Bool {
        guard let window else { return false }
        return write(SnapshotRenderer.png(of: window), to: path)
    }

    static func write(_ data: Data?, to path: String) -> Bool {
        guard let data else { return false }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? data.write(to: url)) != nil
    }
}
