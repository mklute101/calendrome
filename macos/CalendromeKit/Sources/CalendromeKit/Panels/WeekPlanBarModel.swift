// Port of src/gui/app/lib/week-plan.ts, components/WeekPlanBar.tsx and the
// applyMode / lockWeek flows of components/WeekView.tsx.
//
// The bar never decides on its own clock whether a week is over: a click on
// the switch of a finished week is refused by the server, whose reason
// shows in an error toast.

import Foundation

public enum WeekPlanText {
    /// `MODE_ORDER`
    public static let modeOrder: [WeekMode] = [.light, .perfect, .normal, .ambitious]

    /// `hours`: "10h", "5.25h" (two decimals at most, unlike fmtHours).
    static func hours(_ minutes: Int) -> String {
        JSNumber.trimmed(Double(minutes) / 60, 2) + "h"
    }

    /// `modeTitle`: what a mode means and the configured factor.
    public static func modeTitle(_ mode: WeekMode, factors: [String: Double]) -> String {
        let percent = Int(JSNumber.round((factors[mode.rawValue] ?? 1) * 100))
        return Copy.Plan.modeTitle(hint: Copy.Plan.modeHint(mode), percent: percent)
    }

    /// `ceilingLine`: "Client work: 10h to 5h (billable)".
    public static func ceilingLine(_ c: ModeCeiling) -> String {
        Copy.Plan.ceilingLine(title: c.title, standing: hours(c.standingMinutes), scaled: hours(c.minutes), billable: c.billable)
    }

    /// `lockLabel`: the lock state in plain words.
    public static func lockLabel(lockedAt: String?, revisions: Int, finished: Bool) -> String {
        guard let lockedAt, !lockedAt.isEmpty else {
            return finished ? Copy.Plan.neverLocked : Copy.Plan.notLocked
        }
        return revisions > 0 ? Copy.Plan.lockedRevised(revisions) : Copy.Plan.locked
    }

    public static func lockLabel(_ plan: WeekPlanPayload) -> String {
        lockLabel(lockedAt: plan.lockedAt, revisions: plan.revisions, finished: plan.finished)
    }

    /// `summaryRows`: everything with a verdict or a deliberate snooze.
    /// Untargeted, inactive and unrecorded envelopes say nothing useful.
    public static func summaryRows(_ envelopes: [KeptEnvelopeSummary]) -> [KeptEnvelopeSummary] {
        envelopes.filter { [.kept, .missed, .over, .snoozed].contains($0.status) }
    }
}

/// Ceilings the last mode change asked about (the confirm step).
public struct PendingMode: Sendable, Hashable {
    public var mode: WeekMode
    public var ceilings: [ModeCeiling]

    public init(mode: WeekMode, ceilings: [ModeCeiling]) {
        self.mode = mode
        self.ceilings = ceilings
    }

    /// `setPendingMode` after a mode call: nil when nothing needs confirming.
    public init?(mode: WeekMode, result: WeekModeResult) {
        guard !result.needsConfirmation.isEmpty else { return nil }
        self.init(mode: mode, ceilings: result.needsConfirmation)
    }
}

public struct ModeButtonModel: Sendable, Hashable, Identifiable {
    public var mode: WeekMode
    public var label: String
    /// `aria-pressed`: the week's current mode.
    public var isActive: Bool
    public var isDisabled: Bool
    public var tooltip: String
    public var id: String { mode.rawValue }
}

public struct CeilingRowModel: Sendable, Hashable, Identifiable {
    public var envelopeID: String
    /// "Aurelia Luxe rebrand: 20h to 10h (billable)"
    public var line: String
    public var isPicked: Bool
    public var id: String { envelopeID }
}

/// The confirm step: tick the ceilings to scale, or leave them standing.
public struct PlanConfirmModel: Sendable, Hashable {
    public var mode: WeekMode
    public var heading: String
    public var rows: [CeilingRowModel]
    /// The ticked ids, in list order: what "Scale selected" sends.
    public var pickedIDs: [String]
    public var scaleLabel: String
    /// Disabled while busy or with nothing ticked.
    public var scaleDisabled: Bool
    public var leaveLabel: String
    public var leaveDisabled: Bool
}

public struct PlanLineModel: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var line: String
    public var status: KeptStatus
    /// How the line is coloured: `over` always warns; `missed` only once the
    /// week is over (mid-week, "short" is where things stand, not a verdict).
    public var tone: Tone

    public enum Tone: Sendable, Hashable { case normal, warning, muted }
}

/// The week plan bar: mode switch, lock, the kept-week line.
public struct WeekPlanBarModel: Sendable, Hashable {
    public var modes: [ModeButtonModel]
    /// "Not locked", "Locked, revised 2 times", ...
    public var lockLabel: String
    public var isLocked: Bool
    /// The lock button shows only on an unlocked week that is not over.
    public var showsLockButton: Bool
    public var lockDisabled: Bool
    /// "set out to do X, did Y", from the server.
    public var keptLine: String
    /// The per-envelope lines; the Detail toggle shows only when there are any.
    public var detail: [PlanLineModel]
    public var showsDetailToggle: Bool
    public var detailToggleLabel: String
    public var isDetailOpen: Bool
    /// A finished week is a record: quieter switch, final colours on the lines.
    public var isFinished: Bool
    public var confirm: PlanConfirmModel?

    public init(
        plan: WeekPlanPayload,
        pending: PendingMode? = nil,
        picked: Set<String> = [],
        busy: Bool = false,
        detailOpen: Bool = false
    ) {
        isFinished = plan.finished
        modes = WeekPlanText.modeOrder.map { mode in
            ModeButtonModel(
                mode: mode,
                label: Copy.Plan.mode(mode),
                isActive: plan.mode == mode,
                isDisabled: busy,
                tooltip: plan.finished ? Copy.Plan.finishedTooltip : WeekPlanText.modeTitle(mode, factors: plan.factors)
            )
        }
        lockLabel = WeekPlanText.lockLabel(plan)
        isLocked = !(plan.lockedAt ?? "").isEmpty
        showsLockButton = !isLocked && !plan.finished
        lockDisabled = busy
        keptLine = plan.summary.line
        let finished = plan.finished
        detail = WeekPlanText.summaryRows(plan.summary.envelopes).map { e in
            let tone: PlanLineModel.Tone
            switch e.status {
            case .over: tone = .warning
            case .missed: tone = finished ? .warning : .normal
            case .snoozed: tone = .muted
            default: tone = .normal
            }
            return PlanLineModel(id: "\(e.envelopeType.rawValue):\(e.envelopeID)", title: e.title, line: e.line, status: e.status, tone: tone)
        }
        showsDetailToggle = !detail.isEmpty
        isDetailOpen = detailOpen && !detail.isEmpty
        detailToggleLabel = detailOpen ? Copy.Plan.hideDetail : Copy.Plan.detail
        confirm = pending.map { pending in
            let pickedIDs = pending.ceilings.map(\.envelopeID).filter(picked.contains)
            return PlanConfirmModel(
                mode: pending.mode,
                heading: Copy.Plan.confirmHead(Copy.Plan.mode(pending.mode)),
                rows: pending.ceilings.map {
                    CeilingRowModel(envelopeID: $0.envelopeID, line: WeekPlanText.ceilingLine($0), isPicked: picked.contains($0.envelopeID))
                },
                pickedIDs: pickedIDs,
                scaleLabel: Copy.Plan.scaleSelected,
                scaleDisabled: busy || pickedIDs.isEmpty,
                leaveLabel: Copy.Plan.leaveStanding,
                leaveDisabled: busy
            )
        }
    }
}

public enum WeekPlanFlows {
    /// `applyMode`: one click scales the flexible envelopes. Committed
    /// ceilings come back under `needsConfirmation`, untouched; a second
    /// call names the ticked ones in `confirmCeilings`. After a success set
    /// the pending state to `PendingMode(mode:result:)`.
    public static func setMode(_ mode: WeekMode, week: String, confirmCeilings: [String]? = nil) -> PanelMutation {
        PanelMutation(call: .setWeekMode(week: week, mode: mode, confirmCeilings: confirmCeilings)) { result in
            guard case let .weekMode(res) = result else { return [] }
            return [.info(Copy.Toast.modeApplied(
                Copy.Plan.mode(mode),
                adjusted: res.changed.count + res.restored.count,
                kept: res.keptManual.count + res.keptSnoozed.count,
                waiting: res.needsConfirmation.count
            ))]
        }
    }

    /// "Scale selected": the same call, naming the ticked ceilings.
    public static func confirmCeilings(_ confirm: PlanConfirmModel, week: String) -> PanelMutation {
        setMode(confirm.mode, week: week, confirmCeilings: confirm.pickedIDs)
    }

    /// The pending state after a mode call succeeded.
    public static func pending(after result: APICallResult, mode: WeekMode) -> PendingMode? {
        guard case let .weekMode(res) = result else { return nil }
        return PendingMode(mode: mode, result: res)
    }

    /// `lockWeek`: snapshots the week's intent.
    public static func lock(week: String) -> PanelMutation {
        PanelMutation(call: .lockWeek(week: week), toast: .info(Copy.Toast.weekLocked))
    }
}
