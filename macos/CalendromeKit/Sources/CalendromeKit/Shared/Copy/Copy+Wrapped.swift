// Port of src/gui/app/lib/wrapped-copy.ts (every sentence on a Wrapped
// card) and the chrome strings of components/WrappedView.tsx, verbatim.
// Templates are deterministic: the same payload always produces the same
// deck. Nothing here reads the clock.

import Foundation

/// `CardCopy`
public struct CardCopy: Sendable, Hashable {
    /// Small label above the headline ("Top project").
    public var kicker: String
    /// The big line.
    public var headline: String
    /// One or two sentences under it.
    public var body: String
    /// Fine print, optional.
    public var footnote: String?

    public init(kicker: String, headline: String, body: String, footnote: String? = nil) {
        self.kicker = kicker
        self.headline = headline
        self.body = body
        self.footnote = footnote
    }
}

extension Copy {
    public enum Wrapped {
        // WrappedView.tsx chrome
        public static func regionLabel(year: Int) -> String { "Calendrome Wrapped \(year)" }
        public static let errorKicker = "Wrapped"
        public static let errorHeadline = "Could not load."
        public static func loadingKicker(year: Int) -> String { "\(year) Wrapped" }
        public static let loadingHeadline = "Counting…"
        public static func position(_ index: Int, of count: Int) -> String { "Card \(index) of \(count)" }
        public static let exit = "Exit"
        public static let exitTooltip = "Back to the week (Esc)"
        public static let workTooltip = "Only work projects (screen-share safe)"
        public static let allTooltip = "Every category"
        public static let previousYear = "Previous year"
        public static let nextYear = "Next year"
        public static let back = "Back"
        public static let backLabel = "Previous card"
        public static let next = "Next"
        public static let nextLabel = "Next card"
        public static let download = "Download PNG"
        public static let downloading = "Saving…"
        public static let downloadTooltip = "Save this card as a PNG with the numbers blurred, for sharing"
        public static let barChartLabel = "Bar chart"

        // Native additions (no React source): autoplay and the share panel.
        public static let play = "Play"
        public static let pause = "Pause"
        public static let playTooltip = "Advance through the cards automatically"
        public static let share = "Share"
        public static let shareTooltip = "Share this card as an image with the numbers blurred"
        public static let shareHeading = "Share this card"
        public static let shareNote = "A 1080 x 1920 PNG. Every number is blurred."
        public static let copyImage = "Copy Image"
        public static let saveImage = "Save as PNG…"
        public static let shareMore = "Share…"
        public static let shareDone = "Done"
        public static let copied = "Copied the card image"
        public static func saved(_ filename: String) -> String { "Saved \(filename)" }
        public static let renderFailed = "Could not render the card image."
        public static func yearLabel(_ year: Int) -> String { String(year) }

        // Visual labels
        public static let statSessions = "Sessions"
        public static let statHours = "Hours"
        public static let statFirstToLast = "First to last"
        public static func firstToLast(_ first: String, _ last: String) -> String { "\(first) to \(last)" }
        public static func habitRow(completed: Int, streakWeeks: Int) -> String {
            "\(completed) done\(streakWeeks >= 2 ? ", \(streakWeeks)w streak" : "")"
        }
        public static let statKept = "Kept"
        public static let statCounted = "Counted"
        public static let statRate = "Rate"
        public static let statRuns = "Runs"
        public static let statSucceeded = "Succeeded"
        public static let statFailed = "Failed"
        public static let tileWork = "Work"
        public static let tileGoals = "Goals"
        public static let tileHabits = "Habits"
        public static func weekOf(_ day: String) -> String { "Week of \(day)" }

        // lib/wrapped-share-spec.ts
        public static func shareTitle(year: Int) -> String { "Calendrome Wrapped \(year)" }
        public static let shareFooter = "calendrome"

        /// `AXIS_LABELS`
        public static let axisLabels: [String: [String: String]] = [
            "planning": ["P": "Planner", "I": "Improviser"],
            "chronotype": ["L": "Lark", "O": "Owl"],
            "estimate": ["D": "Dreamer", "R": "Realist"],
            "focus": ["M": "Monogamist", "J": "Juggler"],
        ]

        /// `ARCHETYPE_NAMES`: all sixteen four-letter types, planning-chronotype-estimate-focus.
        public static let archetypeNames: [String: String] = [
            "PLDM": "The Dawn Architect",
            "PLDJ": "The Morning Maximalist",
            "PLRM": "The Sunrise Accountant",
            "PLRJ": "The Breakfast Dispatcher",
            "PODM": "The Midnight Blueprint",
            "PODJ": "The Night-Shift Juggler",
            "PORM": "The Evening Ledger",
            "PORJ": "The Twilight Controller",
            "ILDM": "The Early Freestyler",
            "ILDJ": "The Dawn Octopus",
            "ILRM": "The Morning Realist",
            "ILRJ": "The Sunrise Scrambler",
            "IODM": "The Owl Who Dreams",
            "IODJ": "The Chaos Owl",
            "IORM": "The Late-Night Pragmatist",
            "IORJ": "The Midnight Plate-Spinner",
        ]

        /// `archetypeName`: a surprising key composes a name from its axes.
        public static func archetypeName(_ letters: String) -> String {
            if let known = archetypeNames[letters] { return known }
            let chars = Array(letters)
            let chrono = chars.count > 1 && chars[1] == "O" ? "Nocturnal" : "Early"
            let plan = chars.first == "P" ? "Planner" : "Improviser"
            return "The \(chrono) \(plan)"
        }

        /// `AXIS_BLURB` / `axisBlurb`
        public static func axisBlurb(_ letter: String) -> String {
            switch letter {
            case "P": "You put it on the calendar before you did it."
            case "I": "You did it, then told the calendar."
            case "L": "Your best hours came before lunch."
            case "O": "Your best hours came after lunch."
            case "D": "Things took longer than you said they would."
            case "R": "Your estimates mostly held."
            case "M": "One project at a time, most days."
            case "J": "Several projects a day, most days."
            default: ""
            }
        }

        /// `hoursWord`: "412 hours", "3.5 hours", "1 hour".
        public static func hoursWord(_ minutes: Int) -> String {
            let h = Double(minutes) / 60
            let n = h >= 10 ? JSNumber.round(h) : (Double(JSNumber.toFixed(h, 1)) ?? h)
            return "\(JSNumber.string(n)) \(n == 1 ? "hour" : "hours")"
        }

        /// `pct`
        public static func pct(_ share: Double) -> String {
            "\(JSNumber.string(JSNumber.round(share * 100)))%"
        }

        /// `clockWord`: 14.5 -> "2:30 pm"; 9 -> "9 am".
        public static func clockWord(_ hourDecimal: Double) -> String {
            let whole = hourDecimal.rounded(.down)
            let h24 = Int(whole.truncatingRemainder(dividingBy: 24))
            let m = Int(JSNumber.round((hourDecimal - whole) * 60))
            let suffix = h24 < 12 ? "am" : "pm"
            let h12 = h24 % 12 == 0 ? 12 : h24 % 12
            return m != 0 ? String(format: "%d:%02d %@", h12, m, suffix) : "\(h12) \(suffix)"
        }

        /// `hourRange`
        public static func hourRange(_ hour: Int) -> String {
            "\(clockWord(Double(hour))) to \(clockWord(Double((hour + 1) % 24)))"
        }

        /// `dayWord`: "2026-03-02" -> "Mar 2".
        public static func dayWord(_ iso: String) -> String {
            let parts = iso.split(separator: "-").map { Int($0) }
            guard parts.count >= 3, let m = parts[1], let d = parts[2], (1...12).contains(m) else { return iso }
            return "\(Format.months[m - 1]) \(d)"
        }

        /// `asWorkdays`: working-day equivalents, the unit that makes an hour count land.
        public static func asWorkdays(_ minutes: Int) -> String {
            let days = Double(minutes) / 480
            if days < 1 { return "" }
            let n = days >= 10 ? JSNumber.round(days) : (Double(JSNumber.toFixed(days, 1)) ?? days)
            return "That is \(JSNumber.string(n)) eight-hour \(n == 1 ? "day" : "days")."
        }

        static let empty = CardCopy(kicker: "", headline: "", body: "")

        /// `copyFor`. A card whose section is missing from the payload gets
        /// empty copy; the server only lists cards that have data.
        public static func copy(for id: WrappedCardID, _ p: WrappedPayload) -> CardCopy {
            switch id {
            case .intro:
                let t = p.totals
                if t.trackedMinutes == 0 {
                    return CardCopy(
                        kicker: "\(p.year) Wrapped",
                        headline: "A blank year.",
                        body: "Nothing confirmed in this year yet. Confirm a block and come back."
                    )
                }
                let first = t.firstDay.flatMap { $0.isEmpty ? nil : $0 }
                return CardCopy(
                    kicker: "\(p.year) Wrapped",
                    headline: "\(hoursWord(t.trackedMinutes)) on the record.",
                    body: "\(t.workedDays) \(t.workedDays == 1 ? "day" : "days") with confirmed time, "
                        + "\(t.entries) blocks\(first.map { ", starting \(dayWord($0))" } ?? ""). "
                        + asWorkdays(t.trackedMinutes),
                    footnote: t.meetingMinutes != 0 ? "Plus \(hoursWord(t.meetingMinutes)) of meetings, which we are not counting against you." : nil
                )
            case .topProjects:
                guard let s = p.topProjects, let top = s.projects.first else { return empty }
                let second = s.projects.count > 1 ? s.projects[1] : nil
                return CardCopy(
                    kicker: "Top project",
                    headline: top.name,
                    body: "\(hoursWord(top.minutes)), \(pct(top.share)) of your project work. "
                        + (second.map { "\($0.name) came second with \(hoursWord($0.minutes))." } ?? "Nothing else came close, because nothing else existed."),
                    footnote: top.meetingMinutes != 0 ? "\(hoursWord(top.meetingMinutes)) of its meetings not included." : nil
                )
            case .archetype:
                guard let a = p.archetype else { return empty }
                return CardCopy(
                    kicker: "Your planning personality",
                    headline: archetypeName(a.letters),
                    body: a.letters.map { axisBlurb(String($0)) }.joined(separator: " "),
                    footnote: "\(pct(a.axes.planning.placementShare)) placed ahead, median start \(clockWord(a.axes.chronotype.medianStartHour)), "
                        + "\(JSNumber.string(a.axes.estimate.ratio))x your estimates, \(JSNumber.string(a.axes.focus.meanProjectsPerDay)) projects a day."
                )
            case .shape:
                guard let s = p.shape else { return empty }
                let quiet: String
                if let q = s.quietest, q.minutes == 0 {
                    quiet = "The week of \(dayWord(q.weekStart)) has nothing in it. We assume you were somewhere nice."
                } else if let q = s.quietest {
                    quiet = "Quietest full week: \(dayWord(q.weekStart)), \(hoursWord(q.minutes))."
                } else {
                    quiet = ""
                }
                return CardCopy(
                    kicker: "The shape of your year",
                    headline: "Week of \(dayWord(s.peak.weekStart))",
                    body: "Your biggest week: \(hoursWord(s.peak.minutes)). \(quiet)",
                    footnote: s.longestRunWeeks > 1 ? "Longest unbroken run: \(s.longestRunWeeks) weeks in a row with confirmed work." : nil
                )
            case .deepHour:
                guard let d = p.deepHour else { return empty }
                let lean = d.morningShare >= 0.5 ? "a morning person" : "an afternoon person"
                return CardCopy(
                    kicker: "Your deep-work hour",
                    headline: hourRange(d.peakHour),
                    body: "\(pct(d.peakShare)) of your work landed in this one hour. On balance you are \(lean): \(pct(d.morningShare)) of your minutes came before noon."
                )
            case .gotAway:
                guard let g = p.gotAway else { return empty }
                let span = g.spanDays >= 1 ? " across \(g.spanDays) \(g.spanDays == 1 ? "day" : "days")" : ""
                let est = g.estimateMinutes > 0 && g.ratio >= 1.5
                    ? " You estimated \(hoursWord(g.estimateMinutes)). It took \(JSNumber.toFixed(g.ratio, 1))x that."
                    : ""
                return CardCopy(
                    kicker: "The one that would not end",
                    headline: g.title,
                    body: "\(g.sessions) separate sessions\(span), \(hoursWord(g.minutes)) in all, before you finally closed it.\(est)",
                    footnote: g.runnerUp.map { "Runner-up: \($0.title), \($0.sessions) sessions." }
                )
            case .habits:
                guard let h = p.habits else { return empty }
                let best = h.habits.first { $0.habitID == h.best.habitID }
                let streak = h.best.longestStreakWeeks >= 2
                    ? "Your longest streak: \(best?.title ?? ""), \(h.best.longestStreakWeeks) weeks straight."
                    : "No habit held for two weeks in a row. Next year, then."
                let active = h.habits.filter { $0.completed > 0 }.count
                return CardCopy(
                    kicker: "Habits",
                    headline: "\(h.totalCompleted) \(h.totalCompleted == 1 ? "check-in" : "check-ins")",
                    body: "\(active) \(active == 1 ? "habit" : "habits") with at least one completion. \(streak)"
                )
            case .goals:
                guard let g = p.goals, let top = g.goals.first else { return empty }
                return CardCopy(
                    kicker: "Goals",
                    headline: hoursWord(g.totalMinutes),
                    body: "Toward \(g.goals.count == 1 ? "one goal" : "\(g.goals.count) goals"). "
                        + "Most of it went to \(top.title): \(hoursWord(top.confirmedMinutes))"
                        + (top.flavor == .byDate && top.targetMinutes > 0 ? " of the \(hoursWord(top.targetMinutes)) it asked for." : ".")
                )
            case .weeksKept:
                guard let w = p.weeksKept else { return empty }
                let rate = w.counted != 0 ? Double(w.kept) / Double(w.counted) : 0
                let tone = rate >= 0.75 ? "Disciplined." : (rate >= 0.5 ? "More hits than misses." : "Ambitious targets. We respect it.")
                return CardCopy(
                    kicker: "Weeks kept",
                    headline: "\(w.kept) of \(w.counted)",
                    body: "\(pct(rate)) of the weeks with a target ended inside it. \(tone)",
                    footnote: w.longestRun >= 2 ? "Best run: \(w.longestRun) kept weeks in a row." : nil
                )
            case .agents:
                guard let a = p.agents else { return empty }
                let top = a.topAgent.flatMap { $0.isEmpty ? nil : $0 }
                return CardCopy(
                    kicker: "Agent hours",
                    headline: hoursWord(a.minutes),
                    body: "\(a.runs) \(a.runs == 1 ? "run" : "runs") finished while you did something else: \(a.succeeded) succeeded, \(a.failed) failed."
                        + (top.map { " Busiest agent: \($0)." } ?? ""),
                    footnote: a.reviewOpen != 0 ? "\(a.reviewOpen) still waiting for your review. Just saying." : nil
                )
            case .roast:
                guard let r = p.roast else { return empty }
                let count = JSNumber.string(r.count)
                switch r.kind {
                case .skippedHabit:
                    return CardCopy(
                        kicker: "A gentle word",
                        headline: "\(r.title), skipped \(count) times",
                        body: "The habit is still active. It believes in you more than you believe in it."
                    )
                case .snoozedEnvelope:
                    return CardCopy(
                        kicker: "A gentle word",
                        headline: "\(r.title), snoozed \(count) weeks",
                        body: "Snoozing is a decision. It is just not the one you told yourself you were making."
                    )
                case .reviewBacklog:
                    return CardCopy(
                        kicker: "A gentle word",
                        headline: "\(count) blocks never confirmed",
                        body: "\(hoursWord(r.minutes ?? 0)) of planned time ended without a verdict. They are still waiting, patiently, in the review list."
                    )
                case .estimateMiss:
                    return CardCopy(
                        kicker: "A gentle word",
                        headline: "\(r.title): \(count)x the estimate",
                        body: "You said it would take a bit. It took \(hoursWord(r.minutes ?? 0)). Everyone does this. You did it the most."
                    )
                case .unknown:
                    return empty
                }
            case .outro:
                let t = p.totals
                let letters = p.archetype?.letters
                return CardCopy(
                    kicker: "That was \(p.year)",
                    headline: letters.map { "\(hoursWord(t.trackedMinutes)), \(archetypeName($0))" } ?? hoursWord(t.trackedMinutes),
                    body: t.trackedMinutes != 0
                        ? "Every number came from a block you confirmed. If it is not on the calendar, it is not real; this was real."
                        : "Nothing to wrap yet. Confirm a block or two and this deck fills itself in.",
                    footnote: letters.map { "Type \($0)" }
                )
            case .unknown:
                return empty
            }
        }
    }
}
