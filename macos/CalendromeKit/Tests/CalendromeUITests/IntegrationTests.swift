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
}
