// The Views directory's hook into the app: commands and snapshot entries
// for the secondary views. Owner: the views agent.

import SwiftUI
import CalendromeKit

@MainActor
public enum ViewsFeature {
    /// The secondary views' commands. All palette-only (`group: .none`):
    /// each acts on one route, so none takes a global shortcut. The deck's
    /// keys are handled by the view while it has focus.
    public static func register(in context: AppContext) {
        let router = context.router
        func on(_ destination: AppDestination) -> @MainActor () -> Bool {
            { [weak router] in router?.destination == destination }
        }

        context.commands.register([
            // Budget
            AppCommand(
                id: "budget.moves", title: Copy.Budget.recentMoves, subtitle: Copy.Budget.recentMovesTooltip,
                symbol: "arrow.left.arrow.right", isEnabled: on(.budget),
                isOn: { [weak context] in context.map { ViewsState.of($0).movesOpen } ?? false },
                action: { [weak context] in
                    guard let context else { return }
                    ViewsState.of(context).movesOpen.toggle()
                }
            ),
            AppCommand(
                id: "budget.cover", title: "Cover the Overspent Envelope…",
                subtitle: "Move hours into the first overspent envelope", symbol: "arrow.down.right.circle",
                isEnabled: { [weak context] in
                    guard let context, context.router.destination == .budget else { return false }
                    return BudgetActions(context: context).firstPullable != nil
                },
                action: { [weak context] in
                    guard let context else { return }
                    let actions = BudgetActions(context: context)
                    if let row = actions.firstPullable { actions.togglePull(row) }
                }
            ),
            AppCommand(
                id: "budget.assign", title: "Assign Hours…",
                subtitle: "Edit the first envelope's assignment for this week", symbol: "pencil",
                isEnabled: { [weak context] in
                    guard let context, context.router.destination == .budget else { return false }
                    return BudgetActions(context: context).model?.groups.first?.rows.first != nil
                },
                action: { [weak context] in
                    guard let context else { return }
                    let actions = BudgetActions(context: context)
                    if let row = actions.model?.groups.first?.rows.first { actions.beginAssign(row) }
                }
            ),

            // Wrapped
            AppCommand(
                id: "wrapped.next", title: Copy.Wrapped.nextLabel.capitalized, symbol: "chevron.forward",
                isEnabled: { [weak context] in
                    guard let context, context.router.destination == .wrapped else { return false }
                    return WrappedActions(context: context).model.canGoForward
                },
                action: { [weak context] in context.map { WrappedActions(context: $0).go(1) } }
            ),
            AppCommand(
                id: "wrapped.previous", title: Copy.Wrapped.backLabel.capitalized, symbol: "chevron.backward",
                isEnabled: { [weak context] in
                    guard let context, context.router.destination == .wrapped else { return false }
                    return WrappedActions(context: context).model.canGoBack
                },
                action: { [weak context] in context.map { WrappedActions(context: $0).go(-1) } }
            ),
            AppCommand(
                id: "wrapped.first", title: "First Card", symbol: "backward.end", isEnabled: on(.wrapped),
                action: { [weak context] in context.map { WrappedActions(context: $0).handle(.home) } }
            ),
            AppCommand(
                id: "wrapped.last", title: "Last Card", symbol: "forward.end", isEnabled: on(.wrapped),
                action: { [weak context] in context.map { WrappedActions(context: $0).handle(.end) } }
            ),
            AppCommand(
                id: "wrapped.autoplay", title: "Play Wrapped", subtitle: Copy.WrappedNative.playTooltip, symbol: "play",
                isEnabled: on(.wrapped),
                isOn: { [weak context] in context.map { ViewsState.of($0).wrappedAutoplay } ?? false },
                action: { [weak context] in context.map { WrappedActions(context: $0).toggleAutoplay() } }
            ),
            AppCommand(
                id: "wrapped.share", title: "Share This Card…", subtitle: Copy.WrappedNative.shareTooltip,
                symbol: "square.and.arrow.up",
                isEnabled: { [weak context] in
                    guard let context, context.router.destination == .wrapped else { return false }
                    return WrappedActions(context: context).model.canDownload
                },
                action: { [weak context] in context.map { WrappedActions(context: $0).presentShare() } }
            ),
            AppCommand(
                id: "wrapped.previousYear", title: Copy.Wrapped.previousYear, symbol: "calendar.badge.minus",
                isEnabled: on(.wrapped),
                action: { [weak context] in
                    guard let context else { return }
                    let actions = WrappedActions(context: context)
                    actions.showYear(actions.model.previousYear)
                }
            ),
            AppCommand(
                id: "wrapped.nextYear", title: Copy.Wrapped.nextYear, symbol: "calendar.badge.plus",
                isEnabled: on(.wrapped),
                action: { [weak context] in
                    guard let context else { return }
                    let actions = WrappedActions(context: context)
                    actions.showYear(actions.model.nextYear)
                }
            ),
        ])

        // A debug seam for a sandboxed launch, where nothing can hover:
        // CALENDROME_VIEWS_HOVER=<tip id> shows that Insights tooltip.
        if let tip = context.options.environment["CALENDROME_VIEWS_HOVER"], !tip.isEmpty {
            ViewsState.of(context).hoveredTip = tip
        }

        // Insights: jump to a section, from anywhere.
        for section in InsightsSection.allCases {
            context.commands.register(AppCommand(
                id: "insights.section.\(section.rawValue)",
                title: "Insights: \(section.title.capitalized)",
                subtitle: "Jump to the \(section.title.lowercased()) section of Insights",
                symbol: "chart.line.uptrend.xyaxis",
                action: { [weak context] in
                    guard let context else { return }
                    if context.router.destination != .insights { context.router.go(.insights) }
                    ViewsState.of(context).scrollTarget = section.rawValue
                }
            ))
        }
    }

    // MARK: Snapshots

    private static func all(_ context: AppContext) { context.store.categoryView = .all }

    private static func row(_ context: AppContext, where match: (BudgetRowModel) -> Bool) -> BudgetRowModel? {
        BudgetActions(context: context).model?.groups.flatMap(\.rows).first(where: match)
    }

    /// One entry per card of a deck: `wrapped/<card>`.
    private static func cards(
        _ ids: [WrappedCardID], fixtureSet: String? = nil, year: Int? = nil, suffix: String = ""
    ) -> [SnapshotEntry] {
        ids.map { id in
            SnapshotEntry(
                name: "wrapped/\(id.rawValue.replacingOccurrences(of: "_", with: "-"))\(suffix)",
                summary: "Wrapped: the \(id.rawValue) card",
                size: CGSize(width: 620, height: 940), route: .wrapped, fixtureSet: fixtureSet,
                prepare: { context in
                    all(context)
                    if let year { context.router.go(.wrapped, year: year) }
                },
                afterLayout: { context in
                    let deck = WrappedActions(context: context).model.cards
                    ViewsState.of(context).wrappedIndex = deck.firstIndex { $0.id == id } ?? 0
                }
            ) { _ in WrappedView() }
        }
    }

    public static var snapshots: [SnapshotEntry] {
        let tall = CGSize(width: 1100, height: 2200)
        var entries: [SnapshotEntry] = [
            SnapshotEntry(name: "compact", summary: "The compact week grid alone") { _ in CompactGridView() },
            SnapshotEntry(name: "compact/all", summary: "The compact grid, every category", prepare: all) { _ in CompactGridView() },
            SnapshotEntry(name: "compact/narrow", summary: "The compact grid under 900pt: two columns",
                          size: CGSize(width: 700, height: 900), prepare: all) { _ in CompactGridView() },
            SnapshotEntry(name: "tasks", summary: "The tasks page alone", route: .tasks) { _ in TasksPageView() },

            SnapshotEntry(name: "budget", summary: "Budget, work view: an overspent and a snoozed envelope", route: .budget) { _ in BudgetView() },
            SnapshotEntry(name: "budget/all", summary: "Budget, every category: goals, habits, week scores",
                          size: CGSize(width: 1100, height: 1100), route: .budget, prepare: all) { _ in BudgetView() },
            SnapshotEntry(
                name: "budget/moves", summary: "Budget with Recent Moves open", route: .budget, fixtureSet: "after-writes",
                prepare: { ViewsState.of($0).movesOpen = true }
            ) { _ in BudgetView() },
            SnapshotEntry(
                name: "budget/assign", summary: "The Assigned cell of the first envelope being edited", route: .budget,
                afterLayout: { context in
                    if let row = row(context, where: { _ in true }) { BudgetActions(context: context).beginAssign(row) }
                }
            ) { _ in BudgetView() },
            SnapshotEntry(
                name: "budget/pull-menu", summary: "Cover from…: the donors for the overspent envelope",
                size: CGSize(width: 300, height: 220), route: .budget, prepare: all
            ) { context in
                if let row = row(context, where: \.isPullable) {
                    PullMenu(row: row, actions: BudgetActions(context: context))
                        .cardSurface()
                        .padding(16)
                }
            },
            SnapshotEntry(
                name: "budget/overcommitted", summary: "More assigned than the week supplies: the strip warns, nothing blocks",
                route: .budget,
                afterLayout: { context in
                    // No fixture is overcommitted: push the recorded supply 2.5h under.
                    guard var supply = context.store.supply.value else { return }
                    supply.assignedMinutes = supply.totalSupplyMinutes + 150
                    supply.toBeAssignedMinutes = -150
                    context.store.supply.value = supply
                }
            ) { _ in BudgetView() },
            SnapshotEntry(name: "budget/empty", summary: "Budget with no envelopes", route: .budget, fixtureSet: "empty") { _ in BudgetView() },

            SnapshotEntry(name: "insights", summary: "Insights, work view", size: tall, route: .insights) { _ in InsightsView() },
            SnapshotEntry(name: "insights/all", summary: "Insights, every category: goals, habits, totals",
                          size: tall, route: .insights, prepare: all) { _ in InsightsView() },
            SnapshotEntry(
                name: "insights/hover", summary: "A trend bar hovered: the tooltip", size: tall, route: .insights,
                prepare: all,
                afterLayout: { context in
                    guard let data = context.store.insights.value else { return }
                    let model = InsightsViewModel(data: data, meta: context.store.meta, view: .all, zone: context.store.zone)
                    if let card = model.trend.first(where: { $0.bars.contains { $0.confirmedHeight > 0 } }),
                       let bar = card.bars.last(where: { $0.confirmedHeight > 0 }) {
                        ViewsState.of(context).hoveredTip = "trend:\(card.id):\(bar.weekStart)"
                    }
                }
            ) { _ in InsightsView() },
            SnapshotEntry(name: "insights/empty", summary: "Insights with nothing to show", route: .insights, fixtureSet: "empty") { _ in InsightsView() },

            SnapshotEntry(name: "wrapped", summary: "Wrapped, work view: the first card", route: .wrapped) { _ in WrappedView() },
            SnapshotEntry(
                name: "wrapped/autoplay", summary: "Wrapped mid-autoplay on the third card",
                size: CGSize(width: 620, height: 940), route: .wrapped, prepare: all,
                afterLayout: { context in
                    let state = ViewsState.of(context)
                    state.wrappedIndex = 2
                    state.wrappedAutoplay = true
                    state.wrappedAutoplayProgress = 0.45
                }
            ) { _ in WrappedView() },
            SnapshotEntry(
                name: "wrapped/share", summary: "The share panel over the top-projects card",
                size: CGSize(width: 620, height: 940), route: .wrapped, prepare: all,
                afterLayout: { context in
                    let state = ViewsState.of(context)
                    state.wrappedIndex = 1
                    state.sharePresented = true
                }
            ) { _ in WrappedView() },
            SnapshotEntry(
                name: "wrapped/share-image", summary: "The share PNG itself (shape card), half size",
                size: CGSize(width: 540, height: 960), route: .wrapped, prepare: all
            ) { context in
                ShareImageSample(context: context, card: .shape)
            },
            SnapshotEntry(
                name: "wrapped/empty-year", summary: "A year with nothing tracked",
                size: CGSize(width: 620, height: 940), route: .wrapped,
                prepare: { context in
                    all(context)
                    context.router.go(.wrapped, year: 2019)
                }
            ) { _ in WrappedView() },
        ]
        entries += cards([.intro, .topProjects, .shape, .deepHour, .habits, .goals, .weeksKept, .agents, .outro])
        entries += cards([.archetype, .gotAway, .roast], fixtureSet: "rare", year: 2025)
        return entries
    }
}

/// The share card of one card of the loaded deck, at half size.
private struct ShareImageSample: View {
    @Environment(AppStore.self) private var store
    let context: AppContext
    let card: WrappedCardID

    var body: some View {
        if let payload = store.wrapped.value, let card = WrappedDeck.build(payload).first(where: { $0.id == card }) {
            WrappedShareCanvas(spec: WrappedShare.spec(for: card, payload))
                .scaleEffect(0.5, anchor: .topLeading)
                .frame(width: 540, height: 960, alignment: .topLeading)
        }
    }
}
