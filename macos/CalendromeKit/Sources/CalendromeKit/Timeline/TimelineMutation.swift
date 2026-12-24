// Port of `runMutation` and the toast undo closures in
// src/gui/app/components/WeekView.tsx: optimistic patch, warn, send,
// toast, and always refetch. Server truth wins: the refetch replaces the
// optimistic overlay on success and rolls it back on failure.

import Foundation

/// What the runner needs from the store that owns the week.
public struct TimelineMutationHooks: Sendable {
    /// Patch the local payload (`applyLocal`).
    public var applyLocal: @Sendable (TimelineOptimisticPatch) async -> Void
    public var show: @Sendable (TimelineToast) async -> Void
    /// True while a write is in flight: pause the freshness poll, as the
    /// SPA does (`usePolling(refetchAll, 2000, dragActive || mutating)`).
    public var setMutating: @Sendable (Bool) async -> Void
    /// Refetch the week, the task panel and the week plan (`refetchAll`).
    public var refetch: @Sendable () async -> Void

    public init(
        applyLocal: @escaping @Sendable (TimelineOptimisticPatch) async -> Void,
        show: @escaping @Sendable (TimelineToast) async -> Void,
        setMutating: @escaping @Sendable (Bool) async -> Void,
        refetch: @escaping @Sendable () async -> Void
    ) {
        self.applyLocal = applyLocal
        self.show = show
        self.setMutating = setMutating
        self.refetch = refetch
    }
}

public enum TimelineMutation {
    /// Runs one plan, in the SPA's order:
    /// 1. apply the optimistic patch, 2. show the overlap warning,
    /// 3. mark mutating, 4. send, 5. toast the result (or the error),
    /// 6. clear mutating, 7. refetch, whatever happened.
    /// Returns the response, nil when the request failed.
    @discardableResult
    public static func run(
        _ plan: TimelinePlan, api: CalendromeAPI, hooks: TimelineMutationHooks
    ) async -> TimelineResponse? {
        if let patch = plan.optimistic { await hooks.applyLocal(patch) }
        if let warning = plan.warning { await hooks.show(warning) }
        await hooks.setMutating(true)
        var response: TimelineResponse?
        do {
            let r = try await plan.request.send(api)
            response = r
            for toast in plan.toasts(for: r) { await hooks.show(toast) }
        } catch {
            await hooks.show(TimelineToast(kind: .error, message: message(of: error)))
        }
        await hooks.setMutating(false)
        await hooks.refetch()
        return response
    }

    /// A toast's Undo: send, then refetch. Throws what the request throws;
    /// nothing is refetched then, as in the SPA.
    public static func undo(
        _ request: TimelineRequest, api: CalendromeAPI, refetch: @Sendable () async -> Void
    ) async throws {
        _ = try await request.send(api)
        await refetch()
    }

    /// `err instanceof Error ? err.message : String(err)`.
    static func message(of error: any Error) -> String {
        (error as? CalendromeAPIError)?.message ?? error.localizedDescription
    }
}
