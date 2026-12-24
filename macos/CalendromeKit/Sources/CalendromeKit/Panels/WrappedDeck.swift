// Port of src/gui/app/lib/wrapped-deck.ts, lib/wrapped-share-spec.ts and
// the non-rendering parts of components/WrappedView.tsx: deck assembly,
// per-card visuals, navigation and the share-card spec.
//
// The server decides which cards exist (`payload.deck`, already in deck
// order after its skip rules); this only attaches copy and visuals.
//
// TODO(share image): lib/wrapped-share.ts renders a ShareSpec to a
// 1080 x 1920 PNG on a canvas: card gradient, kicker, headline, optional
// bars, body, footnote, footer, with every numeric token (`splitNumbers`)
// blurred. The native renderer belongs in the app target (CoreGraphics or
// ImageRenderer); `ShareSpec` and `WrappedShare.splitNumbers` are its input.

import Foundation

/// `WrappedCard`
public struct WrappedCard: Sendable, Hashable, Identifiable {
    public var id: WrappedCardID
    public var copy: CardCopy
    public var visual: WrappedVisual
    /// `wr-tone-<index % 4>`: which gradient the card takes.
    public var tone: Int
}

/// A labelled figure on a stats card.
public struct WrappedStat: Sendable, Hashable, Identifiable {
    public var label: String
    public var value: String
    public var id: String { label }
}

/// A row of a list card.
public struct WrappedListRow: Sendable, Hashable, Identifiable {
    public var id: String
    /// 1-based, on the top-projects list only.
    public var rank: Int?
    /// The project dot; nil draws the neutral state colour. Absent on habit and goal rows.
    public var dotColor: String?
    public var showsDot: Bool
    public var title: String
    public var value: String
    /// Background bar, 0...1; nil for none.
    public var bar: Double?
}

/// One column of a bar chart card.
public struct WrappedBarColumn: Sendable, Hashable, Identifiable {
    public var id: Int
    /// Height as a fraction of the chart, 0...1; a non-zero value is at least 3%.
    public var height: Double
    /// The peak week / hour.
    public var isHot: Bool
    /// "Week of Mar 2: 12h", "9 am: 4h"
    public var tooltip: String
}

/// One axis of the archetype card.
public struct WrappedLetter: Sendable, Hashable, Identifiable {
    public var axis: String
    public var letter: String
    /// "Planner", "Owl", ...
    public var name: String
    public var id: String { axis }
}

/// `Visual`: what a card draws between the headline and the body.
public enum WrappedVisual: Sendable, Hashable {
    case none
    case stats([WrappedStat])
    /// `ordered` numbers the rows (top projects).
    case list([WrappedListRow], ordered: Bool)
    case bars([WrappedBarColumn])
    case letters([WrappedLetter])
}

public enum WrappedDeck {
    /// `buildDeck`: payload -> ordered cards.
    public static func build(_ payload: WrappedPayload) -> [WrappedCard] {
        payload.deck.enumerated().map { index, id in
            WrappedCard(id: id, copy: Copy.Wrapped.copy(for: id, payload), visual: visual(for: id, payload), tone: index % 4)
        }
    }

    /// `Bars`: heights against the series maximum (at least 1).
    static func bars(_ values: [Int], highlight: Int?, label: (Int) -> String) -> [WrappedBarColumn] {
        let top = Double(max(values.max() ?? 0, 1))
        return values.enumerated().map { i, v in
            WrappedBarColumn(
                id: i,
                height: max(v > 0 ? 3 : 0, (Double(v) / top) * 100) / 100,
                isHot: i == highlight,
                tooltip: "\(label(i)): \(PanelFormat.hours(v))"
            )
        }
    }

    /// `Visual`
    public static func visual(for id: WrappedCardID, _ data: WrappedPayload) -> WrappedVisual {
        switch id {
        case .topProjects:
            guard let s = data.topProjects else { return .none }
            return .list(s.projects.enumerated().map { i, p in
                WrappedListRow(
                    id: p.projectID,
                    rank: i + 1,
                    dotColor: p.color.flatMap { $0.isEmpty ? nil : $0 },
                    showsDot: true,
                    title: p.name,
                    value: PanelFormat.hours(p.minutes),
                    bar: JSNumber.round(p.share * 100) / 100
                )
            }, ordered: true)
        case .archetype:
            guard let a = data.archetype else { return .none }
            let axes = [
                ("planning", a.axes.planning.letter),
                ("chronotype", a.axes.chronotype.letter),
                ("estimate", a.axes.estimate.letter),
                ("focus", a.axes.focus.letter),
            ]
            return .letters(axes.map { axis, letter in
                WrappedLetter(axis: axis, letter: letter, name: Copy.Wrapped.axisLabels[axis]?[letter] ?? "")
            })
        case .shape:
            guard let s = data.shape else { return .none }
            let peak = s.weeks.firstIndex { $0.weekStart == s.peak.weekStart }
            return .bars(bars(s.weeks.map(\.minutes), highlight: peak) { Copy.Wrapped.weekOf(Copy.Wrapped.dayWord(s.weeks[$0].weekStart)) })
        case .deepHour:
            guard let d = data.deepHour else { return .none }
            return .bars(bars(d.byHour, highlight: d.peakHour) { Copy.Wrapped.clockWord(Double($0)) })
        case .gotAway:
            guard let g = data.gotAway else { return .none }
            return .stats([
                WrappedStat(label: Copy.Wrapped.statSessions, value: String(g.sessions)),
                WrappedStat(label: Copy.Wrapped.statHours, value: PanelFormat.hours(g.minutes)),
                WrappedStat(
                    label: Copy.Wrapped.statFirstToLast,
                    value: Copy.Wrapped.firstToLast(Copy.Wrapped.dayWord(g.firstSession), Copy.Wrapped.dayWord(g.lastSession))
                ),
            ])
        case .habits:
            guard let h = data.habits else { return .none }
            return .list(h.habits.filter { $0.completed > 0 }.prefix(5).map { x in
                WrappedListRow(
                    id: String(x.habitID),
                    rank: nil,
                    dotColor: nil,
                    showsDot: false,
                    title: x.title,
                    value: Copy.Wrapped.habitRow(completed: x.completed, streakWeeks: x.longestStreakWeeks),
                    bar: nil
                )
            }, ordered: false)
        case .goals:
            guard let g = data.goals else { return .none }
            return .list(g.goals.prefix(4).map { x in
                let hasBar = x.flavor == .byDate && x.targetMinutes > 0
                return WrappedListRow(
                    id: String(x.goalID),
                    rank: nil,
                    dotColor: nil,
                    showsDot: false,
                    title: x.title,
                    value: Copy.Wrapped.hoursWord(x.confirmedMinutes),
                    bar: hasBar ? min(100, JSNumber.round(Double(x.confirmedMinutes) / Double(x.targetMinutes) * 100)) / 100 : nil
                )
            }, ordered: false)
        case .weeksKept:
            guard let w = data.weeksKept else { return .none }
            return .stats([
                WrappedStat(label: Copy.Wrapped.statKept, value: String(w.kept)),
                WrappedStat(label: Copy.Wrapped.statCounted, value: String(w.counted)),
                WrappedStat(label: Copy.Wrapped.statRate, value: Copy.Wrapped.pct(w.counted != 0 ? Double(w.kept) / Double(w.counted) : 0)),
            ])
        case .agents:
            guard let a = data.agents else { return .none }
            return .stats([
                WrappedStat(label: Copy.Wrapped.statRuns, value: String(a.runs)),
                WrappedStat(label: Copy.Wrapped.statSucceeded, value: String(a.succeeded)),
                WrappedStat(label: Copy.Wrapped.statFailed, value: String(a.failed)),
            ])
        case .intro:
            let t = data.totals
            if t.trackedMinutes == 0 { return .none }
            let tiles = [
                (Copy.Wrapped.tileWork, t.workMinutes),
                (Copy.Wrapped.tileGoals, t.goalMinutes),
                (Copy.Wrapped.tileHabits, t.habitMinutes),
            ].filter { $0.1 > 0 }
            // One tile says nothing the headline has not.
            if tiles.count < 2 { return .none }
            return .stats(tiles.map { WrappedStat(label: $0.0, value: PanelFormat.hours($0.1)) })
        default:
            return .none
        }
    }
}

/// The deck on screen: which card, and how keys and taps move it. Nothing auto-advances.
public struct WrappedViewModel: Sendable, Hashable {
    public var year: Int
    public var cards: [WrappedCard]
    public var index: Int
    /// A fetch error replaces the stage with one card.
    public var error: String?
    public var isLoaded: Bool

    /// - Parameters:
    ///   - payload: nil while loading.
    ///   - requestedYear: the route's year; with none, the server's choice, else this calendar year.
    public init(payload: WrappedPayload?, requestedYear: Int? = nil, error: String? = nil, index: Int = 0, now: Date = Date(), timeZone: TimeZone = .current) {
        cards = payload.map(WrappedDeck.build) ?? []
        isLoaded = payload != nil
        self.error = error
        year = payload?.year ?? requestedYear ?? PanelFormat.calendar(timeZone).component(.year, from: now)
        self.index = 0
        self.index = clamp(index)
    }

    public var count: Int { cards.count }

    /// The card on stage; nil while loading or on an error.
    public var current: WrappedCard? {
        error == nil && cards.indices.contains(index) ? cards[index] : nil
    }

    /// The stand-in card while loading or after a failure; nil when a real card shows.
    public var placeholder: CardCopy? {
        if let error {
            return CardCopy(kicker: Copy.Wrapped.errorKicker, headline: Copy.Wrapped.errorHeadline, body: error)
        }
        if current == nil {
            return CardCopy(kicker: Copy.Wrapped.loadingKicker(year: year), headline: Copy.Wrapped.loadingHeadline, body: "")
        }
        return nil
    }

    private func clamp(_ i: Int) -> Int {
        max(0, min(count - 1, i))
    }

    /// `go`: step by `delta`, clamped to the deck.
    public mutating func go(_ delta: Int) {
        index = clamp(index + delta)
    }

    public enum Key: Sendable, Hashable { case right, left, space, enter, home, end, escape }
    public enum Outcome: Sendable, Hashable {
        case stay
        /// Leave the deck for the week view.
        case exit
    }

    /// Arrow keys, Space / Enter, Home / End; Escape leaves.
    public mutating func handle(_ key: Key) -> Outcome {
        switch key {
        case .right, .space, .enter: go(1)
        case .left: go(-1)
        case .home: index = 0
        case .end: index = max(0, count - 1)
        case .escape: return .exit
        }
        return .stay
    }

    /// A press and release on the stage: a horizontal swipe past 48pt steps
    /// (left = next); a tap (under 8pt of travel) on the left third goes
    /// back, anywhere else advances.
    public mutating func pointer(downX: Double, downY: Double, upX: Double, upY: Double, stageMinX: Double, stageWidth: Double) {
        let dx = upX - downX
        let dy = upY - downY
        if abs(dx) > 48, abs(dx) > abs(dy) {
            go(dx < 0 ? 1 : -1)
        } else if abs(dx) < 8, abs(dy) < 8 {
            go(upX - stageMinX < stageWidth / 3 ? -1 : 1)
        }
    }

    public var canGoBack: Bool { index > 0 }
    public var canGoForward: Bool { index < count - 1 }
    public var canDownload: Bool { current != nil }

    /// "Card 3 of 9"
    public var positionLabel: String { Copy.Wrapped.position(index + 1, of: count) }

    /// The progress segments along the top.
    public enum Segment: Sendable, Hashable { case done, now, ahead }
    public var segments: [Segment] {
        cards.indices.map { $0 < index ? .done : ($0 == index ? .now : .ahead) }
    }

    /// The year arrows.
    public var previousYear: Int { year - 1 }
    public var nextYear: Int { year + 1 }
    public var regionLabel: String { Copy.Wrapped.regionLabel(year: year) }
}

/// `ShareSpec`: what the share card draws for a given card.
public struct ShareSpec: Sendable, Hashable {
    public var title: String
    public var kicker: String
    public var headline: String
    public var body: String
    public var footnote: String?
    public var footer: String
    /// Optional bar series under the headline (shape, deep hour, top projects).
    public var bars: [Int]?
    public var filename: String
}

public enum WrappedShare {
    /// `shareSpec`
    public static func spec(for card: WrappedCard, _ payload: WrappedPayload) -> ShareSpec {
        var bars: [Int]?
        if card.id == .shape, let shape = payload.shape {
            bars = shape.weeks.map(\.minutes)
        } else if card.id == .deepHour, let deepHour = payload.deepHour {
            bars = deepHour.byHour
        } else if card.id == .topProjects, let top = payload.topProjects {
            bars = top.projects.map(\.minutes)
        }
        return ShareSpec(
            title: Copy.Wrapped.shareTitle(year: payload.year),
            kicker: card.copy.kicker,
            headline: card.copy.headline,
            body: card.copy.body,
            footnote: card.copy.footnote,
            footer: Copy.Wrapped.shareFooter,
            bars: bars,
            filename: "calendrome-wrapped-\(payload.year)-\(card.id.rawValue.replacingOccurrences(of: "_", with: "-")).png"
        )
    }

    /// A run of text, flagged when it is a number the share card should blur.
    public struct Token: Sendable, Hashable {
        public var text: String
        public var numeric: Bool
    }

    /// `splitNumbers`: "744 hours, 13%" -> ["744"], [" hours, "], ["13%"].
    /// A figure keeps its unit suffix ("420h", "10.5x", "11:15") so the blur
    /// covers the whole number. Matches `/\d[\d.,:]*[a-z%]*/gi`.
    public static func splitNumbers(_ text: String) -> [Token] {
        let chars = Array(text)
        func isDigit(_ c: Character) -> Bool { c.isASCII && c.isNumber }
        func isSuffix(_ c: Character) -> Bool { c == "%" || (c.isASCII && c.isLetter) }
        var out: [Token] = []
        var plain = ""
        var i = 0
        while i < chars.count {
            guard isDigit(chars[i]) else {
                plain.append(chars[i])
                i += 1
                continue
            }
            var j = i + 1
            while j < chars.count, isDigit(chars[j]) || chars[j] == "." || chars[j] == "," || chars[j] == ":" { j += 1 }
            while j < chars.count, isSuffix(chars[j]) { j += 1 }
            if !plain.isEmpty {
                out.append(Token(text: plain, numeric: false))
                plain = ""
            }
            out.append(Token(text: String(chars[i..<j]), numeric: true))
            i = j
        }
        if !plain.isEmpty { out.append(Token(text: plain, numeric: false)) }
        return out
    }
}
