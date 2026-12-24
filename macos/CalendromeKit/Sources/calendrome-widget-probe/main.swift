// calendrome-widget-probe: runs the load a widget timeline does and
// prints what the widgets would show. scripts/widget-probe.sh signs it
// with the widget extension's own entitlements, so it runs in the same
// App Sandbox: that is how the snapshot-file and loopback paths are
// proven without putting a widget on anyone's desktop. (An .appex cannot
// be started from a terminal: its entry point is NSExtensionMain.)
//
//   calendrome-widget-probe [--now <ISO>]      # CALENDROME_WIDGET_DIR picks the snapshot

import Foundation
import CalendromeKit

let arguments = CommandLine.arguments
let now = arguments.firstIndex(of: "--now")
    .flatMap { arguments.indices.contains($0 + 1) ? ViewerZone.current.date(arguments[$0 + 1]) : nil } ?? Date()
let store = WidgetSnapshotStore.override(environment: ProcessInfo.processInfo.environment) ?? .standard

print("home: \(NSHomeDirectory())")
print("sandboxed: \(ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] ?? "no")")
print("snapshot file: \(store.fileURL.path)")
guard let snapshot = store.read() else {
    print("snapshot: UNREADABLE")
    exit(2)
}
print("snapshot: read, week \(snapshot.weekStart), server \(snapshot.server ?? "-")")
if let url = snapshot.serverURL, url.port == CalendromeAPI.defaultPort {
    print("server: the snapshot names port 3737; the probe never asks the real server")
    exit(64)
}
var live = false
if let url = snapshot.serverURL {
    do {
        _ = try await WidgetDataLoader.capture(baseURL: url, now: now)
        live = true
    } catch {
        print("server error: \(error)")
    }
}
print("server: \(live ? "reachable" : "UNREACHABLE")")
let data = await WidgetDataLoader.current(store: store, now: now)
let nowNext = NowNextWidgetModel(data: data, now: now)
let today = TodayWidgetModel(data: data, now: now, size: .large)
let budgets = BudgetsWidgetModel(data: data, now: now, size: .large)
print("now & next: \(nowNext.state.rawValue) | \(nowNext.title) | \(nowNext.detail ?? "-")")
print("today: \(today.dayLabel) | \(today.summary ?? today.emptyText ?? "-")")
print("budgets: \(budgets.rows.map { "\($0.title) \($0.meter?.fraction ?? $0.fraction)" }.joined(separator: ", "))")
let blocks = data.flatMap { $0.covers(now) ? $0.blocks() : nil } ?? []
let plan = WidgetTimelinePlan(kind: .nowNext, blocks: blocks, now: now)
print("timeline: \(plan.entryDates.count) entries, reload after \(ViewerZone.isoString(plan.reloadAfter))")
exit(live ? 0 : 3)
