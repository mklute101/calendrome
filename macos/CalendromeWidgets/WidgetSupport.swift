// No React source: what the three widgets share inside the extension.
// The "work only / everything" setting, the timeline entry, and the one
// provider: Kit loads the data and plans the dates, the views package
// draws. Nothing here decides what a widget says. (The setting's names
// are literals: App Intents metadata is extracted at build time.)

import AppIntents
import SwiftUI
import WidgetKit
import CalendromeKit
import CalendromeWidgetViews

enum WidgetViewChoice: String, AppEnum {
    case work, all

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Show")
    static let caseDisplayRepresentations: [WidgetViewChoice: DisplayRepresentation] = [
        .work: DisplayRepresentation(title: "Work only"),
        .all: DisplayRepresentation(title: "Everything"),
    ]

    var categoryView: CategoryView { self == .all ? .all : .work }
}

/// Each widget's one setting. Work only by default, so a widget on a
/// shared screen never names a personal block.
struct WidgetViewConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Show"

    @Parameter(title: "Show", default: .work)
    var show: WidgetViewChoice
}

struct CalendromeEntry: TimelineEntry {
    var date: Date
    var data: WidgetData?
    var view: CategoryView
}

struct CalendromeProvider: AppIntentTimelineProvider {
    var kind: WidgetTimelinePlan.Kind

    static var store: WidgetSnapshotStore { .standard }

    func placeholder(in context: Context) -> CalendromeEntry {
        CalendromeEntry(date: Date(), data: nil, view: .work)
    }

    func snapshot(for configuration: WidgetViewConfiguration, in context: Context) async -> CalendromeEntry {
        let now = Date()
        // The gallery wants an answer at once: the file, never the network.
        let data: WidgetData? = if let snapshot = Self.store.read() {
            try? await WidgetDataLoader.restore(snapshot)
        } else {
            nil
        }
        return CalendromeEntry(date: now, data: data, view: configuration.show.categoryView)
    }

    func timeline(for configuration: WidgetViewConfiguration, in context: Context) async -> Timeline<CalendromeEntry> {
        let now = Date()
        let view = configuration.show.categoryView
        let data = await WidgetDataLoader.current(store: Self.store, now: now)
        let blocks = data.flatMap { $0.covers(now) ? $0.blocks(view: view) : nil } ?? []
        let plan = WidgetTimelinePlan(kind: kind, blocks: blocks, now: now)
        return Timeline(
            entries: plan.entryDates.map { CalendromeEntry(date: $0, data: data, view: view) },
            policy: .after(plan.reloadAfter)
        )
    }
}

extension WidgetFamily {
    var size: WidgetSize {
        switch self {
        case .systemSmall: .small
        case .systemLarge, .systemExtraLarge: .large
        default: .medium
        }
    }
}

extension View {
    /// The app's surface behind the widget, and the link a click opens.
    func calendromeWidget(link: String) -> some View {
        self
            .containerBackground(for: .widget) { WidgetBackground() }
            .widgetURL(URL(string: link))
    }
}
