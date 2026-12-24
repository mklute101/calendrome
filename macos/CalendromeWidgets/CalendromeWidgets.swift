// No React source: the widget extension. Three widgets and a Control
// Center control over Kit's models (CalendromeKit/Widgets) and the views
// package (CalendromeWidgetViews).

import AppIntents
import SwiftUI
import WidgetKit
import CalendromeKit
import CalendromeWidgetViews

struct NowNextWidget: Widget {
    static let kind = "dev.calendrome.mac.widgets.now-next"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: WidgetViewConfiguration.self, provider: CalendromeProvider(kind: .nowNext)) { entry in
            NowNextEntryView(entry: entry)
        }
        .configurationDisplayName(Copy.Widget.nowNextName)
        .description(Copy.Widget.nowNextDescription)
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct TodayWidget: Widget {
    static let kind = "dev.calendrome.mac.widgets.today"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: WidgetViewConfiguration.self, provider: CalendromeProvider(kind: .today)) { entry in
            TodayEntryView(entry: entry)
        }
        .configurationDisplayName(Copy.Widget.todayName)
        .description(Copy.Widget.todayDescription)
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct BudgetsWidget: Widget {
    static let kind = "dev.calendrome.mac.widgets.budgets"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: WidgetViewConfiguration.self, provider: CalendromeProvider(kind: .budgets)) { entry in
            BudgetsEntryView(entry: entry)
        }
        .configurationDisplayName(Copy.Widget.budgetsName)
        .description(Copy.Widget.budgetsDescription)
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct NowNextEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CalendromeEntry

    var body: some View {
        let model = NowNextWidgetModel(data: entry.data, view: entry.view, now: entry.date)
        NowNextWidgetView(model: model, size: family.size).calendromeWidget(link: model.link)
    }
}

private struct TodayEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CalendromeEntry

    var body: some View {
        let model = TodayWidgetModel(data: entry.data, view: entry.view, now: entry.date, size: family.size)
        TodayWidgetView(model: model, size: family.size).calendromeWidget(link: model.link)
    }
}

private struct BudgetsEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CalendromeEntry

    var body: some View {
        let model = BudgetsWidgetModel(data: entry.data, view: entry.view, now: entry.date, size: family.size)
        BudgetsWidgetView(model: model, size: family.size).calendromeWidget(link: model.link)
    }
}

/// Control Center: one button that opens this week.
struct OpenWeekControl: ControlWidget {
    static let kind = "dev.calendrome.mac.widgets.open-week"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: OpenWeekControlIntent()) {
                Label(Copy.Widget.controlName, systemImage: "calendar.day.timeline.left")
            }
        }
        .displayName(LocalizedStringResource(stringLiteral: Copy.Widget.controlName))
        .description(LocalizedStringResource(stringLiteral: Copy.Widget.controlDescription))
    }
}

struct OpenWeekControlIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Week"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: WidgetLinks.week)!))
    }
}

@main
struct CalendromeWidgetBundle: WidgetBundle {
    var body: some Widget {
        NowNextWidget()
        TodayWidget()
        BudgetsWidget()
        OpenWeekControl()
    }
}
