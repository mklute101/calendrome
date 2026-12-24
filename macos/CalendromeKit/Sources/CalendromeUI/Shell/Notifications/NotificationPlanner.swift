// No React source: which notifications should be pending, as a pure
// function of the week payload and the clock. The scheduler diffs this
// against what the system holds, so a moved block never fires at its
// old time.

import Foundation
import CalendromeKit

public struct NotificationSettings: Sendable, Hashable {
    public var enabled = true
    public var atStart = true
    public var atEnd = true
    /// Minutes before the start that the start notification fires.
    public var leadMinutes = 0
    /// Calendar events are quiet unless this is on; they have their own alerts.
    public var includeMeetings = false
    public var includeHabits = true

    public static let leadChoices = [0, 1, 2, 5, 10, 15]

    public init() {}

    public enum Key {
        public static let enabled = "calendrome-notify-enabled"
        public static let atStart = "calendrome-notify-start"
        public static let atEnd = "calendrome-notify-end"
        public static let leadMinutes = "calendrome-notify-lead"
        public static let includeMeetings = "calendrome-notify-meetings"
        public static let includeHabits = "calendrome-notify-habits"
    }

    @MainActor
    public init(prefs: Prefs) {
        enabled = prefs.bool(Key.enabled, default: true)
        atStart = prefs.bool(Key.atStart, default: true)
        atEnd = prefs.bool(Key.atEnd, default: true)
        leadMinutes = min(60, max(0, prefs.int(Key.leadMinutes) ?? 0))
        includeMeetings = prefs.bool(Key.includeMeetings, default: false)
        includeHabits = prefs.bool(Key.includeHabits, default: true)
    }

    @MainActor
    public func save(to prefs: Prefs) {
        prefs.set(enabled, for: Key.enabled)
        prefs.set(atStart, for: Key.atStart)
        prefs.set(atEnd, for: Key.atEnd)
        prefs.set(leadMinutes, for: Key.leadMinutes)
        prefs.set(includeMeetings, for: Key.includeMeetings)
        prefs.set(includeHabits, for: Key.includeHabits)
    }
}

public enum NotificationCategory: String, Sendable, Hashable, CaseIterable {
    case placementStart = "calendrome.placement.start"
    case placementEnd = "calendrome.placement.end"
    case habitStart = "calendrome.habit.start"
    case habitEnd = "calendrome.habit.end"
    case meeting = "calendrome.meeting"

    /// The buttons, in the order the banner lists them.
    public var actions: [NotificationAction] {
        switch self {
        case .placementStart: [.open, .snooze, .skip]
        case .placementEnd: [.confirm, .skip, .snooze, .open]
        case .habitStart: [.open, .snooze, .skip]
        case .habitEnd: [.done, .skip, .snooze, .open]
        case .meeting: [.open, .snooze]
        }
    }
}

public enum NotificationAction: String, Sendable, Hashable, CaseIterable {
    case confirm = "calendrome.confirm"
    case done = "calendrome.done"
    case skip = "calendrome.skip"
    case snooze = "calendrome.snooze"
    case open = "calendrome.open"

    public static let snoozeMinutes = 10

    public var title: String {
        switch self {
        case .confirm: ShellCopy.Notifications.confirm
        case .done: ShellCopy.Notifications.done
        case .skip: ShellCopy.Notifications.skip
        case .snooze: ShellCopy.Notifications.snooze(Self.snoozeMinutes)
        case .open: ShellCopy.Notifications.open
        }
    }

    /// Open brings the app forward, and so does Skip: it deletes the
    /// block's time entry, and its Undo is a toast in the main window.
    /// Pressed by mistake on a banner (it sits beside Snooze), it must
    /// not happen out of sight. Confirm, Done and Snooze stay in the
    /// background.
    public var opensApp: Bool { self == .open || self == .skip }
    public var isDestructive: Bool { self == .skip }
}

public struct PlannedNotification: Sendable, Hashable, Identifiable {
    public enum Moment: String, Sendable, Hashable { case start, end, snooze }

    /// `calendrome.start.placement-12`: one per block and moment.
    public var id: String
    public var fireDate: Date
    public var title: String
    public var body: String
    public var category: NotificationCategory
    public var blockID: String
    public var moment: Moment

    /// Two notifications that would look and fire the same.
    public var signature: String {
        "\(id)|\(Int(fireDate.timeIntervalSince1970))|\(title)|\(body)|\(category.rawValue)"
    }

    public static let startPrefix = "calendrome.start."
    public static let endPrefix = "calendrome.end."
    public static let snoozePrefix = "calendrome.snooze."

    /// True for the ids the planner owns. A snooze is a one-off the
    /// user asked for and is never diffed away.
    public static func isPlanned(_ id: String) -> Bool {
        id.hasPrefix(startPrefix) || id.hasPrefix(endPrefix)
    }
}

/// What the system reports as pending.
public struct PendingNotification: Sendable, Hashable {
    public var id: String
    public var signature: String

    public init(id: String, signature: String) {
        self.id = id
        self.signature = signature
    }
}

public struct NotificationDiff: Sendable, Hashable {
    public var add: [PlannedNotification]
    public var remove: [String]
    public var isEmpty: Bool { add.isEmpty && remove.isEmpty }
}

public enum NotificationPlanner {
    /// The system keeps a bounded number of pending requests; the
    /// nearest ones matter.
    public static let limit = 48

    /// - Parameter blocks: `NowPlaying.blocks`, already through the
    ///   category view: in the work view a personal block is never announced.
    public static func plan(
        blocks: [NowPlaying.Block],
        now: Date,
        settings: NotificationSettings,
        zone: ViewerZone = .current,
        limit: Int = NotificationPlanner.limit
    ) -> [PlannedNotification] {
        guard settings.enabled else { return [] }
        var out: [PlannedNotification] = []
        for block in blocks {
            switch block.kind {
            case .meeting where !settings.includeMeetings: continue
            case .habit where !settings.includeHabits: continue
            default: break
            }
            let range = "\(Format.time(block.start, zone: zone)) – \(Format.time(block.end, zone: zone))"
            if settings.atStart {
                let fire = block.start.addingTimeInterval(-Double(settings.leadMinutes) * 60)
                if fire > now {
                    out.append(PlannedNotification(
                        id: PlannedNotification.startPrefix + block.id,
                        fireDate: fire,
                        title: block.title,
                        body: ShellCopy.Notifications.startBody(
                            lead: settings.leadMinutes, range: range, duration: Format.duration(block.durationMinutes)
                        ),
                        category: startCategory(block.kind),
                        blockID: block.id, moment: .start
                    ))
                }
            }
            // The end asks "did it happen?": only for what can still be answered.
            if settings.atEnd, block.kind != .meeting, !block.isConfirmed, block.end > now {
                out.append(PlannedNotification(
                    id: PlannedNotification.endPrefix + block.id,
                    fireDate: block.end,
                    title: ShellCopy.Notifications.endTitle(block.title),
                    body: block.kind == .habit ? ShellCopy.Notifications.habitEndBody : ShellCopy.Notifications.endBody,
                    category: block.kind == .habit ? .habitEnd : .placementEnd,
                    blockID: block.id, moment: .end
                ))
            }
        }
        return Array(
            out.sorted { ($0.fireDate, $0.id) < ($1.fireDate, $1.id) }.prefix(limit)
        )
    }

    static func startCategory(_ kind: NowPlaying.Block.Kind) -> NotificationCategory {
        switch kind {
        case .placement: .placementStart
        case .habit: .habitStart
        case .meeting: .meeting
        }
    }

    /// What to add and what to cancel so that pending equals desired.
    /// A changed notification is re-added under its id, which replaces it.
    public static func diff(desired: [PlannedNotification], pending: [PendingNotification]) -> NotificationDiff {
        let wanted = Dictionary(desired.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let held = Dictionary(pending.map { ($0.id, $0.signature) }, uniquingKeysWith: { first, _ in first })
        let remove = pending.map(\.id)
            .filter { PlannedNotification.isPlanned($0) && wanted[$0] == nil }
            .sorted()
        let add = desired.filter { held[$0.id] != $0.signature }
        return NotificationDiff(add: add, remove: remove)
    }

    /// "Snooze 10 min": the same notification again, later, once.
    public static func snoozed(_ original: PlannedNotification, now: Date, minutes: Int = NotificationAction.snoozeMinutes) -> PlannedNotification {
        var copy = original
        copy.id = PlannedNotification.snoozePrefix + original.blockID
        copy.fireDate = now.addingTimeInterval(Double(minutes) * 60)
        copy.moment = .snooze
        return copy
    }
}

/// What a tapped action does, resolved against the current payload.
public enum NotificationEffect: Sendable, Hashable {
    case run(TimelinePlan)
    case snooze
    /// Bring the app forward on the block's week.
    case open(week: String?)
    /// The block is gone (moved, skipped elsewhere): nothing to do.
    case stale
}

public enum NotificationResponder {
    /// - Parameter week: the unfiltered payload of the week holding the block.
    public static func effect(
        action: NotificationAction?, blockID: String, week: WeekPayload?, zone: ViewerZone = .current
    ) -> NotificationEffect {
        let monday = week?.start
        guard let action, action != .open else { return .open(week: monday) }
        if action == .snooze { return .snooze }
        guard let week else { return .stale }
        if let id = ShellBlockActions.id(blockID, prefix: "placement-"),
           let placement = week.placements.first(where: { $0.timeEntryID == id }) {
            switch action {
            case .confirm, .done: return placement.status == .confirmed ? .stale : .run(TimelinePlanner.confirm(placement))
            case .skip: return .run(TimelinePlanner.skip(placement))
            default: return .stale
            }
        }
        if let id = ShellBlockActions.id(blockID, prefix: "habit-"),
           let instance = week.habitInstances.first(where: { $0.id == id }), instance.status == .planned {
            switch action {
            case .confirm, .done: return .run(TimelinePlanner.completeHabit(instance))
            case .skip: return .run(TimelinePlanner.skipHabit(instance))
            default: return .stale
            }
        }
        return .stale
    }
}
