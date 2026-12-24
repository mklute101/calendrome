// Port of the inline block actions of src/gui/app/components/WeekView.tsx:
// confirmPlacement, skipPlacement, completeHabit, skipHabit.

import Foundation

public enum BlockFlows {
    /// Confirm a placement: no undo.
    public static func confirm(_ placement: Placement) -> PanelMutation {
        let label = CompactGrid.placementLabel(taskTitle: placement.taskTitle, goalTitle: placement.goalTitle, notes: placement.notes)
        return PanelMutation(call: .confirmPlacement(id: placement.timeEntryID), toast: .info(Copy.Toast.confirmed(label)))
    }

    /// Skip a placement: undo re-places the task at the deleted span. A
    /// task-less block has nothing to re-place, so it offers no undo.
    public static func skip(_ placement: Placement) -> PanelMutation {
        let label = CompactGrid.placementLabel(taskTitle: placement.taskTitle, goalTitle: placement.goalTitle, notes: placement.notes)
        return PanelMutation(call: .skipPlacement(id: placement.timeEntryID)) { result in
            var undo: APICall?
            if case let .skippedPlacement(skipped) = result, let taskID = skipped.deleted.taskID, taskID != 0 {
                undo = .placeTask(taskID: taskID, start: skipped.deleted.startAt, end: skipped.deleted.endAt)
            }
            return [.info(Copy.Toast.skipped(label), undo: undo)]
        }
    }

    /// Mark a habit instance done; undo reopens it.
    public static func complete(_ instance: HabitInstance) -> PanelMutation {
        PanelMutation(
            call: .completeHabitInstance(id: instance.id),
            toast: .info(Copy.Toast.habitDone(instance.habitTitle), undo: .reopenHabitInstance(id: instance.id))
        )
    }

    /// Skip a habit instance; undo reopens it (the server re-inserts the entry at the scheduled slot).
    public static func skip(_ instance: HabitInstance) -> PanelMutation {
        PanelMutation(
            call: .skipHabitInstance(id: instance.id),
            toast: .info(Copy.Toast.skipped(instance.habitTitle), undo: .reopenHabitInstance(id: instance.id))
        )
    }
}
