// The version-gated poll (#132), rule by rule, against a scripted stamp
// source: src/gui/app/hooks/usePolling.ts.

import Foundation
import Testing
@testable import CalendromeKit

/// A stamp source the test scripts: set the stamp, or make it fail.
actor StampScript {
    struct Down: Error {}
    private var stamp: String? = "1-0"
    private(set) var fetches = 0
    private var gate: CheckedContinuation<Void, Never>?
    private var holding = false

    func set(_ stamp: String?) { self.stamp = stamp }

    /// Makes the next fetch wait until `release()`.
    func hold() { holding = true }

    func release() {
        holding = false
        gate?.resume()
        gate = nil
    }

    func fetch() async throws -> String {
        fetches += 1
        if holding {
            await withCheckedContinuation { gate = $0 }
        }
        guard let stamp else { throw Down() }
        return stamp
    }
}

/// Collects a poller's events for assertions.
actor EventLog {
    private(set) var events: [FreshnessEvent] = []
    func append(_ event: FreshnessEvent) { events.append(event) }
    var changes: [String] {
        events.compactMap { if case .changed(let stamp) = $0 { stamp } else { nil } }
    }
}

@Suite("Freshness polling")
struct FreshnessTests {
    private func makePoller(_ script: StampScript) -> FreshnessPoller {
        FreshnessPoller { try await script.fetch() }
    }

    /// Subscribes and returns the log plus the task draining the stream.
    private func record(_ poller: FreshnessPoller) async -> (EventLog, Task<Void, Never>) {
        let log = EventLog()
        let stream = await poller.events()
        let task = Task { for await event in stream { await log.append(event) } }
        return (log, task)
    }

    /// Lets the draining task catch up with everything already yielded.
    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(20))
    }

    @Test("the SPA's cadence is the default")
    func defaultInterval() {
        #expect(FreshnessPoller.defaultInterval == .milliseconds(2000))
    }

    @Test("the first stamp is a baseline, not a change")
    func firstCheckDoesNotSignal() async {
        let script = StampScript()
        let poller = makePoller(script)
        let (log, task) = await record(poller)
        await poller.checkNow()
        await poller.checkNow()
        await settle()
        #expect(await log.changes.isEmpty)
        #expect(await poller.stamp == "1-0")
        #expect(await script.fetches == 2)
        task.cancel()
    }

    @Test("a different stamp signals exactly once")
    func changeSignalsOnce() async {
        let script = StampScript()
        let poller = makePoller(script)
        let (log, task) = await record(poller)
        await poller.checkNow()
        await script.set("2-0")
        await poller.checkNow()
        await poller.checkNow() // same stamp again: nothing new
        await script.set("2-7")
        await poller.checkNow()
        await settle()
        #expect(await log.changes == ["2-0", "2-7"])
        task.cancel()
    }

    @Test("paused skips the check; unpausing catches up on the next tick")
    func pauseDefersTheSignal() async {
        let script = StampScript()
        let poller = makePoller(script)
        let (log, task) = await record(poller)
        await poller.checkNow()
        await poller.setPaused(true)
        await script.set("2-0")
        await poller.checkNow()
        await poller.checkNow()
        await settle()
        #expect(await script.fetches == 1) // no request while paused
        #expect(await log.changes.isEmpty)
        #expect(await poller.stamp == "1-0") // baseline kept, so the change is not lost

        await poller.setPaused(false)
        await poller.checkNow()
        await settle()
        #expect(await log.changes == ["2-0"])
        task.cancel()
    }

    @Test("an unreachable server is not a change; the next success resyncs")
    func unreachableThenBack() async {
        let script = StampScript()
        let poller = makePoller(script)
        let (log, task) = await record(poller)
        await poller.checkNow()
        await script.set(nil)
        await poller.checkNow()
        await poller.checkNow()
        #expect(await poller.isReachable == false)
        #expect(await poller.stamp == "1-0")

        // Back with the same data: reachable again, nothing to refetch.
        await script.set("1-0")
        await poller.checkNow()
        // Back with new data (a restart that wrote): refetch.
        await script.set(nil)
        await poller.checkNow()
        await script.set("3-0")
        await poller.checkNow()
        await settle()
        #expect(await log.events == [
            .reachability(true), .reachability(false), .reachability(true),
            .reachability(false), .reachability(true), .changed(stamp: "3-0"),
        ])
        task.cancel()
    }

    @Test("a server that is down from the start reports unreachable, then baselines")
    func downFromTheStart() async {
        let script = StampScript()
        await script.set(nil)
        let poller = makePoller(script)
        let (log, task) = await record(poller)
        await poller.checkNow()
        #expect(await poller.isReachable == false)
        #expect(await poller.stamp == nil)
        await script.set("5-0")
        await poller.checkNow()
        await settle()
        #expect(await log.events == [.reachability(false), .reachability(true)])
        task.cancel()
    }

    @Test("a check that overlaps an in-flight one is dropped")
    func inflightGuard() async {
        let script = StampScript()
        let poller = makePoller(script)
        await script.hold()
        let first = Task { await poller.checkNow() }
        // Wait until the first check is parked inside the fetch.
        while await script.fetches == 0 { await Task.yield() }
        await poller.checkNow() // dropped: one already in flight
        #expect(await script.fetches == 1)
        await script.release()
        await first.value
        await poller.checkNow()
        #expect(await script.fetches == 2)
    }

    @Test("every subscriber hears a change")
    func multipleSubscribers() async {
        let script = StampScript()
        let poller = makePoller(script)
        let (a, taskA) = await record(poller)
        let (b, taskB) = await record(poller)
        await poller.checkNow()
        await script.set("2-0")
        await poller.checkNow()
        await settle()
        #expect(await a.changes == ["2-0"])
        #expect(await b.changes == ["2-0"])
        taskA.cancel()
        taskB.cancel()
    }

    @Test("start checks at once, then on every interval; stop ends it")
    func timerLoop() async throws {
        let script = StampScript()
        let poller = FreshnessPoller(interval: .milliseconds(15)) { try await script.fetch() }
        let (log, task) = await record(poller)
        await poller.start()
        await poller.start() // idempotent
        #expect(await poller.isRunning)
        try await Task.sleep(for: .milliseconds(60))
        await script.set("2-0")
        try await Task.sleep(for: .milliseconds(80))
        #expect(await log.changes == ["2-0"])
        #expect(await script.fetches >= 3)

        await poller.stop()
        #expect(await poller.isRunning == false)
        try await Task.sleep(for: .milliseconds(30))
        let after = await script.fetches
        try await Task.sleep(for: .milliseconds(60))
        #expect(await script.fetches == after)

        // A change made while stopped is still caught after a restart.
        await script.set("3-0")
        await poller.start()
        try await Task.sleep(for: .milliseconds(60))
        #expect(await log.changes == ["2-0", "3-0"])
        await poller.stop()
        task.cancel()
    }

    @Test("the api-backed poller reads the stamp from /api/version")
    func pollsVersionEndpoint() async throws {
        let transport = StubTransport { request in
            #expect(request.url?.path == "/api/version")
            return HTTPResponse(status: 200, body: Data(#"{"db":"/x.db","stamp":"7-1"}"#.utf8))
        }
        let poller = FreshnessPoller(api: makeAPI(transport))
        await poller.checkNow()
        #expect(await poller.stamp == "7-1")
        #expect(await poller.isReachable == true)
        #expect(await transport.requests.count == 1)
    }

    @Test("FetchSequence drops a stale response")
    func fetchSequence() {
        var sequence = FetchSequence()
        let first = sequence.begin()
        #expect(sequence.isCurrent(first))
        let second = sequence.begin()
        #expect(!sequence.isCurrent(first)) // the slow first response must be dropped
        #expect(sequence.isCurrent(second))
    }
}
