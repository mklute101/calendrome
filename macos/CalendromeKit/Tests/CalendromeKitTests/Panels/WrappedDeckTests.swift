// Port of tests/gui-wrapped-lib.test.ts, plus the deck's visuals and
// navigation and the recorded /api/wrapped fixtures.

import Foundation
import Testing
@testable import CalendromeKit

enum WrappedSample {
    static let full = WrappedPayload(
        year: 2026,
        generatedAt: "2026-12-02T15:00:00Z",
        deck: [.intro, .topProjects, .archetype, .shape, .deepHour, .gotAway, .habits, .goals, .weeksKept, .agents, .roast, .outro],
        totals: WrappedTotals(workMinutes: 24720, meetingMinutes: 3000, goalMinutes: 1200, habitMinutes: 600, trackedMinutes: 26520, workedDays: 159, entries: 640, firstDay: "2026-01-05", lastDay: "2026-12-01"),
        topProjects: WrappedTopProjects(totalMinutes: 24720, projects: [
            WrappedProject(projectID: "acme", name: "Acme", color: "#58a6ff", minutes: 15000, meetingMinutes: 2000, share: 0.607),
            WrappedProject(projectID: "globex", name: "Globex", color: nil, minutes: 9720, meetingMinutes: 1000, share: 0.393),
        ]),
        archetype: WrappedArchetype(letters: "ILRJ", axes: WrappedArchetypeAxes(
            planning: WrappedPlanningAxis(letter: "I", placementShare: 0.35, placementMinutes: 8000, manualMinutes: 15000),
            chronotype: WrappedChronotypeAxis(letter: "L", medianStartHour: 9.5),
            estimate: WrappedEstimateAxis(letter: "R", ratio: 0.9, tasks: 120, estimatedMinutes: 9000, actualMinutes: 8100),
            focus: WrappedFocusAxis(letter: "J", meanProjectsPerDay: 1.8, workedDays: 159)
        )),
        shape: WrappedShape(
            weeks: (0..<52).map { WrappedWeek(weekStart: "2026-W\($0)", minutes: $0 == 20 ? 1800 : 400) },
            peak: WrappedWeek(weekStart: "2026-05-18", minutes: 1800),
            quietest: WrappedWeek(weekStart: "2026-07-06", minutes: 0),
            zeroWeeks: 2,
            longestRunWeeks: 19
        ),
        deepHour: WrappedDeepHour(byHour: (0..<24).map { $0 == 9 ? 3000 : 500 }, peakHour: 9, peakMinutes: 3000, peakShare: 0.21, morningShare: 0.61),
        gotAway: WrappedGotAway(taskID: 7, title: "Migrate the thing", projectID: "acme", sessions: 24, minutes: 2100, estimateMinutes: 240, ratio: 8.75, firstSession: "2026-02-03", lastSession: "2026-09-30", spanDays: 239, runnerUp: WrappedRunnerUp(title: "Fix the other thing", sessions: 11)),
        habits: WrappedHabits(
            habits: [WrappedHabit(habitID: 1, title: "Run", projectID: "home", completed: 40, skipped: 12, longestStreakWeeks: 6, currentStreakWeeks: 2, metWeeks: 30, countedWeeks: 44)],
            best: WrappedBestHabit(habitID: 1, longestStreakWeeks: 6),
            totalCompleted: 40
        ),
        goals: WrappedGoals(goals: [WrappedGoal(goalID: 1, title: "Cert", projectID: "acme", flavor: .byDate, targetMinutes: 1800, confirmedMinutes: 1200, active: true)], totalMinutes: 1200),
        weeksKept: WrappedWeeksKept(counted: 20, kept: 14, byMode: [
            "light": WrappedModeTally(total: 2, kept: 2), "perfect": WrappedModeTally(total: 0, kept: 0),
            "normal": WrappedModeTally(total: 18, kept: 12), "ambitious": WrappedModeTally(total: 0, kept: 0),
        ], longestRun: 5),
        agents: WrappedAgents(runs: 12, succeeded: 10, failed: 2, minutes: 900, agents: 2, topAgent: "overnight/bugs", reviewOpen: 3),
        roast: WrappedRoast(kind: .skippedHabit, title: "Stretch", count: 31, minutes: nil, projectID: "home")
    )

    static let empty: WrappedPayload = {
        var p = full
        p.deck = [.intro, .outro]
        p.totals = WrappedTotals(workMinutes: 0, meetingMinutes: 0, goalMinutes: 0, habitMinutes: 0, trackedMinutes: 0, workedDays: 0, entries: 0)
        p.topProjects = nil; p.archetype = nil; p.shape = nil; p.deepHour = nil; p.gotAway = nil
        p.habits = nil; p.goals = nil; p.weeksKept = nil; p.agents = nil; p.roast = nil
        return p
    }()
}

@Suite("wrapped deck (gui-wrapped-lib.test.ts)")
struct WrappedDeckTests {
    let full = WrappedSample.full
    let empty = WrappedSample.empty

    @Test("follows the payload deck order and gives every card a headline")
    func deckOrder() {
        let deck = WrappedDeck.build(full)
        #expect(deck.map(\.id) == full.deck)
        for card in deck {
            #expect(!card.copy.kicker.isEmpty)
            #expect(!card.copy.headline.isEmpty)
            for junk in ["undefined", "NaN", "{", "nil", "Optional"] {
                #expect(!card.copy.body.contains(junk), "\(card.id): \(card.copy.body)")
                #expect(!(card.copy.footnote ?? "").contains(junk))
            }
        }
        #expect(deck.map(\.tone) == [0, 1, 2, 3, 0, 1, 2, 3, 0, 1, 2, 3])
    }

    @Test("an empty year is two cards that say so")
    func emptyYear() {
        let deck = WrappedDeck.build(empty)
        #expect(deck.map(\.id) == [.intro, .outro])
        #expect(deck[0].copy.headline == "A blank year.")
        #expect(deck[1].copy.body.contains("Nothing to wrap"))
        #expect(deck[0].visual == .none)
    }

    @Test("names all sixteen archetypes and composes a fallback")
    func archetypes() {
        #expect(Copy.Wrapped.archetypeNames.count == 16)
        for a in "PI" { for b in "LO" { for c in "DR" { for d in "MJ" {
            #expect(Copy.Wrapped.archetypeNames["\(a)\(b)\(c)\(d)"] != nil)
        } } } }
        #expect(Copy.Wrapped.archetypeName("ILRJ") == "The Sunrise Scrambler")
        #expect(Copy.Wrapped.archetypeName("XOXX") == "The Nocturnal Improviser")
    }

    @Test("formats hours and clock words the way the cards read them")
    func words() {
        #expect(Copy.Wrapped.hoursWord(60) == "1 hour")
        #expect(Copy.Wrapped.hoursWord(90) == "1.5 hours")
        #expect(Copy.Wrapped.hoursWord(24720) == "412 hours")
        #expect(Copy.Wrapped.hoursWord(270) == "4.5 hours")
        #expect(Copy.Wrapped.clockWord(9) == "9 am")
        #expect(Copy.Wrapped.clockWord(14.5) == "2:30 pm")
        #expect(Copy.Wrapped.clockWord(0) == "12 am")
        #expect(Copy.Wrapped.hourRange(23) == "11 pm to 12 am")
        #expect(Copy.Wrapped.dayWord("2026-03-02") == "Mar 2")
        #expect(Copy.Wrapped.pct(0.607) == "61%")
        #expect(Copy.Wrapped.asWorkdays(400) == "")
        #expect(Copy.Wrapped.asWorkdays(480) == "That is 1 eight-hour day.")
        #expect(Copy.Wrapped.asWorkdays(26520) == "That is 55 eight-hour days.")
    }

    @Test("each roast kind has its own line")
    func roasts() {
        let kinds: [WrappedRoastKind] = [.skippedHabit, .snoozedEnvelope, .reviewBacklog, .estimateMiss]
        let heads = kinds.map { kind -> String in
            var p = full
            p.roast = WrappedRoast(kind: kind, title: "Thing", count: 3, minutes: 120, projectID: nil)
            return Copy.Wrapped.copy(for: .roast, p).headline
        }
        #expect(Set(heads).count == 4)
        #expect(heads == ["Thing, skipped 3 times", "Thing, snoozed 3 weeks", "3 blocks never confirmed", "Thing: 3x the estimate"])
        var ratio = full
        ratio.roast = WrappedRoast(kind: .estimateMiss, title: "Thing", count: 4.5, minutes: 120)
        #expect(Copy.Wrapped.copy(for: .roast, ratio).headline == "Thing: 4.5x the estimate")
    }

    @Test("card copy, sentence by sentence")
    func copy() {
        let by = Dictionary(uniqueKeysWithValues: WrappedDeck.build(full).map { ($0.id, $0.copy) })
        #expect(by[.intro] == CardCopy(
            kicker: "2026 Wrapped",
            headline: "442 hours on the record.",
            body: "159 days with confirmed time, 640 blocks, starting Jan 5. That is 55 eight-hour days.",
            footnote: "Plus 50 hours of meetings, which we are not counting against you."
        ))
        #expect(by[.topProjects] == CardCopy(
            kicker: "Top project",
            headline: "Acme",
            body: "250 hours, 61% of your project work. Globex came second with 162 hours.",
            footnote: "33 hours of its meetings not included."
        ))
        #expect(by[.archetype] == CardCopy(
            kicker: "Your planning personality",
            headline: "The Sunrise Scrambler",
            body: "You did it, then told the calendar. Your best hours came before lunch. Your estimates mostly held. Several projects a day, most days.",
            footnote: "35% placed ahead, median start 9:30 am, 0.9x your estimates, 1.8 projects a day."
        ))
        #expect(by[.shape] == CardCopy(
            kicker: "The shape of your year",
            headline: "Week of May 18",
            body: "Your biggest week: 30 hours. The week of Jul 6 has nothing in it. We assume you were somewhere nice.",
            footnote: "Longest unbroken run: 19 weeks in a row with confirmed work."
        ))
        #expect(by[.deepHour] == CardCopy(
            kicker: "Your deep-work hour",
            headline: "9 am to 10 am",
            body: "21% of your work landed in this one hour. On balance you are a morning person: 61% of your minutes came before noon."
        ))
        #expect(by[.gotAway] == CardCopy(
            kicker: "The one that would not end",
            headline: "Migrate the thing",
            body: "24 separate sessions across 239 days, 35 hours in all, before you finally closed it. You estimated 4 hours. It took 8.8x that.",
            footnote: "Runner-up: Fix the other thing, 11 sessions."
        ))
        #expect(by[.habits] == CardCopy(
            kicker: "Habits",
            headline: "40 check-ins",
            body: "1 habit with at least one completion. Your longest streak: Run, 6 weeks straight."
        ))
        #expect(by[.goals] == CardCopy(
            kicker: "Goals",
            headline: "20 hours",
            body: "Toward one goal. Most of it went to Cert: 20 hours of the 30 hours it asked for."
        ))
        #expect(by[.weeksKept] == CardCopy(
            kicker: "Weeks kept",
            headline: "14 of 20",
            body: "70% of the weeks with a target ended inside it. More hits than misses.",
            footnote: "Best run: 5 kept weeks in a row."
        ))
        #expect(by[.agents] == CardCopy(
            kicker: "Agent hours",
            headline: "15 hours",
            body: "12 runs finished while you did something else: 10 succeeded, 2 failed. Busiest agent: overnight/bugs.",
            footnote: "3 still waiting for your review. Just saying."
        ))
        #expect(by[.outro] == CardCopy(
            kicker: "That was 2026",
            headline: "442 hours, The Sunrise Scrambler",
            body: "Every number came from a block you confirmed. If it is not on the calendar, it is not real; this was real.",
            footnote: "Type ILRJ"
        ))
    }

    @Test("flags every figure with its unit so the share card can blur it")
    func splitNumbers() {
        typealias Token = WrappedShare.Token
        #expect(WrappedShare.splitNumbers("744 hours on the record.") == [
            Token(text: "744", numeric: true),
            Token(text: " hours on the record.", numeric: false),
        ])
        #expect(WrappedShare.splitNumbers("420h, 56% of your work, 10.5x, 11:15 am").filter(\.numeric).map(\.text) == ["420h", "56%", "10.5x", "11:15"])
        #expect(WrappedShare.splitNumbers("No numbers here") == [Token(text: "No numbers here", numeric: false)])
        #expect(WrappedShare.splitNumbers("").isEmpty)
    }

    @Test("produces a drawable spec for every card, with bars only where there is a series")
    func shareSpec() {
        var withBars: [WrappedCardID] = []
        for card in WrappedDeck.build(full) {
            let spec = WrappedShare.spec(for: card, full)
            #expect(spec.filename == "calendrome-wrapped-2026-\(card.id.rawValue.replacingOccurrences(of: "_", with: "-")).png")
            #expect(spec.headline == card.copy.headline)
            #expect(spec.title == "Calendrome Wrapped 2026")
            #expect(spec.footer == "calendrome")
            if spec.bars != nil { withBars.append(card.id) }
        }
        #expect(withBars == [.topProjects, .shape, .deepHour])
    }

    @Test("visuals: lists, letters, bars and stats")
    func visuals() throws {
        let by = Dictionary(uniqueKeysWithValues: WrappedDeck.build(full).map { ($0.id, $0.visual) })
        guard case let .list(projects, ordered) = try #require(by[.topProjects]) else { Issue.record("top projects is not a list"); return }
        #expect(ordered)
        #expect(projects.map(\.rank) == [1, 2])
        #expect(projects.map(\.value) == ["250h", "162h"])
        #expect(projects.map(\.bar) == [0.61, 0.39])
        #expect(projects.map(\.dotColor) == ["#58a6ff", nil])

        guard case let .letters(letters) = try #require(by[.archetype]) else { Issue.record("archetype is not letters"); return }
        #expect(letters.map(\.letter) == ["I", "L", "R", "J"])
        #expect(letters.map(\.name) == ["Improviser", "Lark", "Realist", "Juggler"])

        guard case let .bars(hours) = try #require(by[.deepHour]) else { Issue.record("deep hour is not bars"); return }
        #expect(hours.count == 24)
        #expect(hours.filter(\.isHot).map(\.id) == [9])
        #expect(hours[9].height == 1)
        #expect(abs(hours[0].height - 500.0 / 3000.0) < 1e-9)
        #expect(hours[9].tooltip == "9 am: 50h")

        guard case let .bars(weeks) = try #require(by[.shape]) else { Issue.record("shape is not bars"); return }
        #expect(weeks.count == 52)
        #expect(weeks.allSatisfy { !$0.isHot }) // the sample's peak week is not in its series

        #expect(by[.gotAway] == .stats([
            WrappedStat(label: "Sessions", value: "24"),
            WrappedStat(label: "Hours", value: "35h"),
            WrappedStat(label: "First to last", value: "Feb 3 to Sep 30"),
        ]))
        #expect(by[.weeksKept] == .stats([
            WrappedStat(label: "Kept", value: "14"), WrappedStat(label: "Counted", value: "20"), WrappedStat(label: "Rate", value: "70%"),
        ]))
        #expect(by[.agents] == .stats([
            WrappedStat(label: "Runs", value: "12"), WrappedStat(label: "Succeeded", value: "10"), WrappedStat(label: "Failed", value: "2"),
        ]))
        #expect(by[.intro] == .stats([
            WrappedStat(label: "Work", value: "412h"), WrappedStat(label: "Goals", value: "20h"), WrappedStat(label: "Habits", value: "10h"),
        ]))
        guard case let .list(habits, _) = try #require(by[.habits]) else { Issue.record("habits is not a list"); return }
        #expect(habits.map(\.value) == ["40 done, 6w streak"])
        guard case let .list(goals, _) = try #require(by[.goals]) else { Issue.record("goals is not a list"); return }
        #expect(goals.map(\.value) == ["20 hours"])
        #expect(goals.map(\.bar) == [0.67])
        #expect(by[.roast] == WrappedVisual.none)
        #expect(by[.outro] == WrappedVisual.none)
    }

    @Test("a bar chart floors a non-zero value at 3% and leaves zero at zero")
    func barFloor() {
        let bars = WrappedDeck.bars([0, 1, 1000], highlight: 2) { "\($0)" }
        #expect(bars.map(\.height) == [0, 0.03, 1])
    }

    @Test("navigation: keys, clamping, taps and swipes; nothing wraps")
    func navigation() {
        var deck = WrappedViewModel(payload: full)
        #expect(deck.count == 12)
        #expect(deck.positionLabel == "Card 1 of 12")
        #expect(!deck.canGoBack)
        #expect(deck.handle(.left) == .stay)
        #expect(deck.index == 0)
        #expect(deck.handle(.right) == .stay)
        _ = deck.handle(.space)
        _ = deck.handle(.enter)
        #expect(deck.index == 3)
        #expect(deck.segments.prefix(5) == [.done, .done, .done, .now, .ahead])
        _ = deck.handle(.end)
        #expect(deck.index == 11)
        #expect(!deck.canGoForward)
        _ = deck.handle(.right)
        #expect(deck.index == 11)
        _ = deck.handle(.home)
        #expect(deck.index == 0)
        #expect(deck.handle(.escape) == .exit)

        // tap on the right two thirds advances, on the left third goes back
        deck.pointer(downX: 300, downY: 100, upX: 302, upY: 101, stageMinX: 0, stageWidth: 480)
        #expect(deck.index == 1)
        deck.pointer(downX: 100, downY: 100, upX: 100, upY: 100, stageMinX: 0, stageWidth: 480)
        #expect(deck.index == 0)
        // swipe left is next, right is back; a mostly vertical drag does nothing
        deck.pointer(downX: 300, downY: 100, upX: 200, upY: 110, stageMinX: 0, stageWidth: 480)
        #expect(deck.index == 1)
        deck.pointer(downX: 200, downY: 100, upX: 300, upY: 110, stageMinX: 0, stageWidth: 480)
        #expect(deck.index == 0)
        deck.pointer(downX: 200, downY: 100, upX: 260, upY: 300, stageMinX: 0, stageWidth: 480)
        #expect(deck.index == 0)
        // a drag between tap and swipe distance is neither
        deck.pointer(downX: 300, downY: 100, upX: 330, upY: 100, stageMinX: 0, stageWidth: 480)
        #expect(deck.index == 0)
    }

    @Test("loading and error stand-ins; the year falls back to the route, then the clock")
    func placeholders() {
        let now = Date(timeIntervalSince1970: 1_797_000_000) // 2026-12
        let loading = WrappedViewModel(payload: nil, requestedYear: 2024)
        #expect(loading.placeholder == CardCopy(kicker: "2024 Wrapped", headline: "Counting…", body: ""))
        #expect(loading.current == nil)
        #expect(!loading.canDownload)
        #expect(WrappedViewModel(payload: nil, now: now, zone: ViewerZone(TimeZone(identifier: "UTC")!)).year == 2026)
        let failed = WrappedViewModel(payload: nil, requestedYear: 2024, error: "400 Bad Request")
        #expect(failed.placeholder == CardCopy(kicker: "Wrapped", headline: "Could not load.", body: "400 Bad Request"))
        let loaded = WrappedViewModel(payload: full, requestedYear: 2024)
        #expect(loaded.year == 2026)
        #expect(loaded.placeholder == nil)
        #expect(loaded.previousYear == 2025)
        #expect(loaded.regionLabel == "Calendrome Wrapped 2026")
    }

    @Test("recorded payloads build a deck with nothing left empty", arguments: ["wrapped-all", "wrapped-work", "wrapped-personal", "wrapped-default", "wrapped-empty-year"])
    func recorded(_ name: String) throws {
        let payload = try Fixtures.decode(WrappedPayload.self, get: name)
        let deck = WrappedDeck.build(payload)
        #expect(deck.map(\.id) == payload.deck)
        #expect(deck.first?.id == .intro)
        #expect(deck.last?.id == .outro)
        for card in deck {
            #expect(!card.copy.kicker.isEmpty, "\(name) \(card.id)")
            #expect(!card.copy.headline.isEmpty, "\(name) \(card.id)")
            #expect(!card.copy.body.isEmpty, "\(name) \(card.id)")
            let spec = WrappedShare.spec(for: card, payload)
            #expect(spec.filename.hasPrefix("calendrome-wrapped-\(payload.year)-"))
        }
        if name == "wrapped-empty-year" {
            #expect(deck.map(\.copy.headline).first == "A blank year.")
        }
    }
}
