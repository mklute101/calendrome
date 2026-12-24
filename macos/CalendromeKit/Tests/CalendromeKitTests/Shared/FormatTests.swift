// JavaScript number semantics, `new Date(string)` parsing and the
// lib/dates.ts formats, as the panels read them (Format.swift, ViewerZone.swift).

import Foundation
import Testing
@testable import CalendromeKit

@Suite("JavaScript number and date semantics")
struct FormatTests {
    @Test("toFixed rounds ties away from zero on the exact binary value, unlike printf")
    func toFixed() {
        #expect(JSNumber.toFixed(0.25, 1) == "0.3")
        #expect(String(format: "%.1f", 0.25) == "0.2") // why printf is not used
        #expect(JSNumber.toFixed(0.75, 1) == "0.8")
        #expect(JSNumber.toFixed(1.005, 2) == "1.00") // 1.005 is below the tie in binary, as in JS
        #expect(JSNumber.toFixed(8.75, 1) == "8.8")
        #expect(JSNumber.toFixed(0.05, 1) == "0.1")
        #expect(JSNumber.toFixed(0.04, 1) == "0.0")
        #expect(JSNumber.toFixed(9.96, 1) == "10.0")
        #expect(JSNumber.toFixed(99.5, 0) == "100")
        #expect(JSNumber.toFixed(2.5, 0) == "3")
        #expect(JSNumber.toFixed(-0.25, 1) == "-0.3")
        #expect(JSNumber.toFixed(-0.01, 1) == "-0.0") // as JS; Number("-0.0") then prints "0"
        #expect(JSNumber.trimmed(-0.01, 1) == "0")
        #expect(JSNumber.toFixed(-0.0, 1) == "0.0")
        #expect(JSNumber.toFixed(12, 2) == "12.00")
    }

    @Test("Math.round sends ties up; numbers print bare when whole")
    func roundAndString() {
        #expect(JSNumber.round(0.5) == 1)
        #expect(JSNumber.round(1.5) == 2)
        #expect(JSNumber.round(2.5) == 3)
        #expect(JSNumber.round(-0.5) == 0)
        #expect(JSNumber.round(-1.5) == -1)
        #expect(JSNumber.round(0.49999999999999994) == 0)
        #expect(JSNumber.string(2) == "2")
        #expect(JSNumber.string(1.5) == "1.5")
        #expect(JSNumber.string(-3) == "-3")
        #expect(JSNumber.string(0.1) == "0.1")
        #expect(JSNumber.trimmed(1.0, 1) == "1")
        #expect(JSNumber.trimmed(5.25, 2) == "5.25")
        #expect(JSNumber.trimmed(1.0 / 3, 2) == "0.33")
    }

    @Test("hours and durations")
    func hours() {
        #expect(Format.hours(0) == "0h")
        #expect(Format.hours(15) == "0.3h")
        #expect(Format.hours(45) == "0.8h")
        #expect(Format.hours(60) == "1h")
        #expect(Format.hours(90) == "1.5h")
        #expect(Format.hours(1) == "0h") // 0.0167 rounds to 0
        #expect(Format.hours(-120) == "-2h")
        #expect(Format.duration(0) == "0m")
        #expect(Format.duration(59) == "59m")
        #expect(Format.duration(60) == "1h")
        #expect(Format.duration(95) == "1h 35m")
    }

    @Test("instants parse as `new Date(string)` does")
    func instants() throws {
        let utc = try #require(TimeZone(identifier: "UTC"))
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let base = try #require(ViewerZone.current.date("2026-10-16T12:45:00Z"))
        #expect(ViewerZone.current.date("2026-10-16T12:45:00.000Z") == base)
        #expect(ViewerZone.current.date("2026-10-16T08:45:00-04:00") == base)
        #expect(ViewerZone.current.date("2026-10-16T21:45:00+09:00") == base)
        #expect(ViewerZone.current.date("2026-10-16T21:45+0900") == base)
        // Zoneless date-time: local. Date-only: UTC midnight.
        #expect(ViewerZone(tokyo).date("2026-10-16T21:45:00") == base)
        #expect(ViewerZone(utc).date("2026-10-16T12:45:00") == base)
        let midnight = try #require(ViewerZone(tokyo).date("2026-10-16"))
        #expect(ViewerZone.current.date("2026-10-16T00:00:00Z") == midnight)
        #expect(ViewerZone.current.date("not a date") == nil)
        // V8 (node, the parity recorder's engine) rolls a day past the month's end over.
        #expect(ViewerZone.current.date("2026-02-31") == ViewerZone.current.date("2026-03-03"))
        #expect(Format.time("garbage") == "Invalid Date")
    }

    @Test("the local day and the Monday depend on the viewer's zone, not UTC")
    func localDays() throws {
        let newYork = try #require(TimeZone(identifier: "America/New_York"))
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        // Sunday evening in New York is already Monday in Tokyo.
        let instant = try #require(ViewerZone.current.date("2026-10-19T02:00:00Z"))
        #expect(ViewerZone(newYork).localISODate(instant) == "2026-10-18")
        #expect(ViewerZone(newYork).monday(of: instant) == "2026-10-12")
        #expect(ViewerZone(tokyo).localISODate(instant) == "2026-10-19")
        #expect(ViewerZone(tokyo).monday(of: instant) == "2026-10-19")
        #expect(Format.time(instant, zone: ViewerZone(newYork)) == "10:00 PM")
        #expect(Format.time(instant, zone: ViewerZone(tokyo)) == "11:00 AM")
        #expect(Format.dayName("2026-10-18") == "Sun")
        #expect(Format.dayName("2026-10-12") == "Mon")
        #expect(Format.weekRange("2026-10-12") == "Oct 12 – Oct 18")
        #expect(ViewerZone.addDays("2026-12-28", 7) == "2027-01-04")
        // Across a daylight-saving change the calendar day still steps by one.
        #expect(ViewerZone.addDays("2026-03-07", 1) == "2026-03-08")
        #expect(ViewerZone.addDays("2026-03-08", 1) == "2026-03-09")
    }

    @Test("snooze presets: tomorrow, the next Monday (never today), clear")
    func presets() throws {
        let utc = try #require(TimeZone(identifier: "UTC"))
        func untils(_ day: String) throws -> [String?] {
            let now = try #require(ViewerZone.current.date("\(day)T12:00:00Z"))
            return SnoozePreset.presets(now: now, zone: ViewerZone(utc)).map(\.until)
        }
        #expect(try untils("2026-10-16") == ["2026-10-17", "2026-10-19", nil]) // Friday
        #expect(try untils("2026-10-18") == ["2026-10-19", "2026-10-19", nil]) // Sunday
        #expect(try untils("2026-10-19") == ["2026-10-20", "2026-10-26", nil]) // Monday: a week on
        let now = try #require(ViewerZone.current.date("2026-10-16T12:00:00Z"))
        #expect(SnoozePreset.presets(now: now, zone: ViewerZone(utc)).map(\.label) == ["+1 day", "Next Monday", "Clear snooze"])
    }
}
