// The bridges between features: what only the assembled app can break.

import Testing
import SwiftUI
@testable import CalendromeUI
import CalendromeKit

@MainActor
@Suite struct IntegrationTests {
    /// Six features register shortcuts on their own; no two may collide.
    @Test func noTwoCommandsShareAShortcut() throws {
        let context = try AppContext.fixtures()
        var seen: [String: String] = [:]
        for command in context.commands.commands {
            guard let shortcut = command.shortcut else { continue }
            let key = "\(shortcut.modifiers.rawValue) \(shortcut.key.character)"
            if let other = seen[key] {
                Issue.record("\(command.id) and \(other) share a shortcut (\(key))")
            }
            seen[key] = command.id
        }
    }

    /// Task panel and terminal open together must not push the week out
    /// of the window: the terminal yields first, then the panel.
    @Test func panesShrinkBeforeTheWeekOverflows() throws {
        let rail = WindowLayout.RailColumn(width: 242, strip: 44)
        let grid = WindowLayout.minGridWidth
        let roomy = WindowLayout.fit(available: 2000, rail: rail, terminal: 520, taskPanel: 330)
        #expect(roomy == WindowLayout.PaneFit(terminal: 520, taskPanel: 330))

        // 1440pt window, 188pt sidebar, both panes open: the rail folds,
        // the terminal gives way, the grid keeps its floor.
        let usual = WindowLayout.fit(available: 1252, rail: rail, terminal: 520, taskPanel: 330)
        let terminal = try #require(usual.terminal), panel = try #require(usual.taskPanel)
        #expect(usual.railFolded)
        #expect(terminal < 520 && terminal >= WindowLayout.terminalWidthRange.lowerBound)
        #expect(1252 - terminal - 1 - panel - 1 - rail.strip >= grid)

        // One pane fits beside the open rail.
        let one = WindowLayout.fit(available: 1252, rail: rail, terminal: nil, taskPanel: 330)
        #expect(one == WindowLayout.PaneFit(terminal: nil, taskPanel: 330))

        // The smallest window: the terminal keeps its floor, the panel waits.
        let tight = WindowLayout.fit(available: 800, rail: rail, terminal: 520, taskPanel: 330)
        #expect(tight == WindowLayout.PaneFit(terminal: 320, taskPanel: nil, railFolded: true))

        // Off the week route there is no rail and no task panel.
        let budget = WindowLayout.fit(available: 1000, rail: nil, terminal: 520, taskPanel: nil)
        #expect(budget == WindowLayout.PaneFit(terminal: 439, taskPanel: nil))
    }

    /// What every context menu's "Ask Claude About This" does: the real
    /// bridge opens the pane with the item named, and a question starts
    /// a Claude tab carrying the item's id and the week on screen.
    @Test func askClaudeReachesTheRealTerminalBridge() async throws {
        let context = try AppContext.fixtures()
        await context.store.load([.projects, .week, .tasks])
        let pane = try #require(context.terminalPane)
        let task = try #require(context.store.tasks.value?.first)

        context.askClaude(about: .task(task))
        #expect(context.layout.terminalVisible)
        #expect(pane.composer?.chip.contains(task.title) == true)
        #expect(pane.tabs.isEmpty)

        pane.cancelComposer()
        context.askClaude(about: .task(task), question: "Move this to Thursday")
        let line = try #require(pane.tabs.last?.launch.commandLine)
        #expect(pane.tabs.last?.launch.kind == .claude)
        #expect(line.contains("task id \(task.id)"))
        #expect(line.contains("Move this to Thursday"))
        #expect(line.contains(context.store.weekStart))
    }

    /// One registry holds all six features' commands: menus, palette, script.
    @Test func everyFeatureRegisteredItsCommands() throws {
        let context = try AppContext.fixtures()
        for id in [
            "go.timeline", "timeline.primary", "tasks.complete", "week.lock", "budget.assign", "wrapped.next",
            "insights.section.trend", "help.onboarding", "block.confirm", "terminal.planWeek", "terminal.askWeek",
            "terminal.new", "view.terminal",
        ] {
            #expect(context.commands.command(id) != nil, "\(id) is missing")
        }
    }
}
