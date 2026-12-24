// Replaces components/WeekTimeline.tsx and the timeline half of
// components/WeekView.tsx: renders Kit's TimelineModel, feeds the shared
// PlacementDragCoordinator, opens the place picker, and adds the native
// keyboard path.

import SwiftUI
import AppKit
import CalendromeKit

public struct WeekTimelineView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme

    public init() {}

    public var body: some View {
        let interaction = TimelineInteraction.of(context)
        Group {
            // `dragOrigin` changes when a drag passes its threshold and
            // when it ends: never per pointer event.
            if let model = store.timelineModel(dragOrigin: interaction.dragOrigin) {
                TimelineWeekView(model: model, interaction: interaction)
            } else {
                TimelineUnavailableView(error: store.week.error)
            }
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 12, trailing: 12))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.color(.bg))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Copy.Timeline.gridLabel)
        .accessibilityIdentifier("timeline")
    }
}

/// Nothing to draw yet: the first load, or a server that did not answer.
struct TimelineUnavailableView: View {
    let error: String?

    var body: some View {
        VStack(spacing: 8) {
            if error == nil { ProgressView().controlSize(.small) }
            Text(error.map(Copy.TopBar.error) ?? Copy.TopBar.weekLoading)
                .textStyle(TextStyles.empty)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("timeline.unavailable")
    }
}

/// What the grid tells the coordinator: where it is and how it is laid out.
private struct GridRegistration: Equatable, Sendable {
    var bodyFrame: CGRect
    var geometry: TimelineBodyGeometry
}

struct TimelineWeekView: View {
    @Environment(AppStore.self) private var store
    @Environment(PlacementDragCoordinator.self) private var drag
    @Environment(PlacePickerPresentation.self) private var picker
    @Environment(\.theme) private var theme

    let model: TimelineModel
    let interaction: TimelineInteraction

    @FocusState private var focused: Bool
    @State private var scroll = ScrollPosition(edge: .top)

    var body: some View {
        VStack(alignment: .leading, spacing: TimelineMetrics.deadlineMarginBottom) {
            if !model.deadlines.isEmpty {
                DeadlineRow(deadlines: model.deadlines)
            }
            GeometryReader { proxy in
                let grid = TimelineGrid(
                    width: max(320, proxy.size.width.rounded(.down)), showsAgentLane: model.showsAgentLane
                )
                let geometry = TimelineBodyGeometry(grid: grid)
                let viewport = max(0, min(proxy.size.height - grid.headerHeight, geometry.size.height))
                container(geometry, viewport: viewport)
                    .onAppear { scrollToNow(viewport: viewport, contentHeight: geometry.size.height) }
            }
        }
        .background { HorizontalSwipeCatcher { page($0) } }
        .focusable(true, interactions: .edit)
        .focused($focused)
        .focusEffectDisabled()
        .onChange(of: interaction.focusRequests) { focused = true }
        // T and Tab work as soon as the week is showing, before any click.
        .onAppear { focused = true }
        .onKeyPress(phases: .down) { handle($0) }
    }

    // MARK: Layout

    private func container(_ geometry: TimelineBodyGeometry, viewport: CGFloat) -> some View {
        let grid = geometry.grid
        let shape = RoundedRectangle(cornerRadius: TimelineMetrics.gridRadius)
        return VStack(spacing: 0) {
            // Pinned: the hours scroll under the day headers.
            TimelineHeaderRow(days: model.days, grid: grid)
            ScrollView(.vertical) {
                layers(geometry)
            }
            .scrollPosition($scroll)
            .frame(width: grid.width, height: viewport)
            // An empty week says what to do with it. It never takes a
            // click: the grid under it is where the first block goes.
            .overlay {
                if model.isEmptyWeek {
                    Text(Copy.Native.emptyWeekHint)
                        .textStyle(TextStyles.empty)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(theme.color(.surface).opacity(0.9), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.radius))
                        .frame(maxWidth: 360)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("timeline.emptyHint")
                }
            }
            // What is on screen: a drag released above or below it cancels.
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: PlacementDragCoordinator.coordinateSpace)
            } action: { frame in
                drag.registerViewport(frame: frame)
            }
        }
        .background(theme.color(.surface))
        .clipShape(shape)
        .overlay(shape.strokeBorder(theme.color(.border), lineWidth: 1).allowsHitTesting(false))
    }

    private func layers(_ geometry: TimelineBodyGeometry) -> some View {
        let grid = geometry.grid
        return ZStack(alignment: .topLeading) {
            TimelineBackdrop(
                geometry: geometry, todayIndex: model.days.first(where: \.isToday)?.index, hourLabels: model.hourLabels
            )
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture(coordinateSpace: .local).onEnded { value in
                    interaction.emptyClick(at: geometry.gridPoint(value.location), model: model, grid: grid)
                }
            )
            .accessibilityHidden(true)

            ForEach(model.days) { day in
                if model.showsAgentLane {
                    let lane = geometry.rect(grid.laneFrame(day: day.index))
                    LaneHatch()
                        .placed(CGRect(x: lane.minX, y: 0, width: lane.width, height: geometry.size.height))
                        .zIndex(TimelineMetrics.zLane)
                        .allowsHitTesting(false)
                    ForEach(day.lane) { box in
                        AgentRunView(box: box, frame: geometry.rect(grid.frame(of: box, day: day.index)))
                            .zIndex(TimelineMetrics.zLane)
                    }
                }
                ForEach(day.blocks) { block in
                    let frame = grid.frame(of: block)
                    TimelineBlockView(
                        block: block, frame: geometry.rect(frame), gridTop: frame.minY, interaction: interaction
                    )
                }
                if let top = day.nowLineTop {
                    NowLineView(frame: geometry.rect(grid.nowLineFrame(day: day.index, top: top)))
                }
            }

            SlotHighlightLayer(geometry: geometry).zIndex(TimelineMetrics.zSlot)
            DragGhostLayer(geometry: geometry, interaction: interaction).zIndex(TimelineMetrics.zGhost)
        }
        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        .clipped()
        // The seam: tell the coordinator where the grid is. The frame
        // follows the scroll offset, so a drop lands on what is under the pointer.
        .onGeometryChange(for: GridRegistration.self) { proxy in
            GridRegistration(bodyFrame: proxy.frame(in: PlacementDragCoordinator.coordinateSpace), geometry: geometry)
        } action: { registration in
            drag.registerGrid(
                frame: registration.geometry.gridFrame(bodyFrame: registration.bodyFrame),
                grid: registration.geometry.grid
            )
        }
        .onDisappear { drag.unregisterGrid() }
    }

    /// The SPA opens at 07:00. So does this, unless the now-line would be
    /// in the lower part of the viewport or below it: then it is brought
    /// a third of the way down.
    private func scrollToNow(viewport: CGFloat, contentHeight: CGFloat) {
        guard viewport > 0, let top = model.days.compactMap(\.nowLineTop).first else { return }
        let y = top + TimelineBodyGeometry.topInset
        guard y > viewport * 0.6 else { return }
        scroll.scrollTo(y: max(0, min(y - viewport / 3, contentHeight - viewport)))
    }

    // MARK: Keyboard and trackpad

    private func page(_ direction: Int) {
        if direction > 0 { store.showNextWeek() } else { store.showPreviousWeek() }
    }

    /// Arrows nudge the selected block by one snap step or one day
    /// (Shift-Up/Down resizes), Return confirms, Delete unplaces, Tab
    /// walks the blocks, Escape closes the picker or drops the selection,
    /// T goes to today.
    private func handle(_ press: KeyPress) -> KeyPress.Result {
        let shift = press.modifiers.contains(.shift)
        guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
        switch press.key {
        case .upArrow: return nudge(shift ? .shorter : .earlier)
        case .downArrow: return nudge(shift ? .longer : .later)
        case .leftArrow: return nudge(.previousDay)
        case .rightArrow: return nudge(.nextDay)
        case .return:
            guard interaction.selectedID != nil else { return .ignored }
            if !interaction.performPrimary() { NSSound.beep() }
            return .handled
        case .delete, .deleteForward:
            guard interaction.selectedID != nil else { return .ignored }
            if !interaction.remove() { NSSound.beep() }
            return .handled
        case .tab:
            return interaction.selectAdjacent(backwards: shift) ? .handled : .ignored
        case .escape:
            if picker.isOpen {
                picker.close()
                return .handled
            }
            guard interaction.selectedID != nil else { return .ignored }
            interaction.deselect()
            return .handled
        default:
            guard !shift, press.characters.lowercased() == "t" else { return .ignored }
            store.showToday()
            return .handled
        }
    }

    private func nudge(_ nudge: TimelineNudge) -> KeyPress.Result {
        guard interaction.selectedID != nil else { return .ignored }
        if !interaction.nudge(nudge) { NSSound.beep() }
        return .handled
    }
}
