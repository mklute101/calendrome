// Replaces hooks/useNow.ts (#199): the one wall clock every view reads.
// Kit's TimelineClock ticks on each minute boundary and on wake; this
// publishes the tick to SwiftUI and turns a date change into an event.

import Foundation
import Observation
import CalendromeKit

/// Where "now" comes from. Never `Date()` in a view body: read `AppClock`.
public struct ClockSource: Sendable {
    public var now: @Sendable () -> Date

    public init(now: @escaping @Sendable () -> Date) {
        self.now = now
    }

    public static let system = ClockSource { Date() }

    /// Frozen: snapshots and tests.
    public static func fixed(_ date: Date) -> ClockSource {
        ClockSource { date }
    }

    /// Starts at `pinned` and runs at real speed from the moment of the call.
    public static func shifted(to pinned: Date) -> ClockSource {
        let offset = pinned.timeIntervalSince(Date())
        return ClockSource { Date().addingTimeInterval(offset) }
    }

    public static let environmentKey = "CALENDROME_APP_NOW"

    /// `CALENDROME_APP_NOW`: an ISO timestamp (the clock starts there and
    /// runs) or an offset `-3d` / `+2h` / `-90m`, the forms the server
    /// takes for `CALENDROME_NOW`. Unset or unparseable is the system clock.
    public static func environment(
        _ environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> ClockSource {
        guard let raw = environment[environmentKey]?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else {
            return .system
        }
        return parse(raw) ?? .system
    }

    static func parse(_ raw: String) -> ClockSource? {
        if let offset = parseOffset(raw) {
            return ClockSource { Date().addingTimeInterval(offset) }
        }
        if let date = ViewerZone.current.date(raw) {
            return .shifted(to: date)
        }
        return nil
    }

    /// `-3d`, `+2h`, `-90m` in seconds.
    static func parseOffset(_ raw: String) -> TimeInterval? {
        guard let sign = raw.first, sign == "+" || sign == "-", let unit = raw.last,
              let amount = Double(raw.dropFirst().dropLast())
        else { return nil }
        let seconds: Double
        switch unit {
        case "d": seconds = 86_400
        case "h": seconds = 3_600
        case "m": seconds = 60
        default: return nil
        }
        return (sign == "-" ? -1 : 1) * amount * seconds
    }
}

@MainActor
@Observable
public final class AppClock {
    /// Changes once a minute (and on wake). Read it for the now-line.
    public private(set) var now: Date
    /// The viewer's local day, `YYYY-MM-DD`. Changes only at local
    /// midnight, so a view that reads just this does not redraw each minute.
    public private(set) var today: String
    /// The Monday of the week holding `today`.
    public private(set) var currentMonday: String

    /// The viewer's zone. With `followsSystemZone` it changes when the
    /// Mac's does (a flight, "Set time zone automatically"): the app
    /// lives in the menu bar for days, and the widgets, a separate
    /// process, already show the new zone.
    public private(set) var zone: ViewerZone
    public let source: ClockSource
    public let followsSystemZone: Bool

    @ObservationIgnored private var ticker: TimelineClock?
    @ObservationIgnored private var dayObservers: [@MainActor (String) -> Void] = []
    @ObservationIgnored private var zoneObservers: [@MainActor (ViewerZone) -> Void] = []
    @ObservationIgnored private var zoneToken: (any NSObjectProtocol)?

    /// - Parameter followsSystemZone: false pins `zone` (tests, snapshots,
    ///   the demo's New York).
    public init(source: ClockSource = .system, zone: ViewerZone = .current, followsSystemZone: Bool = false) {
        self.source = source
        self.zone = zone
        self.followsSystemZone = followsSystemZone
        let now = source.now()
        self.now = now
        today = zone.localISODate(now)
        currentMonday = zone.monday(of: now)
        if followsSystemZone {
            zoneToken = NotificationCenter.default.addObserver(
                forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    NSTimeZone.resetSystemTimeZone()
                    self?.setZone(ViewerZone(.current))
                }
            }
        }
    }

    /// Runs `body` whenever the viewer's zone changes, with the new zone.
    public func onZoneChange(_ body: @escaping @MainActor (ViewerZone) -> Void) {
        zoneObservers.append(body)
    }

    /// The viewer moved to another zone: the same instant is another
    /// wall-clock time, maybe another day or week. Day observers run
    /// whether or not the date changed, because every block's position
    /// did.
    public func setZone(_ zone: ViewerZone) {
        guard zone != self.zone else { return }
        self.zone = zone
        let date = source.now()
        now = date
        today = zone.localISODate(date)
        let monday = zone.monday(of: date)
        if monday != currentMonday { currentMonday = monday }
        for observer in zoneObservers { observer(zone) }
        for observer in dayObservers { observer(today) }
    }

    /// Starts the minute tick. Idempotent.
    public func start() {
        guard ticker == nil else { return }
        let source = source
        let ticker = TimelineClock(now: source.now) { [weak self] date in
            await self?.tick(date)
        }
        self.ticker = ticker
        Task { await ticker.start() }
    }

    public func stop() {
        guard let ticker else { return }
        self.ticker = nil
        Task { await ticker.stop() }
    }

    /// Call when the app or a window becomes active, and after the Mac
    /// wakes: ticks immediately, then realigns to the minute.
    public func wake() async {
        if let ticker {
            await ticker.wake()
        } else {
            tick(source.now())
        }
    }

    /// Runs `body` whenever the local day changes (midnight, or a wake on
    /// a later day), with the new day.
    public func onDayChange(_ body: @escaping @MainActor (String) -> Void) {
        dayObservers.append(body)
    }

    /// One tick. Public so a test or a script can advance the clock.
    public func tick(_ date: Date) {
        now = date
        let day = zone.localISODate(date)
        guard day != today else { return }
        today = day
        let monday = zone.monday(of: date)
        if monday != currentMonday { currentMonday = monday }
        for observer in dayObservers { observer(day) }
    }
}
