// The Widgets directory's hook into the app: the snapshot the widget
// extension reads, the context the App Intents act on, and pictures of
// every widget family. The extension itself is macos/CalendromeWidgets,
// the intents are macos/CalendromeIntents. Owner: the widgets agent.

import SwiftUI
import CalendromeKit
import CalendromeWidgetViews

@MainActor
public enum WidgetsFeature {
    /// The one publisher of this process, when the launch publishes at all.
    public private(set) static var publisher: WidgetSnapshotPublisher?

    public static func register(in context: AppContext) {
        IntentActions.appContext = context
        guard let directory = WidgetSnapshotPublisher.directory(for: context.options) else { return }
        publisher?.stop()
        let next = WidgetSnapshotPublisher(store: context.store, directory: directory)
        publisher = next
        next.start()
    }

    public static var snapshots: [SnapshotEntry] {
        let friday = AppContext.demoZone
        func at(_ iso: String) -> Date { friday.date(iso) ?? AppContext.demoNow }
        return [
            SnapshotEntry(
                name: "widgets", summary: "Every widget in every family, Friday 08:45",
                size: CGSize(width: 1010, height: 1140)
            ) { _ in WidgetGalleryView() },
            SnapshotEntry(
                name: "widgets/now-next", summary: "Now & Next, small and medium, inside a block",
                size: CGSize(width: 620, height: 250)
            ) { _ in WidgetGalleryView(kinds: [.nowNext], now: at("2026-10-16T14:40:00Z")) },
            SnapshotEntry(
                name: "widgets/now-next-between", summary: "Now & Next between blocks: the next one today",
                size: CGSize(width: 620, height: 250)
            ) { _ in WidgetGalleryView(kinds: [.nowNext]) },
            SnapshotEntry(
                name: "widgets/now-next-free", summary: "Now & Next after the last block of the day",
                size: CGSize(width: 620, height: 250)
            ) { _ in WidgetGalleryView(kinds: [.nowNext], now: at("2026-10-17T02:30:00Z")) },
            SnapshotEntry(
                name: "widgets/today", summary: "Today, medium and large",
                size: CGSize(width: 820, height: 460)
            ) { _ in WidgetGalleryView(kinds: [.today]) },
            SnapshotEntry(
                name: "widgets/budgets", summary: "Budgets, small, medium and large, work view",
                size: CGSize(width: 1010, height: 460)
            ) { _ in WidgetGalleryView(kinds: [.budgets]) },
            SnapshotEntry(
                name: "widgets/all-view", summary: "Every widget set to show everything, not only work",
                size: CGSize(width: 1010, height: 1140),
                prepare: { context in context.store.categoryView = .all }
            ) { _ in WidgetGalleryView() },
            SnapshotEntry(
                name: "widgets/no-data", summary: "Every widget before the app has written a snapshot",
                size: CGSize(width: 1010, height: 1140)
            ) { _ in WidgetGalleryView(hasData: false) },
        ]
    }
}

/// The widgets as the desktop shows them, drawn from the store's week:
/// the same models and views the extension uses, without WidgetKit.
struct WidgetGalleryView: View {
    enum Kind: CaseIterable {
        case nowNext, today, budgets

        var name: String {
            switch self {
            case .nowNext: Copy.Widget.nowNextName
            case .today: Copy.Widget.todayName
            case .budgets: Copy.Widget.budgetsName
            }
        }

        /// The families the extension declares for it.
        var sizes: [WidgetSize] {
            switch self {
            case .nowNext: [.small, .medium]
            case .today: [.medium, .large]
            case .budgets: [.small, .medium, .large]
            }
        }
    }

    var kinds: [Kind] = Kind.allCases
    /// Another instant than the clock's: the states a day goes through.
    var now: Date?
    var hasData = true

    @Environment(AppStore.self) private var store
    @Environment(AppClock.self) private var clock
    @Environment(\.theme) private var theme

    var body: some View {
        let instant = now ?? clock.now
        let data = hasData ? store.week.value.map {
            WidgetData(meta: store.meta, week: $0, weekStart: store.weekStart, fetchedAt: instant)
        } : nil
        VStack(alignment: .leading, spacing: 22) {
            ForEach(kinds, id: \.self) { kind in
                VStack(alignment: .leading, spacing: 10) {
                    Text(kind.name)
                        .textStyle(TextStyles.railTitle)
                        .foregroundStyle(theme.color(.textMuted))
                    HStack(alignment: .top, spacing: 24) {
                        ForEach(kind.sizes, id: \.self) { size in
                            WidgetFrame(size) { widget(kind, size, data, instant) }
                        }
                    }
                }
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private func widget(_ kind: Kind, _ size: WidgetSize, _ data: WidgetData?, _ now: Date) -> some View {
        let view = store.categoryView
        let zone = store.zone
        switch kind {
        case .nowNext:
            NowNextWidgetView(model: NowNextWidgetModel(data: data, view: view, now: now, zone: zone), size: size)
        case .today:
            TodayWidgetView(model: TodayWidgetModel(data: data, view: view, now: now, zone: zone, size: size), size: size)
        case .budgets:
            BudgetsWidgetView(model: BudgetsWidgetModel(data: data, view: view, now: now, zone: zone, size: size), size: size)
        }
    }
}
