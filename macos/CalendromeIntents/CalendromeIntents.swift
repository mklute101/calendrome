// No React source: the App Intents behind Shortcuts, Spotlight and Siri.
// Compiled into the app target, so they run in the app's own process and
// act on its context. Each `perform` is one call on `IntentActions`
// (CalendromeUI/Widgets), which uses Kit's plans and the store's write
// path: an intent can do nothing a click cannot.
//
// Titles and phrases are literals here because the App Intents metadata
// is extracted at build time; every sentence an intent says is Kit's Copy.

import AppIntents
import AppKit
import CalendromeKit
import CalendromeUI

/// A failure, as the sentence Shortcuts shows.
struct CalendromeIntentError: Error, CustomLocalizedStringResourceConvertible {
    var message: String

    var localizedStringResource: LocalizedStringResource {
        LocalizedStringResource(stringLiteral: message)
    }

    static let notRunning = CalendromeIntentError(message: "Calendrome is not ready yet. Open it and try again.")
}

@MainActor
private func act<T: Sendable>(_ body: @MainActor (IntentActions) async throws -> T) async throws -> T {
    guard let actions = IntentActions.current else { throw CalendromeIntentError.notRunning }
    do {
        return try await body(actions)
    } catch let failure as IntentFailure {
        throw CalendromeIntentError(message: failure.message)
    }
}

// MARK: Reads

struct WhatsOnNowIntent: AppIntent {
    static let title: LocalizedStringResource = "What's On Now"
    static let description = IntentDescription("Says the block you are in and how long is left.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let said = try await act { try await $0.nowSummary() }
        return .result(value: said, dialog: IntentDialog(stringLiteral: said))
    }
}

struct WhatsNextIntent: AppIntent {
    static let title: LocalizedStringResource = "What's Next"
    static let description = IntentDescription("Says the next block on your week.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let said = try await act { try await $0.nextSummary() }
        return .result(value: said, dialog: IntentDialog(stringLiteral: said))
    }
}

// MARK: Navigation

struct OpenWeekIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Week"
    static let description = IntentDescription("Opens the week timeline in Calendrome.")
    static let openAppWhenRun = true

    @Parameter(title: "Week", description: "Any day of the week to show. Leave empty for this week.")
    var week: Date?

    @MainActor
    func perform() async throws -> some IntentResult {
        try await act { $0.openWeek(week) }
        NSApp.activate()
        return .result()
    }
}

struct PlanWeekIntent: AppIntent {
    static let title: LocalizedStringResource = "Plan My Week with Claude"
    static let description = IntentDescription("Opens the Calendrome terminal and starts the weekly planning session.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let said = try await act { try $0.planWeek() }
        NSApp.activate()
        return .result(dialog: IntentDialog(stringLiteral: said))
    }
}

// MARK: Entities

/// A row of the empty-slot picker: a task, or a project or goal to hold
/// time against. The id is the picker's own key (`t-21`, `g-3`, `p-acme`).
struct TaskEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Task")
    static let defaultQuery = TaskQuery()

    var id: String
    var title: String
    var detail: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(detail)")
    }

    init(_ row: PickerRow) {
        id = row.key
        title = row.title
        detail = Format.duration(row.durationMinutes)
    }
}

struct TaskQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [TaskEntity] {
        try await act { IntentPlanner.rows(withKeys: identifiers, in: try await $0.taskRows()).map(TaskEntity.init) }
    }

    @MainActor
    func entities(matching string: String) async throws -> [TaskEntity] {
        try await act { try await $0.taskRows(query: string).map(TaskEntity.init) }
    }

    @MainActor
    func suggestedEntities() async throws -> [TaskEntity] {
        try await act { try await $0.taskRows().map(TaskEntity.init) }
    }
}

struct EnvelopeEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Project or Goal")
    static let defaultQuery = EnvelopeQuery()

    var id: String
    var title: String
    var detail: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(detail)")
    }

    init(_ row: PickerRow) {
        id = row.key
        title = row.title
        detail = row.item.groupLabel
    }
}

private extension PickerRow.Item {
    var groupLabel: String {
        switch self {
        case .task: PickerRow.Kind.task.groupLabel
        case .goal: PickerRow.Kind.goal.groupLabel
        case .habit: PickerRow.Kind.habit.groupLabel
        case .project: PickerRow.Kind.project.groupLabel
        }
    }
}

struct EnvelopeQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [EnvelopeEntity] {
        try await act { IntentPlanner.rows(withKeys: identifiers, in: try await $0.blockRows()).map(EnvelopeEntity.init) }
    }

    @MainActor
    func entities(matching string: String) async throws -> [EnvelopeEntity] {
        try await act { try await $0.blockRows(query: string).map(EnvelopeEntity.init) }
    }

    @MainActor
    func suggestedEntities() async throws -> [EnvelopeEntity] {
        try await act { try await $0.blockRows().map(EnvelopeEntity.init) }
    }
}

// MARK: Writes

struct PlaceTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Place Task"
    static let description = IntentDescription("Puts a task on the week at a time.")

    @Parameter(title: "Task")
    var task: TaskEntity

    @Parameter(title: "Start", description: "Leave empty for the next quarter hour.")
    var start: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Place \(\.$task) at \(\.$start)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let said = try await act { try await $0.placeTask(key: task.id, start: start) }
        return .result(dialog: IntentDialog(stringLiteral: said))
    }
}

struct BlockTimeIntent: AppIntent {
    static let title: LocalizedStringResource = "Block Time"
    static let description = IntentDescription("Holds time on the week against a project or a goal.")

    @Parameter(title: "Project or Goal")
    var envelope: EnvelopeEntity

    @Parameter(title: "Duration", description: "Leave empty for the usual length.", defaultUnit: .minutes, supportsNegativeNumbers: false)
    var duration: Measurement<UnitDuration>?

    @Parameter(title: "Start", description: "Leave empty for the next quarter hour.")
    var start: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Block \(\.$duration) for \(\.$envelope) at \(\.$start)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let minutes = duration?.converted(to: .minutes).value
        let said = try await act { try await $0.blockTime(key: envelope.id, start: start, minutes: minutes) }
        return .result(dialog: IntentDialog(stringLiteral: said))
    }
}

struct CompleteCurrentBlockIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete Current Block"
    static let description = IntentDescription("Confirms the block you are in, or marks the habit done.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let said = try await act { try await $0.completeCurrent() }
        return .result(dialog: IntentDialog(stringLiteral: said))
    }
}

// MARK: Focus filter

/// A Focus can narrow Calendrome to work, or widen it to everything.
struct CalendromeFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Set Calendrome View"
    static let description: IntentDescription? = IntentDescription("Show only work, or everything, while this Focus is on.")

    @Parameter(title: "Work Only", default: true)
    var workOnly: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: workOnly ? "Work only" : "Everything")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        _ = try await act { $0.setView(workOnly ? .work : .all) }
        return .result()
    }
}

// MARK: Shortcuts

struct CalendromeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: WhatsOnNowIntent(),
            phrases: ["What's on now in \(.applicationName)", "What am I doing in \(.applicationName)", "\(.applicationName) now"],
            shortTitle: "What's On Now", systemImageName: "clock"
        )
        AppShortcut(
            intent: WhatsNextIntent(),
            phrases: ["What's next in \(.applicationName)", "What's next on my \(.applicationName) week", "\(.applicationName) next"],
            shortTitle: "What's Next", systemImageName: "arrow.right.circle"
        )
        AppShortcut(
            intent: OpenWeekIntent(),
            phrases: ["Open my week in \(.applicationName)", "Show my \(.applicationName) week", "Open \(.applicationName)"],
            shortTitle: "Open Week", systemImageName: "calendar.day.timeline.left"
        )
        AppShortcut(
            intent: BlockTimeIntent(),
            phrases: ["Block time in \(.applicationName)", "Block time with \(.applicationName)", "Hold time in \(.applicationName)"],
            shortTitle: "Block Time", systemImageName: "rectangle.badge.plus"
        )
        AppShortcut(
            intent: PlaceTaskIntent(),
            phrases: ["Place a task in \(.applicationName)", "Schedule a task in \(.applicationName)", "Put a task on my \(.applicationName) week"],
            shortTitle: "Place Task", systemImageName: "checklist"
        )
        AppShortcut(
            intent: CompleteCurrentBlockIntent(),
            phrases: ["Complete the current block in \(.applicationName)", "Finish this block in \(.applicationName)", "Confirm this block in \(.applicationName)"],
            shortTitle: "Complete Current Block", systemImageName: "checkmark.circle"
        )
        AppShortcut(
            intent: PlanWeekIntent(),
            phrases: ["Plan my week with \(.applicationName)", "Plan my week with Claude in \(.applicationName)", "Start weekly planning in \(.applicationName)"],
            shortTitle: "Plan My Week", systemImageName: "sparkles"
        )
    }
}
