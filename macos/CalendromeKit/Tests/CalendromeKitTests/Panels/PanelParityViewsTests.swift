// The budget and insights view models against the React SPA's own rows
// (EnvelopeRowView, WeekTiles, ProjectRow, GoalRow, HabitRow, TrendCard,
// TotalsTable, LookaheadPanel), recorded in Fixtures/panels/ts-parity.json.

import Foundation
import Testing
@testable import CalendromeKit

@Suite("Parity with the React SPA: budget and insights")
struct PanelParityViewsTests {
    let p: Parity

    init() throws {
        p = try Parity()
    }

    // MARK: BudgetView.tsx

    @Test("budget rows as rendered, per view: cells, pill, cover menu, editor value", arguments: Parity.views)
    func budget(_ view: String) {
        let model = BudgetViewModel(weekStart: p.weekStart, envelopes: p.envelopes, supply: p.week.supply, meta: p.meta, view: CategoryView(rawValue: view))
        let swift = JSON.array(model.groups.map { g in
            .object([
                "category": .string(g.category),
                "rows": .array(g.rows.map { r in
                    .object([
                        "key": .string(r.id),
                        "classes": .from(["env-row", "st-\(r.state.rawValue)"] + (r.isSub ? ["env-sub"] : [])),
                        "color": .string(r.color),
                        "title": .string(r.title),
                        "type": .from(r.typeLabel),
                        "score": .from(r.weekScore),
                        "fill": .number(r.fraction * 100),
                        "status": .string(r.statusLine),
                        "statusClasses": .from(["env-status", "env-status-\(r.funding.rawValue)"]),
                        "assigned": .string(r.assigned),
                        "assignTitle": .string(Copy.Budget.assignTooltip),
                        "activity": .string(r.activity),
                        "pill": .object([
                            "text": .string(r.pill),
                            "title": .string(r.pillTooltip),
                            "classes": .from(["pill", "pill-\(r.funding.rawValue)"]),
                            "disabled": .bool(!r.isPullable),
                        ]),
                        "menuHead": .string(r.pullHeading),
                        "menuEmpty": .from(r.noSourcesText),
                        "sources": .array(r.sources.map { .object(["title": .string($0.title), "free": .string($0.free)]) }),
                        "input": .string(r.assignInitial),
                    ])
                }),
            ])
        })
        p.expectSame(swift, p.ts.at("budget", view), "budget[\(view)]")
        #expect(!model.groups.isEmpty)
    }

    // MARK: InsightsView.tsx

    func tilesJSON(_ tiles: [InsightsTile]) -> JSON {
        .array(tiles.map {
            .object(["classes": .from(["ins-tile", "st-\($0.state.rawValue)"]), "label": .string($0.label), "value": .string($0.value), "note": .string($0.note)])
        })
    }

    func barJSON(_ bar: InsightsBar) -> JSON {
        .object([
            "label": .string(bar.accessibilityLabel),
            "segs": .array([.number(bar.confirmed * 100), .number(bar.scheduled * 100)]),
            "mark": .from(bar.mark.map { $0 * 100 }),
        ])
    }

    func entriesJSON(_ d: LookaheadDayModel) -> JSON {
        if d.entries.isEmpty {
            let none: [String: JSON] = [
                "classes": .from(["ins-entry", "ins-entry-none"]), "time": .null, "title": .null, "kind": .null,
                "min": .null, "color": .null, "text": .from(d.emptyText),
            ]
            return .array([.object(none)])
        }
        return .array(d.entries.map { e in
            let kind: String = e.kindLabel ?? ""
            let text: String = e.time + e.title + kind + e.minutes
            let entry: [String: JSON] = [
                "classes": .from(["ins-entry", "ins-entry-\(e.kind.rawValue)"]),
                "time": .string(e.time),
                "title": .string(e.title),
                "kind": .from(e.kindLabel),
                "min": .string(e.minutes),
                "color": .string(e.color),
                "text": .string(text),
            ]
            return .object(entry)
        })
    }

    func projectJSON(_ r: ProjectInsightRow) -> JSON {
        let figs: [String] = r.figures + [r.overBy].compactMap { $0 }
        let o: [String: JSON] = [
            "classes": .from(["ins-row", "st-\(r.state.rawValue)"]),
            "title": .string(r.title),
            "state": .string(r.stateLabel),
            "bar": barJSON(r.bar),
            "figs": .array([.from(figs)]),
        ]
        return .object(o)
    }

    func sparkJSON(_ c: GoalSparkColumn) -> JSON {
        var classes: [String] = ["ins-spark-col"]
        if c.met { classes.append("met") }
        if c.isCurrent { classes.append("current") }
        let ask: Double? = c.ask.map { $0 * 100 }
        let o: [String: JSON] = [
            "classes": .from(classes),
            "title": .string(c.tooltip),
            "label": .string(c.label),
            "planned": .number(c.planned * 100),
            "confirmed": .number(c.confirmed * 100),
            "ask": .from(ask),
        ]
        return .object(o)
    }

    func goalJSON(_ r: GoalInsightRow) -> JSON {
        let o: [String: JSON] = [
            "classes": .from(["ins-row", "st-\(r.state.rawValue)"]),
            "title": .string(r.title),
            "kind": .string(r.kind),
            "state": .string(r.paceText),
            "pace": .string(r.pace.rawValue),
            "bar": barJSON(r.bar),
            "figs": .array([.from(r.figures), .from([r.paceLine])]),
            "sparkLabel": .string(r.sparkLabel),
            "spark": .array(r.spark.map(sparkJSON)),
        ]
        return .object(o)
    }

    func habitCellJSON(_ c: HabitWeekCell) -> JSON {
        var classes: [String] = ["ins-week-cell"]
        if c.fill == .met { classes.append("met") }
        if c.fill == .partial { classes.append("partial") }
        if c.isCurrent { classes.append("current") }
        let o: [String: JSON] = ["classes": .from(classes), "title": .string(c.tooltip), "done": .string(String(c.done))]
        return .object(o)
    }

    func habitJSON(_ r: HabitInsightRow) -> JSON {
        let o: [String: JSON] = [
            "classes": .from(["ins-row", "st-\(r.state.rawValue)"]),
            "title": .string(r.title),
            "dots": .string(r.meter.dotString),
            "num": .string(r.meter.fraction),
            "meterTitle": .string(r.meter.tooltip),
            "streak": .string(r.streak),
            "streakWeeks": .number(Double(r.streakWeeks)),
            "weeksLabel": .string(r.weeksLabel),
            "cells": .array(r.weeks.map(habitCellJSON)),
        ]
        return .object(o)
    }

    func trendBarJSON(_ b: TrendBar) -> JSON {
        let o: [String: JSON] = [
            "classes": .from(["ins-trend-bar", "st-\(b.state.rawValue)"]),
            "title": .string(b.tooltip),
            "x": .number(b.x),
            "width": .number(b.width),
            "confirmedY": .number(b.confirmedY),
            "confirmedHeight": .number(b.confirmedHeight),
            "scheduledY": .number(b.scheduledY),
            "scheduledHeight": .number(b.scheduledHeight),
            "assignedY": .from(b.assignedY),
        ]
        return .object(o)
    }

    func trendJSON(_ card: TrendCardModel) -> JSON {
        let axis: [JSON] = [.number(card.padding), .number(card.width - card.padding), .number(card.axisY)]
        let o: [String: JSON] = [
            "title": .string(card.title),
            "aria": .string(card.accessibilityLabel),
            "viewBox": .string("0 0 \(Int(card.width)) \(Int(card.height))"),
            "axis": .array(axis),
            "labels": .from(card.weekLabels),
            "bars": .array(card.bars.map(trendBarJSON)),
        ]
        return .object(o)
    }

    func riskJSON(_ r: RiskItem) -> JSON {
        // The SPA sets a space between the project dot and the title.
        let lead: String = r.dotColor != nil ? " " : ""
        let strong: [String] = r.text.filter(\.strong).map(\.text)
        let o: [String: JSON] = [
            "classes": .from(["ins-risk-item", "st-\(r.state.rawValue)"]),
            "text": .string(lead + r.plain),
            "strong": .from(strong),
            "dot": .from(r.dotColor),
        ]
        return .object(o)
    }

    func dayJSON(_ d: LookaheadDayModel) -> JSON {
        var classes: [String] = ["ins-day"]
        if d.isOverbooked { classes.append("overbooked") }
        if d.isToday { classes.append("today") }
        let mark: Double? = d.mark.map { $0 * 100 }
        let o: [String: JSON] = [
            "classes": .from(classes),
            "head": .from([d.heading, d.totals]),
            "capLabel": .string(d.capLabel),
            "capTitle": .string(d.capTooltip),
            "fill": .number(d.fill * 100),
            "mark": .from(mark),
            "room": .string(d.room),
            "roomOver": .bool(d.isOverbooked),
            "entries": entriesJSON(d),
        ]
        return .object(o)
    }

    func lookaheadJSON(_ look: LookaheadModel) -> JSON {
        var risks: [JSON] = []
        if look.overText == nil {
            if let nothing = look.nothingAtRisk {
                let o: [String: JSON] = ["classes": .from(["ins-risk-item", "st-done"]), "text": .string(nothing), "strong": .array([]), "dot": .null]
                risks = [.object(o)]
            } else {
                risks = look.risks.map(riskJSON)
            }
        }
        let noDays: [String] = [look.overText, look.noDaysText].compactMap { $0 }
        let count: JSON = look.overText == nil ? .number(Double(look.risks.count)) : .null
        let o: [String: JSON] = [
            "over": .from(look.overText),
            "tiles": tilesJSON(look.tiles),
            "riskCount": count,
            "risks": .array(risks),
            "noDays": .from(noDays),
            "days": .array(look.days.map(dayJSON)),
        ]
        return .object(o)
    }

    func totalsJSON(_ rows: [TrendTotalsRow]?) -> JSON {
        guard let rows else { return .null }
        return .array(rows.map { row in
            let o: [String: JSON] = ["cells": .from(row.cells), "over": .bool(row.isOvercommitted)]
            return JSON.object(o)
        })
    }

    func insightsJSON(_ m: InsightsViewModel) -> JSON {
        let o: [String: JSON] = [
            "tiles": tilesJSON(m.tiles),
            "projects": .array(m.projects.map(projectJSON)),
            "goals": .array(m.goals.map(goalJSON)),
            "habits": .array(m.habits.map(habitJSON)),
            "trend": .array(m.trend.map(trendJSON)),
            "totals": totalsJSON(m.totals),
            "lookahead": lookaheadJSON(m.lookahead),
        ]
        return .object(o)
    }

    /// The insights rows render with a fixed colour in the recording; only
    /// the trend cards and look-ahead entries carry the project colour.
    func model(_ data: InsightsPayload, _ view: String) -> InsightsViewModel {
        InsightsViewModel(data: data, meta: p.meta, view: CategoryView(rawValue: view), timeZone: p.timeZone)
    }

    @Test("the insights view as rendered, per view", arguments: Parity.views)
    func insights(_ view: String) throws {
        let data = try Fixtures.decode(InsightsPayload.self, get: "insights")
        p.expectSame(insightsJSON(model(data, view)), p.ts.at("insights", view), "insights[\(view)]")
    }

    @Test("a troubled week: an overbooked day, asks that cannot fit, due tasks unplaced, a block in progress", arguments: Parity.views)
    func troubled(_ view: String) throws {
        let data: InsightsPayload = try p.ts.at("insightsInputs", "troubled").decode()
        let m = model(data, view)
        p.expectSame(insightsJSON(m), p.ts.at("insights", "troubled-\(view)"), "insights[troubled-\(view)]")
        if view == "all" {
            #expect(m.lookahead.risks.map(\.id) == ["day:2026-10-16", "asks", "due:501", "due:502", "review"])
        }
    }

    @Test("a week that is over, and a week still wholly ahead with nothing at risk")
    func overAndAhead() throws {
        let over: InsightsPayload = try p.ts.at("insightsInputs", "over").decode()
        p.expectSame(insightsJSON(model(over, "all")), p.ts.at("insights", "over"), "insights[over]")
        let ahead: InsightsPayload = try p.ts.at("insightsInputs", "ahead").decode()
        let m = model(ahead, "work")
        p.expectSame(insightsJSON(m), p.ts.at("insights", "ahead"), "insights[ahead]")
        #expect(m.lookahead.nothingAtRisk != nil)
        #expect(m.totals == nil)
    }
}
