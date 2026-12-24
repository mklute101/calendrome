// Replaces components/WeekTimeline.tsx. STUB: the timeline agent replaces
// this file. It already renders Kit's TimelineModel as plain boxes and
// takes part in the placement drag, so the seams are proven end to end.

import SwiftUI
import CalendromeKit

public struct WeekTimelineView: View {
    @Environment(AppStore.self) private var store
    @Environment(PlacementDragCoordinator.self) private var drag
    @Environment(\.theme) private var theme

    public init() {}

    public var body: some View {
        GeometryReader { proxy in
            if let model = store.timelineModel(dragOrigin: drag.isDragging ? drag.source : nil) {
                let grid = TimelineGrid(width: max(320, proxy.size.width), showsAgentLane: model.showsAgentLane)
                ScrollView(.vertical) {
                    canvas(model, grid)
                        .frame(width: grid.width, height: grid.height, alignment: .topLeading)
                        // The seam: tell the coordinator where the grid is.
                        .onGeometryChange(for: CGRect.self) { geometry in
                            geometry.frame(in: PlacementDragCoordinator.coordinateSpace)
                        } action: { frame in
                            drag.registerGrid(frame: frame, grid: grid)
                        }
                }
                .onDisappear { drag.unregisterGrid() }
            } else {
                FeaturePlaceholder("WeekTimelineView", owner: "Timeline/") {
                    Text(store.week.error.map(Copy.TopBar.error) ?? Copy.TopBar.weekLoading)
                        .textStyle(TextStyles.empty)
                }
            }
        }
        .accessibilityIdentifier("timeline")
    }

    private func canvas(_ model: TimelineModel, _ grid: TimelineGrid) -> some View {
        ZStack(alignment: .topLeading) {
            theme.color(.surface)
            ForEach(model.hourLabels, id: \.hour) { label in
                Text(label.text)
                    .textStyle(TextStyles.hourLabel)
                    .frame(width: grid.gutterWidth - TimelineMetrics.hourLabelPaddingRight, alignment: .trailing)
                    .offset(y: grid.bodyTop + label.top + TimelineMetrics.hourLabelShiftY)
                theme.color(.borderSoft)
                    .frame(width: grid.width - grid.gutterWidth, height: 1)
                    .offset(x: grid.gutterWidth, y: grid.bodyTop + label.top)
            }
            ForEach(model.days) { day in
                let header = grid.headerFrame(day: day.index)
                HStack {
                    Text(day.header.label).textStyle(TextStyles.timelineDayHeader, color: day.isToday ? .accent : nil)
                    Spacer(minLength: 2)
                    Text(day.header.hours).textStyle(TextStyles.dayHeaderHours)
                }
                .padding(.horizontal, TimelineMetrics.dayHeaderPaddingX)
                .frame(width: header.width, height: header.height)
                .offset(x: header.minX, y: header.minY)
                theme.color(.border)
                    .frame(width: 1, height: grid.height)
                    .offset(x: header.minX)
                ForEach(day.blocks) { block in
                    box(block.displayTitle, color: theme.color(block.state), frame: grid.frame(of: block))
                        .opacity(block.opacity)
                        .accessibilityIdentifier("block.\(block.id)")
                }
                if let top = day.nowLineTop {
                    let line = grid.nowLineFrame(day: day.index, top: top)
                    theme.color(.now)
                        .frame(width: line.width, height: line.height)
                        .offset(x: line.minX, y: line.minY)
                }
            }
            if let ghost = drag.ghost.flatMap(TimelineGhostBlock.init) {
                box("\(ghost.title) \(ghost.meta)", color: theme.color(.accent), frame: grid.frame(of: ghost))
                    .opacity(TimelineMetrics.ghostOpacity)
                    .accessibilityIdentifier("drag.ghost")
            }
        }
        .clipped()
    }

    private func box(_ title: String, color: Color, frame: CGRect) -> some View {
        Text(title)
            .textStyle(TextStyles.blockTitle)
            .lineLimit(frame.height < 30 ? 1 : 2)
            .padding(.leading, 7)
            .padding(.vertical, 2)
            .frame(width: frame.width, height: frame.height, alignment: .topLeading)
            .background(theme.color(.surface2))
            .overlay(alignment: .leading) { color.frame(width: TimelineMetrics.stripeWidth) }
            .clipShape(RoundedRectangle(cornerRadius: TimelineMetrics.radius))
            .offset(x: frame.minX, y: frame.minY)
    }
}
