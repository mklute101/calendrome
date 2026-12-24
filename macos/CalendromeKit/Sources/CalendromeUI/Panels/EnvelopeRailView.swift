// Replaces components/EnvelopeRail.tsx: the week's budget state beside
// the grid. The rail owns its width: a 232pt card, or a 34pt strip when
// collapsed. Rows are in RailRowView.swift.

import SwiftUI
import CalendromeKit

public struct EnvelopeRailView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.theme) private var theme
    /// The window is too narrow for the open rail beside its panes.
    @Environment(\.railFolded) private var folded

    public init() {}

    public var body: some View {
        let state = PanelsState.of(context)
        Group {
            if let model = state.railModel() {
                if model.isCollapsed || folded {
                    strip(model)
                } else {
                    open(model, state)
                }
            } else {
                // Nothing loaded yet: hold the column so the grid does not jump.
                Color.clear.frame(width: store.railCollapsed ? DesignTokens.Geometry.railCollapsedWidth : DesignTokens.Geometry.railWidth)
            }
        }
        .padding(.leading, 10)
        .padding(.vertical, 10)
        // An open editor holds the poll: it goes when its row does.
        .onChange(of: state.railModel()?.groups.flatMap(\.rows).map(\.id) ?? []) { _, _ in state.reconcileEditors() }
        .onChange(of: folded) { _, folded in if folded { state.closeEditors() } }
        .onDisappear { state.closeEditors() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Copy.Rail.title)
        .accessibilityIdentifier("envelopeRail")
    }

    // MARK: Collapsed

    private func strip(_ model: EnvelopeRailModel) -> some View {
        Button { store.railCollapsed = false } label: {
            Text(model.stripText)
                .textStyle(TextStyles.railStrip, color: model.isOvercommitted ? .stOverspent : nil)
                .fixedSize()
                .rotationEffect(.degrees(-90))
                .frame(width: DesignTokens.Geometry.railCollapsedWidth, height: DesignTokens.Geometry.railStripMinHeight)
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: DesignTokens.Geometry.railCollapsedWidth)
        .background(theme.color(.surface))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.radiusLarge))
        .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.radiusLarge).strokeBorder(theme.color(.border), lineWidth: 1))
        .help(Copy.Rail.expandTooltip)
        .accessibilityLabel("\(Copy.Rail.expandTooltip): \(model.stripText)")
        .accessibilityIdentifier("rail.expand")
    }

    // MARK: Open

    private func open(_ model: EnvelopeRailModel, _ state: PanelsState) -> some View {
        VStack(spacing: 0) {
            head
            theme.color(.border).frame(height: 1)
            if let supply = model.supply {
                supplyBlock(supply, summary: state.supplySummary())
                theme.color(.border).frame(height: 1)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.railGroupGap) {
                    if let empty = model.emptyText {
                        EmptyLine(text: empty).accessibilityIdentifier("rail.empty")
                    }
                    ForEach(model.groups) { group in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(group.category)
                                .textStyle(TextStyles.railGroupHead)
                                .padding(.top, 4)
                                .padding(.bottom, 6)
                                .accessibilityAddTraits(.isHeader)
                            ForEach(Array(group.rows.enumerated()), id: \.element.id) { index, row in
                                if index > 0 { theme.color(.borderSoft).frame(height: 1) }
                                RailRowView(model: row)
                            }
                        }
                        .accessibilityIdentifier("rail.group.\(group.id)")
                    }
                }
                .padding(EdgeInsets(DesignTokens.Spacing.railBodyPadding))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: DesignTokens.Geometry.railWidth)
        .background(theme.color(.surface))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.radiusLarge))
        .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.radiusLarge).strokeBorder(theme.color(.border), lineWidth: 1))
    }

    private var head: some View {
        HStack(spacing: 8) {
            Text(Copy.Rail.title).textStyle(TextStyles.railTitle)
            Spacer(minLength: 0)
            Button(Copy.Rail.budgetLink) { router.go(.budget) }
                .buttonStyle(.plain)
                .textStyle(TextStyles.railLink)
                .pointerStyle(.link)
                .help(Copy.Rail.budgetLinkTooltip)
                .accessibilityIdentifier("rail.budget")
            Button { store.railCollapsed = true } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: DesignTokens.Geometry.railToggleSize, height: DesignTokens.Geometry.railToggleSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(theme.color(.textMuted))
            .help(Copy.Rail.collapseTooltip)
            .accessibilityLabel(Copy.Rail.collapseLabel)
            .accessibilityIdentifier("rail.collapse")
        }
        .padding(EdgeInsets(DesignTokens.Spacing.panelHeadPadding))
    }

    private func supplyBlock(_ supply: RailSupplyModel, summary: SupplySummaryModel?) -> some View {
        VStack(spacing: 3) {
            supplyRow(supply.supplyLabel, supply.supply)
            supplyRow(supply.assignedLabel, supply.assigned)
            HStack {
                Text(supply.toAssignLabel)
                Spacer(minLength: 4)
                Text(supply.toAssign).monospacedDigit()
            }
            .textStyle(TextStyles.supplyRowBig, color: supply.isOvercommitted ? .stOverspent : nil)
            .padding(.top, 3)
        }
        .padding(EdgeInsets(DesignTokens.Spacing.panelHeadPadding))
        .contentShape(Rectangle())
        .help(summary?.tooltip ?? supply.tooltip)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("rail.supply")
    }

    private func supplyRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
            Spacer(minLength: 4)
            Text(value).monospacedDigit()
        }
        .textStyle(TextStyles.supplyRow)
    }
}
