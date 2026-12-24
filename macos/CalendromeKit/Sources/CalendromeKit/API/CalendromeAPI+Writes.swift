// Mirrors the writes in src/gui/app/api.ts one-to-one. Every route reuses
// the core behind the matching MCP tool (src/gui/mutations.ts); a domain
// guard surfaces as CalendromeAPIError.http(status: 409, message:).
// Timestamps are ISO strings; CanonicalUTC.string(from:) formats a Date.

import Foundation

extension CalendromeAPI {
    // MARK: Placements

    /// POST /api/placements: place a task. `end` defaults to start + the task's duration.
    public func placeTask(taskID: Int, start: String, end: String? = nil) async throws -> PlaceTaskResult {
        try await post("/api/placements", body: PlaceTaskBody(taskID: taskID, start: start, end: end))
    }

    /// POST /api/goal-blocks: one of `durationMinutes` / `end` is required.
    public func placeGoalBlock(
        goalID: Int,
        start: String,
        durationMinutes: Int? = nil,
        end: String? = nil
    ) async throws -> PlaceBlockResult {
        try await post(
            "/api/goal-blocks",
            body: PlaceGoalBlockBody(goalID: goalID, start: start, durationMinutes: durationMinutes, end: end)
        )
    }

    /// POST /api/placements/:id/move: omitting `end` keeps the duration, setting it resizes.
    /// `id` is the placement's time_entry id.
    public func movePlacement(id: Int, start: String, end: String? = nil) async throws -> MovePlacementResult {
        try await post("/api/placements/\(id)/move", body: MoveBody(start: start, end: end))
    }

    /// POST /api/placements/:id/confirm. Idempotent on an already-confirmed entry.
    public func confirmPlacement(
        id: Int,
        actualMinutes: Int? = nil,
        notes: String? = nil
    ) async throws -> ConfirmPlacementResult {
        try await post(
            "/api/placements/\(id)/confirm",
            body: ConfirmPlacementBody(actualMinutes: actualMinutes, notes: notes)
        )
    }

    /// POST /api/placements/:id/skip: deletes the row, returns the span for undo.
    public func skipPlacement(id: Int) async throws -> SkipPlacementResult {
        try await post("/api/placements/\(id)/skip")
    }

    // MARK: Tasks

    /// POST /api/tasks/:id/unplace
    public func unplaceTask(id: Int) async throws -> UnplaceTaskResult {
        try await post("/api/tasks/\(id)/unplace")
    }

    /// POST /api/tasks/:id/complete
    public func completeTask(id: Int) async throws -> TaskResult {
        try await post("/api/tasks/\(id)/complete")
    }

    /// POST /api/tasks/:id/reopen: undo of a complete. `status` must be
    /// `.new`, `.scheduled` or `.inProgress`; the server downgrades
    /// SCHEDULED to NEW when no placement is left.
    public func reopenTask(id: Int, status: TaskStatus) async throws -> TaskResult {
        try await post("/api/tasks/\(id)/reopen", body: ReopenTaskBody(status: status))
    }

    /// POST /api/tasks/:id/snooze: `until` nil clears the snooze.
    public func snoozeTask(id: Int, until: String?) async throws -> TaskResult {
        try await post("/api/tasks/\(id)/snooze", body: SnoozeTaskBody(until: until))
    }

    // MARK: Habit instances (#118)

    /// POST /api/habit-instances/:id/complete
    public func completeHabitInstance(id: Int) async throws -> HabitInstanceResult {
        try await post("/api/habit-instances/\(id)/complete")
    }

    /// POST /api/habit-instances/:id/skip
    public func skipHabitInstance(id: Int) async throws -> HabitInstanceResult {
        try await post("/api/habit-instances/\(id)/skip")
    }

    /// POST /api/habit-instances: 409 when the week already meets the habit's target.
    public func placeHabitInstance(habitID: Int, start: String) async throws -> PlaceHabitInstanceResult {
        try await post("/api/habit-instances", body: PlaceHabitInstanceBody(habitID: habitID, start: start))
    }

    /// POST /api/habit-instances/:id/unplace: hand-placed PLANNED instances only.
    public func unplaceHabitInstance(id: Int) async throws -> UnplaceHabitInstanceResult {
        try await post("/api/habit-instances/\(id)/unplace")
    }

    /// POST /api/habit-instances/:id/move: anywhere inside its local week.
    public func moveHabitInstance(id: Int, start: String, end: String? = nil) async throws -> MoveHabitInstanceResult {
        try await post("/api/habit-instances/\(id)/move", body: MoveBody(start: start, end: end))
    }

    /// POST /api/habit-instances/:id/reopen: undo of a complete or skip.
    public func reopenHabitInstance(id: Int) async throws -> HabitInstanceResult {
        try await post("/api/habit-instances/\(id)/reopen")
    }

    // MARK: Budget view (#106 M2)
    // The GUI API says `week` everywhere, GETs and POSTs alike (#120).

    /// POST /api/assign: `minutes` nil snoozes the envelope for the week.
    public func assignEnvelope(
        envelopeType: EnvelopeType,
        envelopeID: String,
        week: String,
        minutes: Int?,
        note: String? = nil
    ) async throws -> AssignEnvelopeResult {
        try await post(
            "/api/assign",
            body: AssignEnvelopeBody(
                envelopeType: envelopeType,
                envelopeID: envelopeID,
                week: week,
                minutes: minutes,
                note: note
            )
        )
    }

    /// POST /api/pull: omit `from` to fund from unassigned supply, `to`
    /// to release back to it. Undo is the reverse pull.
    public func pullEnvelope(
        week: String,
        from: EnvelopeRef? = nil,
        to: EnvelopeRef? = nil,
        minutes: Int,
        note: String? = nil
    ) async throws -> PullEnvelopeResult {
        try await post(
            "/api/pull",
            body: PullEnvelopeBody(week: week, from: from, to: to, minutes: minutes, note: note)
        )
    }

    // MARK: Week plan: mode, lock, snooze, task-less blocks

    /// POST /api/week-mode: ceilings the mode would scale come back under
    /// `needsConfirmation` untouched; call again naming them in `confirmCeilings`.
    public func setWeekMode(
        week: String,
        mode: WeekMode,
        confirmCeilings: [String]? = nil
    ) async throws -> WeekModeResult {
        try await post(
            "/api/week-mode",
            body: WeekModeBody(week: week, mode: mode, confirmCeilings: confirmCeilings)
        )
    }

    /// POST /api/week-lock: idempotent.
    public func lockWeek(week: String) async throws -> WeekLockResult {
        try await post("/api/week-lock", body: WeekLockBody(week: week))
    }

    /// POST /api/envelope-snooze
    public func snoozeEnvelope(
        envelopeType: EnvelopeType,
        envelopeID: String,
        week: String
    ) async throws -> SnoozeEnvelopeResult {
        try await post(
            "/api/envelope-snooze",
            body: EnvelopeWeekBody(envelopeType: envelopeType, envelopeID: envelopeID, week: week)
        )
    }

    /// POST /api/envelope-unsnooze
    public func unsnoozeEnvelope(
        envelopeType: EnvelopeType,
        envelopeID: String,
        week: String
    ) async throws -> UnsnoozeEnvelopeResult {
        try await post(
            "/api/envelope-unsnooze",
            body: EnvelopeWeekBody(envelopeType: envelopeType, envelopeID: envelopeID, week: week)
        )
    }

    /// POST /api/blocks: a task-less block against a project or goal.
    /// One of `durationMinutes` / `end` is required; a habit is refused (409).
    public func placeBlock(
        envelopeType: EnvelopeType,
        envelopeID: String,
        start: String,
        durationMinutes: Int? = nil,
        end: String? = nil
    ) async throws -> PlaceBlockResult {
        try await post(
            "/api/blocks",
            body: PlaceBlockBody(
                envelopeType: envelopeType,
                envelopeID: envelopeID,
                start: start,
                durationMinutes: durationMinutes,
                end: end
            )
        )
    }
}
