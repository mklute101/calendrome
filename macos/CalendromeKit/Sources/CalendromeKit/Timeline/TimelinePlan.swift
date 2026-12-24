// Port of the mutation half of src/gui/app/components/WeekView.tsx:
// onDrop, placeTaskAt / placeGoalAt / placeHabitAt / placeBlockAt,
// confirmPlacement, skipPlacement, completeHabit, skipHabit. Each
// gesture becomes a plan: the exact API request, the optimistic patch,
// the overlap warning, and the toast (with its undo) on success. The
// requests are `APICall`s and the toasts `ToastSpec`s, shared with the
// panels; `PlaceFlows` and the picker reach the placement plans here.

import Foundation

/// The optimistic overlay (`applyLocal`): patch the local payload so a
/// dropped block does not snap back while the POST is in flight. The
/// refetch that follows every mutation is authoritative, and is also the
/// rollback when the server refuses.
public enum TimelineOptimisticPatch: Sendable, Hashable {
    case movePlacement(id: Int, start: String, end: String)
    case resizePlacement(id: Int, end: String, durationMinutes: Int)
    case moveHabit(id: Int, start: String, end: String)

    public func apply(to payload: WeekPayload) -> WeekPayload {
        var out = payload
        switch self {
        case .movePlacement(let id, let start, let end):
            for i in out.placements.indices where out.placements[i].timeEntryID == id {
                out.placements[i].startAt = start
                out.placements[i].endAt = end
            }
        case .resizePlacement(let id, let end, let minutes):
            for i in out.placements.indices where out.placements[i].timeEntryID == id {
                out.placements[i].endAt = end
                out.placements[i].durationMinutes = minutes
            }
        case .moveHabit(let id, let start, let end):
            for i in out.habitInstances.indices where out.habitInstances[i].id == id {
                out.habitInstances[i].startAt = start
                out.habitInstances[i].endAt = end
            }
        }
        return out
    }
}

/// Everything one gesture does, decided before anything is sent.
public struct TimelinePlan: Sendable, Hashable {
    /// How the success toast gets its undo.
    enum Undo: Sendable, Hashable {
        case none
        case request(APICall)
        /// Skip the entry the response created (a goal or task-less block).
        case skipCreatedEntry
        /// Unplace the instance the response created.
        case unplaceCreatedHabit
        /// Re-place the task whose placement the response deleted, if it had one.
        case replaceSkippedTask
    }

    public var request: APICall
    /// Applied before the request is sent.
    public var optimistic: TimelineOptimisticPatch?
    /// Shown before the request is sent: an overlap is mentioned, never refused.
    public var warning: ToastSpec?
    /// The success toast's text.
    public var message: String
    var undo: Undo

    /// The plan as the runnable shape the panels use: the call and the
    /// toasts that follow a success. Drops the optimistic patch and the warning.
    public var mutation: Mutation {
        Mutation(call: request) { [self] in toasts(for: $0) }
    }

    /// The toasts a successful response shows: the result with its undo,
    /// then the server's note when it sent one.
    public func toasts(for response: APICallResult) -> [ToastSpec] {
        var out = [ToastSpec.info(message, undo: undoRequest(for: response))]
        if let note = response.note, !note.isEmpty {
            out.append(.info(note))
        }
        return out
    }

    func undoRequest(for response: APICallResult) -> APICall? {
        switch undo {
        case .none:
            return nil
        case .request(let r):
            return r
        case .skipCreatedEntry:
            guard case .placedBlock(let r) = response else { return nil }
            return .skipPlacement(id: r.entry.id)
        case .unplaceCreatedHabit:
            guard case .placedHabit(let r) = response else { return nil }
            return .unplaceHabitInstance(id: r.instance.id)
        case .replaceSkippedTask:
            guard case .skippedPlacement(let r) = response, let taskID = r.deleted.taskID, taskID != 0 else { return nil }
            return .placeTask(taskID: taskID, start: r.deleted.startAt, end: r.deleted.endAt)
        }
    }
}

public enum TimelinePlanner {
    // MARK: Drops (WeekView.tsx onDrop)

    /// The plan for a drag released at `target`. `days` are the rendered
    /// buckets (`TimelineModel.buckets`). Nil when the target day is not
    /// one of them.
    public static func drop(
        _ source: TimelineDragSource,
        at target: TimelineDropTarget,
        days: [DayBucket],
        zone: ViewerZone = .current
    ) -> TimelinePlan? {
        guard days.indices.contains(target.dayIndex) else { return nil }
        let day = days[target.dayIndex]
        guard let startISO = zone.localDateTimeISO(day.date, minutes: target.startMinutes) else { return nil }
        let when = "\(Format.date(day.date)) \(Format.time(startISO, zone: zone))"
        func warning() -> ToastSpec? { overlapWarning(target, day: day, excludeEntryID: nil, zone: zone) }

        switch source.payload {
        case .move(let p):
            guard let endISO = zone.localDateTimeISO(day.date, minutes: target.startMinutes + target.durationMinutes)
            else { return nil }
            return TimelinePlan(
                // Only the start is sent: the server keeps the duration.
                request: .movePlacement(id: p.timeEntryID, start: startISO),
                optimistic: .movePlacement(id: p.timeEntryID, start: startISO, end: endISO),
                warning: overlapWarning(target, day: day, excludeEntryID: p.timeEntryID, zone: zone),
                message: Copy.Toast.moved(WeekDays.label(p), when: when),
                undo: .request(.movePlacement(id: p.timeEntryID, start: p.startAt, end: p.endAt))
            )
        case .resize(let p):
            // Resize keeps the block's own start instant; only the end
            // moves, computed from that instant (#181), never from the UTC
            // date of `start_at` read as a local day.
            guard let endISO = zone.resizeEndISO(startAt: p.startAt, durationMinutes: target.durationMinutes)
            else { return nil }
            return TimelinePlan(
                request: .movePlacement(id: p.timeEntryID, start: p.startAt, end: endISO),
                optimistic: .resizePlacement(id: p.timeEntryID, end: endISO, durationMinutes: target.durationMinutes),
                warning: nil,
                message: Copy.Toast.resized(WeekDays.label(p), minutes: target.durationMinutes),
                undo: .request(.movePlacement(id: p.timeEntryID, start: p.startAt, end: p.endAt))
            )
        case .moveHabit(let hi):
            // The server re-enforces the habit's week edge (409).
            guard let endISO = zone.localDateTimeISO(day.date, minutes: target.startMinutes + target.durationMinutes)
            else { return nil }
            return TimelinePlan(
                request: .moveHabitInstance(id: hi.id, start: startISO),
                optimistic: .moveHabit(id: hi.id, start: startISO, end: endISO),
                warning: overlapWarning(target, day: day, excludeEntryID: hi.timeEntryID, zone: zone),
                message: Copy.Toast.moved(hi.habitTitle, when: when),
                undo: .request(.moveHabitInstance(id: hi.id, start: hi.startAt))
            )
        case .place(let task):
            return place(.task(task), startISO: startISO, when: when, durationMinutes: target.durationMinutes, warning: warning())
        case .placeGoal(let goal):
            return place(.goal(goal), startISO: startISO, when: when, durationMinutes: target.durationMinutes, warning: warning())
        case .placeHabit(let habit):
            return place(.habit(habit), startISO: startISO, when: when, durationMinutes: target.durationMinutes, warning: warning())
        case .placeBlock(let type, let id, let title, _):
            return placeBlock(
                envelopeType: type, envelopeID: id, title: title, startISO: startISO, when: when,
                durationMinutes: target.durationMinutes, warning: warning()
            )
        }
    }

    // MARK: Picks (WeekView.tsx onPickTask / onPickGoal / onPickHabit / onPickProject)

    /// The plan for a row picked in the empty-slot picker: the same
    /// placement a drop makes, at the clicked slot, at the row's own length.
    public static func pick(
        _ item: PickerRow.Item,
        at anchor: TimelinePickerAnchor,
        days: [DayBucket],
        zone: ViewerZone = .current
    ) -> TimelinePlan? {
        // The anchor must belong to these days: a picker left open across a
        // week change would otherwise place in the week that was left.
        guard days.indices.contains(anchor.dayIndex), days[anchor.dayIndex].date == anchor.slot.day else { return nil }
        let target = anchor.target(durationMinutes: item.durationMinutes)
        return place(
            item, at: anchor.slot,
            warning: overlapWarning(target, day: days[anchor.dayIndex], excludeEntryID: nil, zone: zone)
        )
    }

    /// A picked or dropped row placed at a slot, with no grid to check for
    /// overlaps (`PlaceFlows`).
    public static func place(
        _ item: PickerRow.Item, at slot: PlaceSlot, durationMinutes: Int? = nil, warning: ToastSpec? = nil
    ) -> TimelinePlan {
        place(
            item, startISO: slot.startISO, when: "\(slot.dayLabel) \(slot.timeLabel)",
            durationMinutes: durationMinutes ?? item.durationMinutes, warning: warning
        )
    }

    // MARK: Block actions

    /// The plan for a block's hover button.
    public static func action(_ action: TimelineBlockAction, on block: TimelineBlock) -> TimelinePlan? {
        switch (action, block.source) {
        case (.confirm, .placement(let p)): confirm(p)
        case (.skip, .placement(let p)): skip(p)
        case (.completeHabit, .habit(let hi)): completeHabit(hi)
        case (.skipHabit, .habit(let hi)): skipHabit(hi)
        default: nil
        }
    }

    public static func confirm(_ p: Placement) -> TimelinePlan {
        TimelinePlan(
            request: .confirmPlacement(id: p.timeEntryID), optimistic: nil, warning: nil,
            message: Copy.Toast.confirmed(WeekDays.label(p)), undo: .none
        )
    }

    /// Skip deletes the row; undo re-places the task at the deleted span.
    /// A goal or task-less block has no task, so no undo.
    public static func skip(_ p: Placement) -> TimelinePlan {
        TimelinePlan(
            request: .skipPlacement(id: p.timeEntryID), optimistic: nil, warning: nil,
            message: Copy.Toast.skipped(WeekDays.label(p)), undo: .replaceSkippedTask
        )
    }

    /// Habit done/skip (#118) mirror confirm/skip; both undo via reopen.
    public static func completeHabit(_ hi: HabitInstance) -> TimelinePlan {
        TimelinePlan(
            request: .completeHabitInstance(id: hi.id), optimistic: nil, warning: nil,
            message: Copy.Toast.habitDone(hi.habitTitle), undo: .request(.reopenHabitInstance(id: hi.id))
        )
    }

    public static func skipHabit(_ hi: HabitInstance) -> TimelinePlan {
        TimelinePlan(
            request: .skipHabitInstance(id: hi.id), optimistic: nil, warning: nil,
            message: Copy.Toast.skipped(hi.habitTitle), undo: .request(.reopenHabitInstance(id: hi.id))
        )
    }

    // MARK: Placement plans (WeekView.tsx placeTaskAt / placeGoalAt / placeHabitAt / placeBlockAt)

    static func place(
        _ item: PickerRow.Item, startISO: String, when: String, durationMinutes: Int, warning: ToastSpec?
    ) -> TimelinePlan {
        switch item {
        case .task(let task):
            TimelinePlan(
                // No end: the server uses the task's own duration.
                request: .placeTask(taskID: task.id, start: startISO),
                optimistic: nil, warning: warning,
                message: Copy.Toast.placed(task.title, when: when),
                undo: .request(.unplaceTask(id: task.id))
            )
        case .goal(let goal):
            TimelinePlan(
                request: .placeGoalBlock(goalID: goal.id, start: startISO, durationMinutes: durationMinutes),
                optimistic: nil, warning: warning,
                message: Copy.Toast.placed(goal.title, when: when),
                undo: .skipCreatedEntry
            )
        case .habit(let habit):
            TimelinePlan(
                request: .placeHabitInstance(habitID: habit.habitID, start: startISO),
                optimistic: nil, warning: warning,
                message: Copy.Toast.placed(habit.title, when: when),
                undo: .unplaceCreatedHabit
            )
        case .project(let project):
            placeBlock(
                envelopeType: .project, envelopeID: project.projectID, title: project.name,
                startISO: startISO, when: when, durationMinutes: durationMinutes, warning: warning
            )
        }
    }

    /// A task-less block against a project or goal; undo skips it.
    static func placeBlock(
        envelopeType: EnvelopeType, envelopeID: String, title: String, startISO: String, when: String,
        durationMinutes: Int, warning: ToastSpec?
    ) -> TimelinePlan {
        TimelinePlan(
            request: .placeBlock(
                envelopeType: envelopeType, envelopeID: envelopeID, start: startISO, durationMinutes: durationMinutes
            ),
            optimistic: nil, warning: warning,
            message: Copy.Toast.placedBlock(title, when: when),
            undo: .skipCreatedEntry
        )
    }

    /// WeekView.tsx `warnOverlap`: checked against the day as it was
    /// rendered, before the optimistic patch.
    static func overlapWarning(
        _ target: TimelineDropTarget, day: DayBucket, excludeEntryID: Int?, zone: ViewerZone
    ) -> ToastSpec? {
        WeekDays.findOverlap(
            in: day, startMin: target.startMinutes, endMin: target.startMinutes + target.durationMinutes,
            excludeEntryID: excludeEntryID, zone: zone
        ).map { ToastSpec(kind: .warn, message: Copy.Toast.overlaps($0)) }
    }
}
