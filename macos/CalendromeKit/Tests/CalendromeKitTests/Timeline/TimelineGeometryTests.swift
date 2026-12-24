// src/gui/app/lib/geometry.ts and the formatters in lib/dates.ts, checked
// against the TypeScript's output and by round-trip properties.

import CoreGraphics
import Foundation
import Testing
@testable import CalendromeKit

@Suite("Timeline geometry")
struct TimelineGeometryTests {
    @Test("constants mirror geometry.ts")
    func constants() {
        #expect(TimelineGeometry.hourStart == 7)
        #expect(TimelineGeometry.hourEnd == 22)
        #expect(TimelineGeometry.hourCount == 15)
        #expect(TimelineGeometry.hourPx == 60)
        #expect(TimelineGeometry.timelineHeight == 900)
        #expect(TimelineGeometry.snapMinutes == 15)
    }

    @Test("offsetToMinutes matches JS for every sampled y")
    func offsetMatchesJS() throws {
        for row in try Golden.rows("UTC", "offsetToMinutes") {
            let y = Golden.double(row[0])
            #expect(TimelineGeometry.offsetToMinutes(CGFloat(y)) == Golden.int(row[1]), "y=\(y)")
        }
    }

    @Test("the resize rule matches JS for every sampled pointer and start")
    func resizeMatchesJS() throws {
        for row in try Golden.rows("UTC", "resize") {
            let y = Golden.double(row[0])
            let start = Golden.int(row[1])
            #expect(
                TimelineGeometry.resizeDuration(pointerY: CGFloat(y), startMinutes: start) == Golden.int(row[2]),
                "y=\(y) start=\(start)"
            )
        }
    }

    @Test("snap rounds halves up, like Math.round")
    func halvesRoundUp() {
        // 7.5px past 7:00 is 7.5 minutes: exactly half a snap step.
        #expect(TimelineGeometry.offsetToMinutes(7.5) == 435)
        #expect(TimelineGeometry.offsetToMinutes(7.49) == 420)
        #expect(TimelineGeometry.offsetToMinutes(22.5) == 450)
        // Resize: 52.5 minutes rounds up to 60, not to even (45).
        #expect(TimelineGeometry.resizeDuration(pointerY: 52.5, startMinutes: 420) == 60)
        #expect(TimelineGeometry.resizeDuration(pointerY: -400, startMinutes: 420) == 15)
    }

    @Test("property: a snapped minute survives minute -> y -> minute")
    func snapRoundTrip() {
        for minutes in stride(from: 420, through: 1320, by: 15) {
            let y = TimelineGeometry.minutesToOffset(minutes)
            #expect(TimelineGeometry.offsetToMinutes(y) == minutes)
            #expect(TimelineGeometry.pxToMinutes(y) == Double(minutes - 420))
            #expect(TimelineGeometry.durationToPx(minutes - 420) == y)
        }
    }

    @Test("property: offsetToMinutes is snapped, clamped, monotonic and within half a step")
    func snapProperties() {
        var rng = SeededRNG(24)
        var last = (y: -CGFloat.infinity, m: Int.min)
        let ys = (0..<2000).map { _ in CGFloat.random(in: -200...1200, using: &rng) }.sorted()
        for y in ys {
            let m = TimelineGeometry.offsetToMinutes(y)
            #expect(m % 15 == 0)
            #expect((420...1320).contains(m))
            #expect(m >= last.m, "monotonic at y=\(y) after \(last.y)")
            if y >= 0, y <= 900 {
                #expect(abs(TimelineGeometry.minutesToOffset(m) - y) <= 7.5)
            }
            // Snapping is idempotent.
            #expect(TimelineGeometry.offsetToMinutes(TimelineGeometry.minutesToOffset(m)) == m)
            last = (y, m)
        }
    }

    @Test("property: timeToOffset inverts localDateTimeISO for every snapped slot", arguments: TimelineGolden.zones)
    func timeRoundTrip(tz: String) throws {
        let zone = TL.zone(tz)
        for day in 0..<7 {
            let date = TimelineZone.addDays(TL.week, day)
            for minutes in stride(from: 420, through: 1305, by: 15) {
                let iso = try #require(zone.localDateTimeISO(date, minutes: minutes))
                #expect(zone.minutesOfDay(iso) == minutes)
                #expect(zone.localDay(iso) == date)
                #expect(zone.dayIndex(iso) == day)
                #expect(TimelineGeometry.timeToOffset(iso, zone: zone) == TimelineGeometry.minutesToOffset(minutes))
            }
        }
    }

    @Test("inRange keeps a block only when its top is inside the visible hours")
    func inRange() {
        #expect(TimelineGeometry.inRange(0))
        #expect(TimelineGeometry.inRange(899.9))
        #expect(!TimelineGeometry.inRange(900))
        #expect(!TimelineGeometry.inRange(-0.1))
    }

    // MARK: Formatters

    @Test("fmtHours matches JS toFixed for 0...399 minutes")
    func hoursMatchJS() throws {
        let expected = try #require(try Golden.zone("UTC")["fmtHours"] as? [String])
        for (m, want) in expected.enumerated() {
            #expect(TimelineFormat.hours(m) == want, "\(m) minutes")
        }
        // The cases printf would get wrong (ties to even).
        #expect(TimelineFormat.hours(15) == "0.3h")
        #expect(TimelineFormat.hours(75) == "1.3h")
        #expect(TimelineFormat.hours(45) == "0.8h")
        #expect(TimelineFormat.hours(60) == "1h")
    }

    @Test("fmtDuration matches JS for 0...199 minutes")
    func durationMatchesJS() throws {
        let expected = try #require(try Golden.zone("UTC")["fmtDuration"] as? [String])
        for (m, want) in expected.enumerated() {
            #expect(TimelineFormat.duration(m) == want, "\(m) minutes")
        }
    }

    @Test("hour labels and ghost times")
    func labels() {
        #expect((7..<22).map(TimelineFormat.hourLabel) == [
            "7a", "8a", "9a", "10a", "11a", "12p", "1p", "2p", "3p", "4p", "5p", "6p", "7p", "8p", "9p",
        ])
        #expect(TimelineFormat.hourLabel(0) == "12a")
        #expect(TimelineFormat.ghostTime(555) == "9:15a")
        #expect(TimelineFormat.ghostTime(720) == "12:00p")
        #expect(TimelineFormat.ghostTime(1305) == "9:45p")
        #expect(TimelineFormat.ghostTime(0) == "12:00a")
    }
}
