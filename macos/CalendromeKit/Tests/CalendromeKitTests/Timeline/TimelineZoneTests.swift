// Ports tests/gui-resize-local-day.test.ts (#181) and checks the JS Date
// port (src/gui/app/lib/dates.ts, geometry.ts) against the TypeScript's
// own output under four timezones.

import Foundation
import Testing
@testable import CalendromeKit

@Suite("Timeline zone and dates")
struct TimelineZoneTests {
    // MARK: tests/gui-resize-local-day.test.ts

    @Test("sanity: the timezone is actually pinned")
    func zonePinned() throws {
        // 01:30Z on the 14th is 20:30 on the 13th in America/Chicago (CDT).
        let d = try #require(TL.chicago.date("2026-07-14T01:30:00Z"))
        #expect(TL.chicago.fields(d).day == 13)
        #expect(TL.chicago.localDay("2026-07-14T01:30:00Z") == "2026-07-13")
    }

    @Test("keeps a 20:30 CDT block on the same local day when resized to 60 min")
    func resizeKeepsLocalDay() throws {
        let startAt = "2026-07-14T01:30:00Z" // Mon 7/13 20:30 CDT
        let end = try #require(TL.chicago.resizeEndISO(startAt: startAt, durationMinutes: 60))
        #expect(end == "2026-07-14T02:30:00.000Z") // 21:30 CDT, same evening
        let delta = try #require(TL.chicago.date(end)).timeIntervalSince(try #require(TL.chicago.date(startAt)))
        #expect(delta == 3600)
    }

    @Test("documents the old bug: deriving the day from the UTC date lands 24h later")
    func oldBugDocumented() throws {
        let startAt = "2026-07-14T01:30:00Z"
        let utcDay = String(startAt.prefix(10)) // the UTC date
        let buggy = try #require(TL.chicago.localDateTimeISO(utcDay, minutes: 20 * 60 + 30 + 60))
        let start = try #require(TL.chicago.date(startAt))
        #expect(try #require(TL.chicago.date(buggy)).timeIntervalSince(start) == Double((24 * 60 + 60) * 60))
        let fixed = try #require(TL.chicago.resizeEndISO(startAt: startAt, durationMinutes: 60))
        #expect(try #require(TL.chicago.date(fixed)).timeIntervalSince(start) == 3600)
    }

    @Test("handles a daytime block the same way (no over-correction)")
    func daytimeResize() {
        #expect(TL.chicago.resizeEndISO(startAt: "2026-07-15T14:00:00Z", durationMinutes: 45) == "2026-07-15T14:45:00.000Z")
    }

    // MARK: Against the TypeScript

    @Test("every Date read matches JS", arguments: TimelineGolden.zones)
    func stampsMatchJS(tz: String) throws {
        let zone = TL.zone(tz)
        for row in try Golden.objects(tz, "stamps") {
            let s = try #require(row["s"] as? String)
            let d = try #require(zone.date(s), "\(s) should parse")
            #expect(Int((d.timeIntervalSince1970 * 1000).rounded()) == Golden.int(row["epochMs"]!), "\(tz) \(s) epoch")
            #expect(TimelineZone.isoString(d) == row["iso"] as? String, "\(tz) \(s) toISOString")
            #expect(zone.localISODate(d) == row["localDay"] as? String, "\(tz) \(s) localISODate")
            #expect(zone.minutesOfDay(s) == Golden.int(row["minutesOfDay"]!), "\(tz) \(s) minutesOfDay")
            let offset = try #require(TimelineGeometry.timeToOffset(s, zone: zone))
            #expect(abs(Double(offset) - Golden.double(row["offset"]!)) < 1e-9, "\(tz) \(s) timeToOffset")
            #expect(zone.dayIndex(s) == Golden.int(row["dayIndex"]!), "\(tz) \(s) dayIndex")
            #expect(zone.monday(of: d) == row["monday"] as? String, "\(tz) \(s) getMonday")
            #expect(TimelineFormat.time(s, zone: zone) == row["fmtTime"] as? String, "\(tz) \(s) fmtTime")
            #expect(zone.resizeEndISO(startAt: s, durationMinutes: 75) == row["resizeEnd"] as? String, "\(tz) \(s) resizeEnd")
        }
    }

    @Test("localDateTimeIso matches JS, DST days and past-midnight minutes included", arguments: TimelineGolden.zones)
    func localDateTimeMatchesJS(tz: String) throws {
        let zone = TL.zone(tz)
        for row in try Golden.rows(tz, "localDateTimeIso") {
            let date = try #require(row[0] as? String)
            let minutes = Golden.int(row[1])
            #expect(zone.localDateTimeISO(date, minutes: minutes) == row[2] as? String, "\(tz) \(date) +\(minutes)m")
        }
    }

    @Test("addDays and fmtDate match JS", arguments: TimelineGolden.zones)
    func dateMathMatchesJS(tz: String) throws {
        for row in try Golden.objects(tz, "dates") {
            let date = try #require(row["date"] as? String)
            #expect(TimelineFormat.date(date) == row["fmtDate"] as? String)
            let plus = try #require(row["plus"] as? [String])
            for (n, expected) in zip([-8, -7, -1, 0, 1, 6, 7, 31, 366], plus) {
                #expect(TimelineZone.addDays(date, n) == expected, "\(date) + \(n)")
            }
        }
    }

    @Test("invalid timestamps are nil, as JS Invalid Date")
    func invalid() {
        for s in ["", "nope", "2026-13-01", "2026-10-16T25:00:00Z", "2026-10-16T09:00:00X", "10/16/2026"] {
            #expect(TL.chicago.date(s) == nil, "\(s)")
        }
        #expect(TL.chicago.localDateTimeISO("garbage", minutes: 60) == nil)
        #expect(TimelineZone.addDays("garbage", 1) == "garbage")
    }

    // MARK: Week navigation (WeekView.tsx)

    @Test("previous / next / today week starts")
    func navigation() throws {
        #expect(TimelineWeekNavigation.previous("2026-10-12") == "2026-10-05")
        #expect(TimelineWeekNavigation.next("2026-10-12") == "2026-10-19")
        #expect(TimelineWeekNavigation.next("2026-12-28") == "2027-01-04")
        #expect(TimelineWeekNavigation.previous("2026-03-02") == "2026-02-23")
        // Sun 2026-10-18 23:30 Chicago is already Monday in UTC: the
        // viewer's week is still the 12th.
        let lateSunday = try #require(TL.chicago.date("2026-10-19T04:30:00Z"))
        #expect(TimelineWeekNavigation.today(now: lateSunday, zone: TL.chicago) == "2026-10-12")
        #expect(TimelineWeekNavigation.today(now: lateSunday, zone: TL.utc) == "2026-10-19")
        #expect(TimelineWeekNavigation.today(now: TL.now, zone: TL.chicago) == TL.week)
        #expect(TimelineWeekNavigation.label(try TL.payload()) == "Oct 12 – Oct 18")
    }

    @Test("prev then next is the identity, and every week start is a Monday")
    func navigationRoundTrip() throws {
        var week = "2025-12-29"
        for _ in 0..<120 {
            let next = TimelineWeekNavigation.next(week)
            #expect(TimelineWeekNavigation.previous(next) == week)
            let noon = try #require(TL.utc.date("\(next)T12:00:00Z"))
            #expect(TL.utc.monday(of: noon) == next)
            week = next
        }
    }
}
