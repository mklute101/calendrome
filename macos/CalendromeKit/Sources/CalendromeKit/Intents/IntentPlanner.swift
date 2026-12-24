// No React source: what the App Intents (Shortcuts, Spotlight, Siri)
// resolve their parameters with. Every write is one of the UI's own
// plans (`TimelinePlanner`), so an intent can do nothing a click cannot.

import Foundation

public enum IntentPlanner {
    /// A block is never shorter than the grid's snap or longer than a day's work.
    public static let durationRange = 15...720

    // MARK: Parameters

    /// The start an intent places at: the asked time snapped to the grid's
    /// 15 minutes, or with none asked the next quarter hour from `now`.
    public static func start(_ requested: Date?, now: Date) -> Date {
        let step = Double(TimelineGeometry.snapMinutes * 60)
        if let requested {
            return Date(timeIntervalSince1970: (requested.timeIntervalSince1970 / step).rounded() * step)
        }
        return Date(timeIntervalSince1970: (now.timeIntervalSince1970 / step).rounded(.up) * step)
    }

    /// The slot a plan takes: the local day and the instant, as the SPA writes it.
    public static func slot(_ start: Date, zone: ViewerZone = .current) -> PlaceSlot {
        PlaceSlot(day: zone.localISODate(start), startISO: ViewerZone.isoString(start), zone: zone)
    }

    /// Minutes for a block: snapped to 15 and kept inside `durationRange`;
    /// nil, zero or nonsense takes the row's own default.
    public static func duration(_ minutes: Double?, fallback: Int) -> Int {
        guard let minutes, minutes.isFinite, minutes > 0 else { return fallback }
        let snap = Double(TimelineGeometry.snapMinutes)
        let snapped = Int((minutes / snap).rounded()) * TimelineGeometry.snapMinutes
        return min(durationRange.upperBound, max(durationRange.lowerBound, snapped))
    }

    // MARK: Entities (the empty-slot picker's own rows)

    /// Tasks "Place Task" offers: NEW and IN_PROGRESS ones of the view,
    /// in the panel's order, narrowed like the picker's search.
    public static func taskRows(
        tasks: [TaskItem], meta: ProjectMeta, view: CategoryView = .work, query: String = ""
    ) -> [PickerRow] {
        PickerRows.rows(
            tasks: TaskSorting.visibleTasks(tasks, meta: meta, view: view),
            goals: [], habits: [], meta: meta, query: query
        )
    }

    /// What "Block Time" can hold time against: the week's goals, then
    /// one row per project of the view.
    public static func blockRows(
        week: WeekPayload, meta: ProjectMeta, view: CategoryView = .work, query: String = ""
    ) -> [PickerRow] {
        PickerRows.rows(
            tasks: [], goals: view.filter(week, meta: meta).goals, habits: [], meta: meta, query: query,
            projects: PickerRows.blockProjects(meta: meta, view: view)
        )
    }

    /// The rows with these keys (`t-21`, `g-3`, `p-ACME`), in the order asked.
    public static func rows(withKeys keys: [String], in rows: [PickerRow]) -> [PickerRow] {
        keys.compactMap { key in rows.first { $0.key == key } }
    }

    // MARK: Writes

    /// Places a picker row: a task at its own length, a goal or project
    /// block at `durationMinutes` (the row's default when nil).
    public static func place(
        _ row: PickerRow, start: Date?, durationMinutes: Double? = nil, now: Date, zone: ViewerZone = .current
    ) -> Mutation {
        let slot = slot(self.start(start, now: now), zone: zone)
        return TimelinePlanner.place(
            row.item, at: slot, durationMinutes: duration(durationMinutes, fallback: row.durationMinutes)
        ).mutation
    }

    public enum CompleteOutcome: Sendable {
        /// The block's own hover action: confirm a placement, complete a habit.
        case run(Mutation, title: String)
        /// Why there is nothing to do, as a sentence.
        case unavailable(String)
    }

    /// "Complete current block": the confirm button of the block the
    /// clock is in. A meeting has no such button on the timeline either.
    public static func completeCurrent(
        week: WeekPayload, meta: ProjectMeta, view: CategoryView = .work, now: Date, zone: ViewerZone = .current
    ) -> CompleteOutcome {
        let playing = NowPlaying(week: week, meta: meta, view: view, now: now, zone: zone)
        guard let current = playing.current else { return .unavailable(Copy.Intent.nothingToComplete) }
        switch current.kind {
        case .placement:
            guard let placement = week.placements.first(where: { "placement-\($0.timeEntryID)" == current.id }) else {
                return .unavailable(Copy.Intent.nothingToComplete)
            }
            if placement.status == .confirmed { return .unavailable(Copy.Intent.alreadyConfirmed(current.title)) }
            return .run(TimelinePlanner.confirm(placement).mutation, title: current.title)
        case .habit:
            guard let instance = week.habitInstances.first(where: { "habit-\($0.id)" == current.id }) else {
                return .unavailable(Copy.Intent.nothingToComplete)
            }
            return .run(TimelinePlanner.completeHabit(instance).mutation, title: current.title)
        case .meeting:
            return .unavailable(Copy.Intent.meetingNotCompletable(current.title))
        }
    }

    // MARK: Spoken results

    /// "Deep work, 25m left, until 3:00 PM."
    public static func nowSummary(_ playing: NowPlaying) -> String {
        guard let current = playing.current, let detail = playing.currentDetail else { return Copy.Intent.nothingOn }
        return Copy.Intent.nowOn(current.title, detail, until: Format.time(current.end, zone: playing.zone))
    }

    /// "Next is Standup at 2:00 PM."
    public static func nextSummary(_ playing: NowPlaying) -> String {
        guard let next = playing.next else { return Copy.Intent.nothingNext }
        let time = Format.time(next.start, zone: playing.zone)
        if playing.nextIsToday { return Copy.Intent.next(next.title, time) }
        return Copy.Intent.nextLater(next.title, Format.dayName(playing.zone.localISODate(next.start)), time)
    }

    /// The toast a finished write shows, as the sentence an intent says.
    public static func spoken(_ toasts: [ToastSpec]) -> String {
        toasts.map(\.message).joined(separator: " ")
    }
}
