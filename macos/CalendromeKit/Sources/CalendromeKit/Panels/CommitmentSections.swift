// Port of src/gui/app/components/CommitmentSections.tsx: the Goals and
// Habits sections that lead the task panel.

import Foundation

/// The weekly frequency meter: ●●●○ 3/4.
public struct HabitMeter: Sendable, Hashable {
    public var done: Int
    public var target: Int
    /// Dots drawn: the target, capped at 10.
    public var dots: Int
    public var filled: Int
    /// "●●●○"
    public var dotString: String
    /// "3/4": exact even past ten dots.
    public var fraction: String
    /// "3 of 4 this week"
    public var tooltip: String

    public init(done: Int, target: Int) {
        self.done = done
        self.target = target
        dots = max(0, min(target, 10))
        filled = max(0, min(done, dots))
        dotString = String(repeating: Copy.Commitments.dotFilled, count: filled)
            + String(repeating: Copy.Commitments.dotEmpty, count: max(0, dots - filled))
        fraction = "\(done)/\(target)"
        tooltip = Copy.Commitments.meterTooltip(done: done, target: target)
    }

    /// The rail's variant (EnvelopeRail.tsx): filled dots are `min(done, 10)`,
    /// not capped by the target, so an overshoot draws every dot it earned.
    public static func rail(done: Int, target: Int) -> HabitMeter {
        var meter = HabitMeter(done: done, target: target)
        let filled = max(0, min(done, 10))
        meter.filled = filled
        meter.dotString = String(repeating: Copy.Commitments.dotFilled, count: filled)
            + String(repeating: Copy.Commitments.dotEmpty, count: max(0, min(target, 10) - filled))
        return meter
    }
}

public struct GoalItemModel: Sendable, Hashable, Identifiable {
    public var goal: Goal
    public var id: Int { goal.id }
    public var title: String
    public var color: String
    /// Minutes done and asked: the whole bucket for a by-date goal, this week's pour for a refill goal.
    public var doneMinutes: Int
    public var targetMinutes: Int
    /// "4.5h / 10h"
    public var progressLabel: String
    /// Bar fill, 0...1.
    public var fraction: Double
    public var statusLine: String
    /// The date passed with the bucket unfilled: the row and bar read as overspent.
    public var isBehind: Bool
    /// Timeline view: the row drags onto the grid to place a block.
    public var isDraggable: Bool
    /// The block length a drag or pick places: `min_chunk_minutes ?? 60`.
    public var blockMinutes: Int

    public init(goal: Goal, meta: ProjectMeta, canDrag: Bool = false) {
        self.goal = goal
        let p = goal.progress
        title = goal.title
        color = meta.color(of: goal.projectID)
        (doneMinutes, targetMinutes) = p.flavor == .byDate
            ? (p.confirmedMinutes, p.targetMinutes)
            : (p.weekConfirmed, p.weeklyAsk)
        progressLabel = Copy.Commitments.progress(PanelFormat.hours(doneMinutes), PanelFormat.hours(targetMinutes))
        fraction = targetMinutes > 0 ? min(1, Double(doneMinutes) / Double(targetMinutes)) : 0
        isBehind = p.status == .behind
        if p.status == .behind {
            statusLine = Copy.Commitments.behind
        } else if p.neededThisWeek > 0 {
            statusLine = Copy.Commitments.neededThisWeek(PanelFormat.hours(p.neededThisWeek))
        } else if p.status == .complete {
            statusLine = Copy.Commitments.complete
        } else {
            statusLine = Copy.Commitments.funded
        }
        isDraggable = canDrag
        blockMinutes = goal.minChunkMinutes ?? PickerRows.defaultGoalBlockMinutes
    }
}

public struct HabitItemModel: Sendable, Hashable, Identifiable {
    public var score: HabitScore
    public var id: Int { score.habitID }
    public var title: String
    public var color: String
    /// "2 left", nil once the target is met.
    public var remainingLabel: String?
    public var meter: HabitMeter
    /// Timeline view, and still under target: drags onto the grid to place one more.
    public var isDraggable: Bool

    public init(score: HabitScore, meta: ProjectMeta, canDrag: Bool = false) {
        self.score = score
        title = score.title
        color = meta.color(of: score.projectID)
        remainingLabel = score.remaining > 0 ? Copy.Commitments.left(score.remaining) : nil
        meter = HabitMeter(done: score.done, target: score.target)
        isDraggable = canDrag && score.remaining > 0
    }
}

/// Both sections; each is absent when it has no rows.
public struct CommitmentSectionsModel: Sendable, Hashable {
    public var goals: [GoalItemModel]
    public var habits: [HabitItemModel]

    public init(goals: [Goal], habitScores: [HabitScore], meta: ProjectMeta, canDrag: Bool = false) {
        self.goals = goals.map { GoalItemModel(goal: $0, meta: meta, canDrag: canDrag) }
        habits = habitScores.map { HabitItemModel(score: $0, meta: meta, canDrag: canDrag) }
    }

    public var isEmpty: Bool { goals.isEmpty && habits.isEmpty }
    public var showsGoals: Bool { !goals.isEmpty }
    public var showsHabits: Bool { !habits.isEmpty }
    public var goalsHeading: String { Copy.Commitments.goals }
    public var habitsHeading: String { Copy.Commitments.habits }
    /// The count badges beside the headings.
    public var goalCount: Int { goals.count }
    public var habitCount: Int { habits.count }
}
