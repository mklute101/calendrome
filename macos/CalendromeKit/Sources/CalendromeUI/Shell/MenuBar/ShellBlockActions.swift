// No React source: the quick actions the menu bar and the notifications
// offer on a `NowPlaying.Block`, resolved to the same Kit plans the
// timeline's hover buttons run (WeekView.tsx confirmPlacement /
// skipPlacement, useTaskActions.ts).

import Foundation
import CalendromeKit

public struct BlockQuickAction: Identifiable, Sendable {
    public enum Kind: String, Sendable, Hashable {
        case confirm, done, complete, skip, snooze
    }

    public enum Effect: Sendable {
        case plan(TimelinePlan)
        case mutation(Mutation)
    }

    public var kind: Kind
    public var title: String
    public var symbol: String
    public var effect: Effect
    /// Distinguishes the snooze presets.
    public var detail: String?
    public var id: String { kind.rawValue + (detail.map { "." + $0 } ?? "") }
}

public enum ShellBlockActions {
    /// `placement-12` → 12
    public static func id(_ blockID: String, prefix: String) -> Int? {
        guard blockID.hasPrefix(prefix) else { return nil }
        return Int(blockID.dropFirst(prefix.count))
    }

    /// - Parameters:
    ///   - week: the unfiltered payload holding the block.
    ///   - tasks: every task (`store.tasks`), for the block's task; the
    ///     payload's own list is the fallback.
    public static func actions(
        for block: NowPlaying.Block, week: WeekPayload?, tasks: [TaskItem]?, now: Date, zone: ViewerZone = .current
    ) -> [BlockQuickAction] {
        guard let week else { return [] }
        var out: [BlockQuickAction] = []
        if let id = id(block.id, prefix: "placement-"),
           let placement = week.placements.first(where: { $0.timeEntryID == id }) {
            if placement.status != .confirmed {
                out.append(BlockQuickAction(
                    kind: .confirm, title: ShellCopy.MenuBar.confirm, symbol: "checkmark.circle",
                    effect: .plan(TimelinePlanner.confirm(placement))
                ))
            }
            let task = placement.taskID.flatMap { taskID in
                (tasks ?? []).first { $0.id == taskID } ?? week.tasks.first { $0.id == taskID }
            }
            if let task, task.status != .complete, task.status != .archived {
                out.append(BlockQuickAction(
                    kind: .complete, title: ShellCopy.MenuBar.complete, symbol: "checkmark.seal",
                    effect: .mutation(TaskFlows.complete(task))
                ))
            }
            if placement.status != .confirmed {
                out.append(BlockQuickAction(
                    kind: .skip, title: ShellCopy.MenuBar.skip, symbol: "forward.end",
                    effect: .plan(TimelinePlanner.skip(placement))
                ))
            }
            if let task, task.status != .complete, task.status != .archived {
                for preset in SnoozePreset.presets(now: now, zone: zone) where preset.until != nil {
                    out.append(BlockQuickAction(
                        kind: .snooze, title: ShellCopy.MenuBar.snooze(preset.label), symbol: "moon.zzz",
                        effect: .mutation(TaskFlows.snooze(task, until: preset.until)), detail: preset.label
                    ))
                }
            }
        } else if let id = id(block.id, prefix: "habit-"),
                  let instance = week.habitInstances.first(where: { $0.id == id }), instance.status == .planned {
            out.append(BlockQuickAction(
                kind: .done, title: ShellCopy.MenuBar.done, symbol: "checkmark.circle",
                effect: .plan(TimelinePlanner.completeHabit(instance))
            ))
            out.append(BlockQuickAction(
                kind: .skip, title: ShellCopy.MenuBar.skip, symbol: "forward.end",
                effect: .plan(TimelinePlanner.skipHabit(instance))
            ))
        }
        return out
    }
}

extension AppStore {
    /// Runs a quick action through the store's write path.
    public func run(_ action: BlockQuickAction) async {
        switch action.effect {
        case .plan(let plan): _ = await run(plan)
        case .mutation(let mutation): _ = await run(mutation)
        }
    }
}
