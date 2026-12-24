// Ports tests/gui-clock.test.ts (#199): the now-line and the today column
// must move without a data change. Fake timers become a scripted clock
// whose sleeps the test releases.

import Foundation
import Testing
@testable import CalendromeKit

/// A clock the test drives: `sleep` parks until `advance` passes its deadline.
actor FakeTime {
    private(set) var nowMs: Int
    private var sleepers: [(id: Int, deadline: Int, continuation: CheckedContinuation<Void, any Error>)] = []
    private var cancelled = Set<Int>()
    private var nextID = 0
    private(set) var requested: [Int] = []
    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    init(_ iso: String) {
        nowMs = Int((TL.utc.date(iso)!.timeIntervalSince1970 * 1000).rounded())
    }

    func sleep(_ duration: Duration) async throws {
        let ms = Int(duration.components.seconds) * 1000 + Int(duration.components.attoseconds / 1_000_000_000_000_000)
        let deadline = nowMs + ms
        nextID += 1
        let id = nextID
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
                // Counted only once parked, so `armed` never runs ahead of it.
                requested.append(ms)
                if cancelled.contains(id) {
                    c.resume(throwing: CancellationError())
                } else {
                    sleepers.append((id, deadline, c))
                }
                notify()
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    /// Cancels one sleep: the clock re-arms with a new one right after.
    private func cancel(_ id: Int) {
        cancelled.insert(id)
        for s in sleepers where s.id == id { s.continuation.resume(throwing: CancellationError()) }
        sleepers.removeAll { $0.id == id }
    }

    private func notify() {
        let ready = waiters.filter { requested.count >= $0.count }
        waiters.removeAll { requested.count >= $0.count }
        for w in ready { w.continuation.resume() }
    }

    /// Waits until `sleep` has been called `count` times in total.
    func armed(_ count: Int) async {
        if requested.count >= count { return }
        await withCheckedContinuation { waiters.append((count, $0)) }
    }

    func advance(ms: Int, box: NowBox) {
        nowMs += ms
        box.set(nowMs)
        let due = sleepers.filter { $0.deadline <= nowMs }
        sleepers.removeAll { $0.deadline <= nowMs }
        for s in due { s.continuation.resume() }
    }

    var pending: Int { sleepers.count }

    /// The id of the newest sleep so far.
    var lastSleepID: Int { nextID }

    /// Waits for a sleep that started after sleep `id` and is still
    /// parked: the timer the clock re-armed. Returns its delay.
    func parked(after id: Int) async -> Int? {
        for _ in 0..<1_000_000 {
            if let s = sleepers.last(where: { $0.id > id }) { return s.deadline - nowMs }
            await Task.yield()
        }
        return nil
    }
}

/// The synchronous `now` the clock reads.
final class NowBox: @unchecked Sendable {
    private let lock = NSLock()
    private var ms: Int
    init(_ ms: Int) { self.ms = ms }
    func set(_ value: Int) { lock.withLock { ms = value } }
    var date: Date { lock.withLock { Date(timeIntervalSince1970: Double(ms) / 1000) } }
}

actor TickLog {
    private(set) var ticks: [Date] = []
    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    func append(_ d: Date) {
        ticks.append(d)
        let ready = waiters.filter { ticks.count >= $0.count }
        waiters.removeAll { ticks.count >= $0.count }
        for w in ready { w.continuation.resume() }
    }
    func reached(_ count: Int) async {
        if ticks.count >= count { return }
        await withCheckedContinuation { waiters.append((count, $0)) }
    }
    var iso: [String] { ticks.map(TimelineZone.isoString) }
}

@Suite("Timeline clock (#199)")
struct TimelineClockTests {
    private func make(_ iso: String) async -> (FakeTime, NowBox, TickLog, TimelineClock) {
        let time = FakeTime(iso)
        let box = NowBox(await time.nowMs)
        let log = TickLog()
        let clock = TimelineClock(
            intervalMs: 60_000,
            now: { box.date },
            sleep: { try await time.sleep($0) },
            onTick: { await log.append($0) }
        )
        return (time, box, log, clock)
    }

    @Test("msUntilNextTick aligns to the next multiple of the interval")
    func untilNextTick() throws {
        #expect(TimelineClock.msUntilNextTick(nowMs: 0, intervalMs: 60_000) == 60_000)
        #expect(TimelineClock.msUntilNextTick(nowMs: 59_000, intervalMs: 60_000) == 1_000)
        #expect(TimelineClock.msUntilNextTick(nowMs: 60_000, intervalMs: 60_000) == 60_000)
        #expect(TimelineClock.msUntilNextTick(nowMs: 61_500, intervalMs: 60_000) == 58_500)
        let js = try #require(try Golden.zone("UTC")["msUntilNextTick"] as? [Int])
        #expect([0, 59_000, 60_000, 61_500, 1_792_513_230_500].map {
            TimelineClock.msUntilNextTick(nowMs: $0, intervalMs: 60_000)
        } == js)
    }

    @Test("ticks once a minute with no data changes, on the minute boundary")
    func ticksOnBoundary() async {
        let (time, box, log, clock) = await make("2026-10-20T14:20:30Z")
        await clock.start()
        await time.armed(1)
        #expect(await time.requested == [30_000]) // to :21:00, not a full minute
        await time.advance(ms: 29_000, box: box)
        #expect(await log.ticks.isEmpty) // not yet at :21:00
        await time.advance(ms: 1_000, box: box)
        await log.reached(1)
        #expect(await log.iso == ["2026-10-20T14:21:00.000Z"])
        for n in 2...4 {
            await time.armed(n)
            await time.advance(ms: 60_000, box: box)
            await log.reached(n)
        }
        #expect(await log.ticks.count == 4)
        #expect(await time.requested.prefix(4) == [30_000, 60_000, 60_000, 60_000])
        await clock.stop()
    }

    @Test("ticks immediately on wake, then realigns to the boundary")
    func wakeTicksAndRealigns() async {
        let (time, box, log, clock) = await make("2026-10-20T14:20:30Z")
        await clock.start()
        #expect(await time.parked(after: 0) == 30_000)
        await time.advance(ms: 10_000, box: box) // 14:20:40, a backgrounded window wakes
        var mark = await time.lastSleepID
        await clock.wake()
        #expect(await log.iso == ["2026-10-20T14:20:40.000Z"])
        // Each wake re-arms to the boundary: 20s away, not a full minute.
        #expect(await time.parked(after: mark) == 20_000)
        mark = await time.lastSleepID
        await clock.wake()
        #expect(await time.parked(after: mark) == 20_000)
        mark = await time.lastSleepID
        await clock.wake()
        #expect(await log.ticks.count == 3)
        #expect(await time.parked(after: mark) == 20_000)
        // The boundary tick still lands at :21:00, not 60s after the wake.
        await time.advance(ms: 20_000, box: box)
        await log.reached(4)
        #expect(await log.iso.last == "2026-10-20T14:21:00.000Z")
        await clock.stop()
    }

    @Test("crosses local midnight: the tick after 23:59 reports the next calendar day")
    func crossesMidnight() async throws {
        // 23:59:30 on the 20th in Chicago.
        let (time, box, log, clock) = await make("2026-10-21T04:59:30Z")
        await clock.start()
        await time.armed(1)
        await time.advance(ms: 30_000, box: box)
        await log.reached(1)
        let tick = try #require(await log.ticks.first)
        #expect(TL.chicago.localISODate(tick) == "2026-10-21")
        #expect(TL.chicago.minutesOfDay(tick) == 0)
        // The today column rolls with it (e2e/clock.spec.ts).
        #expect(TL.chicago.localISODate(tick.addingTimeInterval(-1)) == "2026-10-20")
        await clock.stop()
    }

    @Test("stop() clears the timer and the wake signal")
    func stopClears() async {
        let (time, box, log, clock) = await make("2026-10-20T14:20:30Z")
        await clock.start()
        await time.armed(1)
        #expect(await clock.isRunning)
        await clock.stop()
        #expect(await !clock.isRunning)
        await time.advance(ms: 10 * 60_000, box: box)
        await clock.wake()
        #expect(await log.ticks.isEmpty)
    }
}
