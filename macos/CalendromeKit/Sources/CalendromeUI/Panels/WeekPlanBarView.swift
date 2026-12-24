// Replaces components/WeekPlanBar.tsx: the mode switch, the lock, the
// kept-week line with its detail, and the confirm step for committed
// ceilings. Natively it also carries the supply chip and the overcommit
// hint (#126). Renders nothing until the plan loads, as the SPA does.

import SwiftUI
import CalendromeKit

public struct WeekPlanBarView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.theme) private var theme

    public init() {}

    public var body: some View {
        let state = PanelsState.of(context)
        if let model = state.planBarModel() {
            let supply = state.supplySummary()
            VStack(alignment: .leading, spacing: 8) {
                row(model, supply, state)
                if let hint = supply?.hint, state.showsOvercommitHint {
                    OvercommitHintView(hint: hint, state: state)
                }
                if let confirm = model.confirm {
                    confirmStep(confirm, state)
                }
                if model.isDetailOpen {
                    detail(model)
                }
            }
            .padding(EdgeInsets(DesignTokens.Spacing.planBarPadding))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.color(.surface))
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.radiusLarge))
            .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.radiusLarge).strokeBorder(theme.color(.border), lineWidth: 1))
            .padding(.horizontal, 10)
            .padding(.top, 10)
            .padding(.bottom, 4)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Copy.Plan.barLabel)
            .accessibilityIdentifier("weekPlanBar")
        }
    }

    /// One line when the column is wide enough; otherwise the kept-week
    /// line and the supply chip drop to a second line (`.week-plan-row` wraps).
    private func row(_ model: WeekPlanBarModel, _ supply: SupplySummaryModel?, _ state: PanelsState) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                controls(model, state, showsLabel: true)
                keptLine(model, lines: 1)
                Spacer(minLength: 0)
                trailing(model, supply, state)
            }
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { controls(model, state, showsLabel: true) }
                    HStack(spacing: 10) { controls(model, state, showsLabel: false) }
                }
                HStack(spacing: 10) {
                    keptLine(model, lines: 2)
                    Spacer(minLength: 0)
                    trailing(model, supply, state)
                }
            }
            // The column is too narrow for the pills (the terminal or
            // both panes are open): every control stays reachable as a
            // menu and icon buttons instead of being cut at the edge.
            compactRow(model, supply, state)
        }
    }

    private func compactRow(_ model: WeekPlanBarModel, _ supply: SupplySummaryModel?, _ state: PanelsState) -> some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(model.modes) { mode in
                    Button(mode.label) { act { await state.setMode(mode.mode) } }
                        .disabled(mode.isDisabled || mode.isActive)
                        .help(mode.tooltip)
                }
            } label: {
                Text(model.modes.first { $0.isActive }?.label ?? Copy.Plan.modeLabel)
                    .textStyle(TextStyles.planBar, color: .text2)
                    .lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(model.isFinished)
            .help(Copy.Plan.modeLabel)
            .accessibilityLabel(Copy.Plan.modeLabel)
            .accessibilityIdentifier("plan.mode.menu")
            if model.showsLockButton {
                Button { act { await state.lockWeek() } } label: { Image(systemName: "lock.open") }
                    .buttonStyle(PanelButtonStyle())
                    .disabled(model.lockDisabled)
                    .help("\(Copy.Plan.lockButton). \(Copy.Plan.lockTooltip)")
                    .accessibilityLabel(Copy.Plan.lockButton)
                    .accessibilityIdentifier("plan.lock")
            } else {
                Image(systemName: model.isLocked ? "lock.fill" : "lock.open")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.color(model.isLocked ? .text2 : .textMuted))
                    .help(model.lockLabel)
                    .accessibilityLabel(model.lockLabel)
                    .accessibilityIdentifier("plan.lockLabel")
            }
            Spacer(minLength: 0)
            if let supply {
                Button {
                    if supply.isOvercommitted {
                        if state.showsOvercommitHint { state.dismissHint() } else { state.showHint() }
                    } else {
                        router.go(.budget)
                    }
                } label: {
                    Text(supply.value)
                        .monospacedDigit()
                        .textStyle(TextStyles.planBar, color: supply.isOvercommitted ? .stOverspent : .text2)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .help("\(supply.label) \(supply.value). \(supply.tooltip)")
                .accessibilityLabel("\(supply.label) \(supply.value)")
                .accessibilityIdentifier("plan.supply")
            }
            if model.showsDetailToggle {
                Button { state.planDetailOpen.toggle() } label: {
                    Image(systemName: model.isDetailOpen ? "chevron.up" : "chevron.down")
                }
                .buttonStyle(PanelButtonStyle(active: model.isDetailOpen))
                .help(model.detailToggleLabel)
                .accessibilityLabel(model.detailToggleLabel)
                .accessibilityIdentifier("plan.detail")
            }
        }
    }

    @ViewBuilder private func controls(_ model: WeekPlanBarModel, _ state: PanelsState, showsLabel: Bool) -> some View {
        if showsLabel {
            Text(Copy.Plan.modeLabel).textStyle(TextStyles.planLabel).fixedSize()
        }
        SegmentedPills(
            label: Copy.Plan.modeLabel, name: "plan.mode",
            segments: model.modes.map {
                PillSegment(id: $0.mode.rawValue, label: $0.label, tooltip: $0.tooltip, isActive: $0.isActive, isDisabled: $0.isDisabled)
            },
            muted: model.isFinished
        ) { raw in
            guard let mode = model.modes.first(where: { $0.mode.rawValue == raw })?.mode else { return }
            act { await state.setMode(mode) }
        }
        HStack(spacing: 4) {
            Image(systemName: model.isLocked ? "lock.fill" : "lock.open")
                .font(.system(size: 10))
                .accessibilityHidden(true)
            Text(model.lockLabel)
        }
        .textStyle(TextStyles.planBar, color: model.isLocked ? .text2 : .textMuted)
        .fixedSize()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("plan.lockLabel")
        if model.showsLockButton {
            Button(Copy.Plan.lockButton) { act { await state.lockWeek() } }
                .buttonStyle(PanelButtonStyle())
                .fixedSize()
                .disabled(model.lockDisabled)
                .help(Copy.Plan.lockTooltip)
                .accessibilityIdentifier("plan.lock")
        }
    }

    private func keptLine(_ model: WeekPlanBarModel, lines: Int) -> some View {
        Text(model.keptLine)
            .textStyle(TextStyles.planBar)
            .lineLimit(lines)
            .fixedSize(horizontal: lines == 1, vertical: true)
            .help(model.keptLine)
            .accessibilityIdentifier("plan.kept")
    }

    @ViewBuilder private func trailing(_ model: WeekPlanBarModel, _ supply: SupplySummaryModel?, _ state: PanelsState) -> some View {
        if let supply { supplyChip(supply, state) }
        if model.showsDetailToggle {
            Button(model.detailToggleLabel) { state.planDetailOpen.toggle() }
                .buttonStyle(PanelButtonStyle(active: model.isDetailOpen))
                .fixedSize()
                .accessibilityIdentifier("plan.detail")
        }
    }

    /// "To assign 40.9h", or the red "Overcommitted 7.8h" that reopens the hint.
    private func supplyChip(_ supply: SupplySummaryModel, _ state: PanelsState) -> some View {
        Button {
            if supply.isOvercommitted {
                if state.showsOvercommitHint { state.dismissHint() } else { state.showHint() }
            } else {
                router.go(.budget)
            }
        } label: {
            HStack(spacing: 5) {
                if supply.isOvercommitted {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9)).accessibilityHidden(true)
                }
                Text(supply.label)
                Text(supply.value).monospacedDigit().fontWeight(.semibold)
            }
            .lineLimit(1)
            .fixedSize()
            .textStyle(TextStyles.planBar, color: supply.isOvercommitted ? .stOverspent : .text2)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(Capsule().fill(supply.isOvercommitted ? theme.color(.stOverspent).opacity(0.12) : theme.color(.surface2)))
            .overlay(Capsule().strokeBorder(theme.color(supply.isOvercommitted ? .stOverspent : .border).opacity(supply.isOvercommitted ? 0.5 : 1), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(supply.tooltip)
        .accessibilityLabel("\(supply.label) \(supply.value)")
        .accessibilityHint(supply.isOvercommitted ? Copy.Native.showHint : Copy.Native.openBudget)
        .accessibilityIdentifier("plan.supply")
    }

    private func confirmStep(_ confirm: PlanConfirmModel, _ state: PanelsState) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(confirm.heading)
                .textStyle(TextStyles.planBar)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 2)
            ForEach(confirm.rows) { row in
                Toggle(isOn: Binding(get: { row.isPicked }, set: { _ in state.toggleCeiling(row.envelopeID) })) {
                    Text(row.line).textStyle(TextStyles.planBar, color: .text2)
                }
                .toggleStyle(.checkbox)
                .accessibilityIdentifier("plan.ceiling.\(row.envelopeID)")
            }
            HStack(spacing: 8) {
                Button(confirm.scaleLabel) { act { await state.confirmCeilings() } }
                    .buttonStyle(PanelButtonStyle(active: true))
                    .disabled(confirm.scaleDisabled)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("plan.confirm.scale")
                Button(confirm.leaveLabel) { state.dismissPending() }
                    .buttonStyle(PanelButtonStyle())
                    .disabled(confirm.leaveDisabled)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("plan.confirm.leave")
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.color(.surface2))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.radius))
        .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.radius).strokeBorder(theme.color(.stUnderfunded), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Copy.Plan.confirmLabel)
        .accessibilityIdentifier("plan.confirm")
    }

    private func detail(_ model: WeekPlanBarModel) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            theme.color(.borderSoft).frame(height: 1).padding(.bottom, 2)
            ForEach(model.detail) { line in
                Text("\(Text(line.title).font(theme.font(TextStyles.planLineTitle)).foregroundStyle(theme.color(.text))) \(Text(line.line).font(theme.font(TextStyles.planBar)).foregroundStyle(theme.color(color(line.tone))))")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("plan.line.\(line.id)")
            }
        }
        .accessibilityIdentifier("plan.detailList")
    }

    private func color(_ tone: PlanLineModel.Tone) -> ColorToken {
        switch tone {
        case .normal: .text2
        case .warning: .stOverspent
        case .muted: .textMuted
        }
    }
}

/// The overcommit hint (#126): what is wrong, the fix, where to start.
/// Dismissible, never blocking.
struct OvercommitHintView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.theme) private var theme
    let hint: OvercommitHintModel
    let state: PanelsState

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(theme.color(.stOverspent))
                .font(.system(size: 12))
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("\(Text(hint.headline).font(theme.font(TextStyles.planLineTitle)).foregroundStyle(theme.color(.text))) \(Text(hint.fix).font(theme.font(TextStyles.planBar)).foregroundStyle(theme.color(.text2)))")
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    ForEach(hint.suggestions) { suggestion in
                        Button(suggestion.label) { state.beginAssign(suggestion.row) }
                            .buttonStyle(PanelButtonStyle())
                            .help(Copy.Native.trimTooltip)
                            .accessibilityIdentifier("plan.hint.trim.\(suggestion.id)")
                    }
                    Button(Copy.Native.openBudget) { router.go(.budget) }
                        .buttonStyle(PanelButtonStyle())
                        .accessibilityIdentifier("plan.hint.budget")
                }
            }
            Spacer(minLength: 0)
            Button { state.dismissHint() } label: { Image(systemName: "xmark") }
                .buttonStyle(PanelButtonStyle(compact: true))
                .help(Copy.Native.dismissHint)
                .accessibilityLabel(Copy.Native.dismissHint)
                .accessibilityIdentifier("plan.hint.dismiss")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.color(.stOverspent).opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.radius))
        .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.radius).strokeBorder(theme.color(.stOverspent).opacity(0.45), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plan.hint")
    }
}
