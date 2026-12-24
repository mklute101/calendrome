// Port of src/gui/app/lib/clock.ts and hooks/useNow.ts (#199): the wall
// clock behind the now-line, the today column and the overdue cues. A
// tick on every minute boundary plus an immediate one on wake. It knows
// nothing about data polling; the two stay independent.

import Foundation

public actor TimelineClock {
    public typealias Sleeper = @Sendable (Duration) async throws -> Void

    /// clock.ts `msUntilNextTick`: milliseconds until the next multiple of
    /// `intervalMs` after `nowMs`.
    public static func msUntilNextTick(nowMs: Int, intervalMs: Int) -> Int {
        let rem = nowMs % intervalMs
        return rem == 0 ? intervalMs : intervalMs - rem
    }

    private let intervalMs: Int
    private let now: @Sendable () -> Date
    private let sleep: Sleeper
    private let onTick: @Sendable (Date) async -> Void
    private var loop: Task<Void, Never>?
    private var generation = 0

    /// - Parameters:
    ///   - intervalMs: tick cadence; ticks align to multiples of it.
    ///   - onTick: receives the current time. The first tick fires at the
    ///     next boundary, not immediately: the caller already has a fresh
    ///     `now` from its first render.
    public init(
        intervalMs: Int = 60_000,
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping Sleeper = { try await Task.sleep(for: $0) },
        onTick: @escaping @Sendable (Date) async -> Void
    ) {
        self.intervalMs = intervalMs
        self.now = now
        self.sleep = sleep
        self.onTick = onTick
    }

    deinit {
        loop?.cancel()
    }

    public var isRunning: Bool { loop != nil }

    public func start() {
        guard loop == nil else { return }
        arm()
    }

    public func stop() {
        generation += 1
        loop?.cancel()
        loop = nil
    }

    /// The wake signal (`focus` / `pageshow` / `visibilitychange` in the
    /// SPA): tick now, then realign to the boundary. Call it when the app
    /// or window becomes active. Does nothing once stopped.
    public func wake() async {
        guard loop != nil else { return }
        await onTick(now())
        guard loop != nil else { return }
        loop?.cancel()
        arm()
    }

    private func nowMs() -> Int {
        Int((now().timeIntervalSince1970 * 1000).rounded(.down))
    }

    // Re-armed each tick, not a fixed interval: a late wake-up realigns to
    // the boundary instead of drifting for the rest of the session.
    private func arm() {
        generation += 1
        let mine = generation
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let delay = await self.nextDelay()
                do {
                    try await self.sleep(.milliseconds(delay))
                } catch {
                    return
                }
                guard await self.tick(generation: mine) else { return }
            }
        }
    }

    private func nextDelay() -> Int {
        Self.msUntilNextTick(nowMs: nowMs(), intervalMs: intervalMs)
    }

    private func tick(generation mine: Int) async -> Bool {
        guard mine == generation, loop != nil else { return false }
        await onTick(now())
        return mine == generation && loop != nil
    }
}
