// Replaces components/CommitmentSections.tsx: the Goals and Habits
// sections that lead the task panel. Goals carry a progress bar and a
// pace chip; habits the weekly meter and this week's open sessions.

import SwiftUI
import CalendromeKit

struct CommitmentSectionsView: View {
    let model: CommitmentSectionsModel

    var body: some View {
        if model.showsGoals {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.taskRowGap) {
                GroupHeading(title: model.goalsHeading, count: model.goalCount)
                    .padding(.bottom, -DesignTokens.Spacing.taskRowGap)
                ForEach(model.goals) { GoalItemView(item: $0) }
            }
            .padding(.bottom, DesignTokens.Spacing.taskGroupGap)
            .accessibilityIdentifier("commitments.goals")
        }
        if model.showsHabits {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.taskRowGap) {
                GroupHeading(title: model.habitsHeading, count: model.habitCount)
                    .padding(.bottom, -DesignTokens.Spacing.taskRowGap)
                ForEach(model.habits) { HabitItemView(item: $0) }
            }
            .padding(.bottom, DesignTokens.Spacing.taskGroupGap)
            .accessibilityIdentifier("commitments.habits")
        }
    }
}

struct GoalItemView: View {
    @Environment(AppStore.self) private var store
    @Environment(PlacementDragCoordinator.self) private var drag
    @Environment(\.theme) private var theme
    let item: GoalItemModel

    var body: some View {
        let color = theme.color(hex: item.color)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if item.isDraggable { GripGlyph(tooltip: Copy.Commitments.goalGripTooltip) }
                Text(item.title).textStyle(TextStyles.taskTitle).lineLimit(2)
                Spacer(minLength: 8)
                Text(item.progressLabel).textStyle(TextStyles.taskDuration).monospacedDigit().fixedSize()
            }
            ProgressBar(fraction: item.fraction, color: theme.color(item.isBehind ? .stOverspent : .stOnTrack))
                .padding(.top, 6)
                .padding(.bottom, 5)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(item.statusLine)
                    .textStyle(TextStyles.goalStatus, color: item.isBehind ? .stOverspent : nil)
                    .lineLimit(2)
                Spacer(minLength: 4)
                paceChip
            }
        }
        .panelCard(
            color: color, stripe: .dashed,
            border: item.isBehind ? theme.color(DerivedColor.goalBehindBorder) : nil
        )
        .contentShape(Rectangle())
        .placementDragSource(drag) { item.isDraggable ? .placeGoal(item.goal, meta: store.meta) : nil }
        .contextMenu { AskClaudeButton(.goal(item.goal)) }
        .help(item.isDraggable ? Copy.Commitments.goalGripTooltip : "")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.title), \(item.progressLabel), \(item.statusLine)")
        .accessibilityIdentifier("goal.\(item.id)")
    }

    private var paceChip: some View {
        Text(item.paceLabel)
            .textStyle(TextStyles.taskStatus, color: item.pace.color)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 1)
            .background(theme.color(item.pace.color).opacity(0.12))
            .clipShape(Capsule())
            .accessibilityIdentifier("goal.\(item.id).pace")
    }
}

struct HabitItemView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(PlacementDragCoordinator.self) private var drag
    @Environment(\.theme) private var theme
    let item: HabitItemModel

    var body: some View {
        let state = PanelsState.of(context)
        let sessions = state.openInstances(of: item.score)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if item.isDraggable { GripGlyph(tooltip: Copy.Commitments.habitGripTooltip) }
            Text(item.title).textStyle(TextStyles.taskTitle).lineLimit(1)
            Spacer(minLength: 4)
            if let remaining = item.remainingLabel {
                Text(remaining).textStyle(TextStyles.taskDuration).fixedSize()
            }
            HabitMeterView(meter: item.meter)
            if !sessions.isEmpty {
                Menu {
                    sessionItems(sessions, state)
                } label: {
                    Image(systemName: "checkmark.circle")
                }
                .menuStyle(.button)
                .buttonStyle(PanelButtonStyle(compact: true))
                .menuIndicator(.hidden)
                .fixedSize()
                .help(Copy.Native.habitInstances)
                .accessibilityLabel("\(Copy.Native.habitInstances): \(item.title)")
                .accessibilityIdentifier("habit.\(item.id).sessions")
            }
        }
        .modifier(PanelCard(
            color: theme.color(hex: item.color), stripe: .dotted,
            padding: EdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 10)
        ))
        .contentShape(Rectangle())
        .placementDragSource(drag) { item.isDraggable ? .placeHabit(item.score, meta: store.meta) : nil }
        .contextMenu {
            if sessions.isEmpty {
                Text(Copy.Native.habitNoInstances)
            } else {
                sessionItems(sessions, state)
            }
            Divider()
            AskClaudeButton(.habit(item.score))
        }
        .help(item.isDraggable ? Copy.Commitments.habitGripTooltip : "")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.title), \(item.meter.tooltip)")
        .accessibilityIdentifier("habit.\(item.id)")
    }

    @ViewBuilder private func sessionItems(_ sessions: [HabitSessionRow], _ state: PanelsState) -> some View {
        ForEach(sessions) { session in
            Button { act { await state.completeHabit(session.instance) } } label: {
                Label(session.doneLabel, systemImage: "checkmark")
            }
            .accessibilityIdentifier("habit.\(item.id).done.\(session.id)")
        }
        Divider()
        ForEach(sessions) { session in
            Button { act { await state.skipHabit(session.instance) } } label: {
                Label(session.skipLabel, systemImage: "forward.end")
            }
            .accessibilityIdentifier("habit.\(item.id).skip.\(session.id)")
        }
    }
}
