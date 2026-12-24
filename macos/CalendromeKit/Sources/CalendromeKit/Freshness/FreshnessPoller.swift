// Port of the version-gated poll (#132): src/gui/app/hooks/usePolling.ts.
// UI-free; a store subscribes and refetches on `.changed`.

import Foundation

public enum FreshnessEvent: Sendable, Equatable {
    /// The server's change stamp differs from the last one seen: refetch.
    case changed(stamp: String)
    /// The server started or stopped answering `/api/version`. Not in
    /// usePolling.ts (it swallows the error); here so the app shell can
    /// show or repair a dead server. Sent on transitions only.
    case reachability(Bool)
}

/// Polls `/api/version` and signals when the data changed.
///
/// Same rules as usePolling.ts:
/// - every tick fetches the stamp; a refetch is signalled only when it
///   differs from the last one seen (never on the first);
/// - an unreachable server is not an error: keep polling, the next
///   success resyncs;
/// - `paused` (a drag, an in-flight mutation) skips the check body but
///   keeps the timer, so the first tick after unpausing catches up;
/// - one check at a time: a tick during an in-flight check is dropped;
/// - `checkNow()` is the wake signal (focus / pageshow / visibilitychange
///   in the SPA): call it when the app or window becomes active.
///
/// The SPA runs one poller per view at 2000 ms, each with its own pause.
/// Either do the same (one poller per store) or share one and treat
/// `setPaused` as global.
public actor FreshnessPoller {
    /// The interval every `usePolling` call site passes.
    public static let defaultInterval: Duration = .milliseconds(2000)

    public typealias StampSource = @Sendable () async throws -> String
    public typealias Sleeper = @Sendable (Duration) async throws -> Void

    private let interval: Duration
    private let fetchStamp: StampSource
    private let sleep: Sleeper

    private var lastStamp: String?
    private var reachable: Bool?
    private var paused = false
    private var inflight = false
    private var loop: Task<Void, Never>?
    private var subscribers: [UUID: AsyncStream<FreshnessEvent>.Continuation] = [:]

    public init(
        interval: Duration = FreshnessPoller.defaultInterval,
        sleep: @escaping Sleeper = { try await Task.sleep(for: $0) },
        fetchStamp: @escaping StampSource
    ) {
        self.interval = interval
        self.sleep = sleep
        self.fetchStamp = fetchStamp
    }

    /// Polls `api.fetchVersion()`.
    public init(api: CalendromeAPI, interval: Duration = FreshnessPoller.defaultInterval) {
        self.init(interval: interval) { try await api.fetchVersion().stamp }
    }

    deinit {
        loop?.cancel()
        for continuation in subscribers.values { continuation.finish() }
    }

    /// A stream of events for one consumer. Any number may subscribe; a
    /// stream ends when its consumer stops iterating or the poller goes away.
    public func events() -> AsyncStream<FreshnessEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<FreshnessEvent>.makeStream(bufferingPolicy: .bufferingNewest(8))
        subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        return stream
    }

    /// Starts the timer: one check now, then one per interval. No-op when running.
    public func start() {
        guard loop == nil else { return }
        let interval = interval
        let sleep = sleep
        loop = Task { [weak self] in
            await self?.checkNow()
            while !Task.isCancelled {
                do { try await sleep(interval) } catch { return }
                // A sleeper that ignores cancellation must not buy one more check.
                guard !Task.isCancelled, let self else { return }
                await self.checkNow()
            }
        }
    }

    /// Stops the timer and cancels a check in flight; its answer is
    /// discarded and it reports neither a change nor a dead server. The
    /// last stamp is kept, so a later `start` still detects a change made
    /// in between.
    public func stop() {
        loop?.cancel()
        loop = nil
    }

    public var isRunning: Bool { loop != nil }

    /// Pause during drags and in-flight mutations so a refetch cannot
    /// yank a block out from under the pointer.
    public func setPaused(_ paused: Bool) {
        self.paused = paused
    }

    public var isPaused: Bool { paused }

    /// The last stamp seen, nil before the first successful check.
    public var stamp: String? { lastStamp }

    /// Whether the last check reached the server, nil before the first.
    public var isReachable: Bool? { reachable }

    /// One check, outside the timer. Skipped while paused or while another
    /// check is in flight.
    public func checkNow() async {
        if paused || inflight { return }
        inflight = true
        defer { inflight = false }
        do {
            let stamp = try await fetchStamp()
            // Stopped (or the caller cancelled) while the request was out:
            // the answer is nobody's. The baseline stays, so the next
            // check still sees the change.
            if Task.isCancelled { return }
            setReachable(true)
            if let lastStamp, stamp != lastStamp { emit(.changed(stamp: stamp)) }
            lastStamp = stamp
        } catch {
            // A cancelled request fails too (URLError.cancelled); that is
            // `stop()`, not a dead server.
            if Task.isCancelled || error is CancellationError { return }
            if let error = error as? CalendromeAPIError, error.isCancelled { return }
            // Server unreachable: keep polling; the next success resyncs.
            setReachable(false)
        }
    }

    /// Somebody else's request found the server gone. Recorded without an
    /// event (the caller already knows), so the next successful check
    /// reports `.reachability(true)` as the transition it is.
    public func noteUnreachable() {
        reachable = false
    }

    private func setReachable(_ value: Bool) {
        guard reachable != value else { return }
        reachable = value
        emit(.reachability(value))
    }

    private func emit(_ event: FreshnessEvent) {
        for continuation in subscribers.values { continuation.yield(event) }
    }

    private func removeSubscriber(_ id: UUID) {
        subscribers[id] = nil
    }

    /// Live subscriptions; a stream whose consumer was cancelled drops out.
    var subscriberCount: Int { subscribers.count }
}
