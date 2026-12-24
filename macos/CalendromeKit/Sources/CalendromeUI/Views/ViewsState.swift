// No React source: the UI state BudgetView.tsx, InsightsView.tsx and
// WrappedView.tsx keep in useState, held outside the views so commands,
// the automation script and snapshots can set it.

import SwiftUI
import Observation
import ObjectiveC
import CalendromeKit

@MainActor
@Observable
public final class ViewsState {
    // MARK: Budget (BudgetView.tsx: movesOpen, editing, pullFor)

    public var movesOpen = false
    /// The envelope key whose Assigned cell is being edited.
    public var editingKey: String?
    /// The envelope key whose "Cover from…" menu is open.
    public var pullOpenKey: String?

    // MARK: Insights

    /// The hovered mark, by tip id (`trend:<project>:<week>`, `spark:<goal>:<week>`,
    /// `habit:<habit>:<week>`, `cap:<date>`). A snapshot may set it.
    public var hoveredTip: String?
    /// A section to scroll to (`InsightsSection.rawValue`); the view clears it.
    public var scrollTarget: String?

    // MARK: Wrapped (WrappedView.tsx: index, busy)

    public var wrappedIndex = 0
    /// +1 when the last step went forward, -1 back: the transition's direction.
    public var wrappedDirection = 1
    /// Native addition: advance on a timer, Stories-style. Off by default
    /// (the SPA never auto-advances).
    public var wrappedAutoplay = false
    /// 0...1 through the current card while autoplay runs.
    public var wrappedAutoplayProgress = 0.0
    public var sharePresented = false
    /// A share action in flight ("Saving…").
    public var shareBusy = false

    public init() {}

    private static let key = malloc(1)!

    /// The one state object of a context. Views read it from the
    /// Environment's `AppContext`; commands and snapshots from theirs.
    public static func of(_ context: AppContext) -> ViewsState {
        if let state = objc_getAssociatedObject(context, key) as? ViewsState { return state }
        let state = ViewsState()
        // An open Assigned cell or "Cover from…" menu belongs to the week
        // it opened on: a week or route change closes it unposted.
        context.store.onSelectionChange { [weak state] in
            state?.editingKey = nil
            state?.pullOpenKey = nil
        }
        objc_setAssociatedObject(context, key, state, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return state
    }
}

/// The sections of the Insights view, in order.
public enum InsightsSection: String, CaseIterable, Sendable {
    case week, projects, goals, habits, trend, lookahead

    public var title: String {
        switch self {
        case .week: "Week"
        case .projects: Copy.Insights.projects
        case .goals: Copy.Insights.goals
        case .habits: Copy.Insights.habits
        case .trend: Copy.Insights.trend
        case .lookahead: Copy.Insights.lookahead
        }
    }
}
