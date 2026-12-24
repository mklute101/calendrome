// Port of src/gui/app/lib/agent-lane.ts (docs/ai-track.md, section 7.2):
// agent lane geometry and labels. The lane is read-only: no drags, no
// clicks, no drops.

import CoreGraphics
import Foundation

public enum TimelineAgentLane {
    /// Chip height for work outside the visible hours (overnight runs).
    public static let chipPx: CGFloat = 20
    static let chipGap: CGFloat = 2

    /// agent-lane.ts `LANE_STATE`. A state this build does not know has
    /// no glyph and shows its raw name.
    public static func glyph(_ state: AgentLaneState) -> String {
        switch state {
        case .queued: "○"
        case .running: "▶"
        case .review: "◆"
        case .reviewed: "✓"
        case .failed: "▲"
        case .unknown: ""
        }
    }

    public static func label(_ state: AgentLaneState) -> String {
        switch state {
        case .queued: "Queued"
        case .running: "Running"
        case .review: "Done, needs review"
        case .reviewed: "Done, reviewed"
        case .failed: "Failed"
        case .unknown(let raw): raw
        }
    }

    public enum Chip: String, Sendable, Hashable {
        case early, late
    }

    public struct Box: Sendable, Hashable, Identifiable {
        public var item: AgentLaneItem
        public var top: CGFloat
        public var height: CGFloat
        /// Outside the visible hours: a stacked chip at the top or bottom edge.
        public var chip: Chip?

        public var id: String { item.key }
        public var glyph: String { TimelineAgentLane.glyph(item.state) }
        /// WeekTimeline.tsx: the arrow shows on a feeding run tall enough for it.
        public var showsFeedsArrow: Bool {
            item.feedsTimeEntryID != nil && chip == nil && height >= 40
        }
    }

    /// agent-lane.ts `layoutLane`. Work entirely before the first visible
    /// hour stacks as chips from the top edge, work after the last from
    /// the bottom edge; work that straddles an edge is clipped to the grid.
    /// An item whose timestamps do not parse is left out.
    public static func layout(_ items: [AgentLaneItem], zone: TimelineZone) -> [Box] {
        var early = 0
        var late = 0
        var out: [Box] = []
        let total = TimelineGeometry.timelineHeight
        for item in items {
            guard let start = zone.date(item.startAt), let end = zone.date(item.endAt) else { continue }
            let top = TimelineGeometry.timeToOffset(start, zone: zone)
            let span = max(0, end.timeIntervalSince(start) / 60)
            let height = max(TimelineGeometry.durationToPx(span), chipPx)
            let bottom = top + TimelineGeometry.durationToPx(span)
            if bottom <= 0 {
                out.append(Box(item: item, top: chipGap + CGFloat(early) * (chipPx + chipGap), height: chipPx, chip: .early))
                early += 1
            } else if top >= total {
                late += 1
                out.append(Box(item: item, top: total - CGFloat(late) * (chipPx + chipGap), height: chipPx, chip: .late))
            } else {
                let clippedTop = max(0, top)
                let clippedHeight = max(chipPx, min(total, top + height) - clippedTop)
                out.append(Box(item: item, top: clippedTop, height: clippedHeight, chip: nil))
            }
        }
        return out
    }

    /// agent-lane.ts `laneLabel`: the tooltip / accessibility label.
    public static func label(_ item: AgentLaneItem, fmtTime: (String) -> String) -> String {
        var parts = [
            "\(label(item.state)): \(item.title)",
            "\(fmtTime(item.startAt)) to \(fmtTime(item.endAt)) (agent time, not your hours)",
        ]
        if item.feedsTimeEntryID != nil {
            let at = (item.feedsStartAt?.isEmpty == false) ? " at \(fmtTime(item.feedsStartAt!))" : ""
            parts.append("Feeds: \(item.feedsTitle ?? "a block")\(at)")
        }
        if let agent = item.agent, !agent.isEmpty { parts.append("Agent: \(agent)") }
        if let summary = item.summary, !summary.isEmpty { parts.append(summary) }
        return parts.joined(separator: "\n")
    }

    public static func label(_ item: AgentLaneItem, zone: TimelineZone) -> String {
        label(item) { TimelineFormat.time($0, zone: zone) }
    }

    /// Most in need of attention first.
    static let priority: [AgentLaneState] = [.failed, .running, .queued, .review, .reviewed]

    private static func rank(_ state: AgentLaneState) -> Int {
        // JS `indexOf` gives -1 for a state outside the list, which then wins.
        priority.firstIndex(of: state) ?? -1
    }

    /// agent-lane.ts `fedStates`: the state each fed human block shows,
    /// keyed by its time_entry id. Failed beats waiting beats done.
    public static func fedStates(_ items: [AgentLaneItem]) -> [Int: AgentLaneState] {
        var out: [Int: AgentLaneState] = [:]
        for it in items {
            guard let fed = it.feedsTimeEntryID else { continue }
            if let prev = out[fed] {
                if rank(it.state) < rank(prev) { out[fed] = it.state }
            } else {
                out[fed] = it.state
            }
        }
        return out
    }

    public enum FedTone: String, Sendable, Hashable {
        case done, waiting, failed
    }

    /// The tag a fed human block carries in its meta line.
    public struct FedTag: Sendable, Hashable {
        public var text: String
        public var tone: FedTone
    }

    /// agent-lane.ts `fedTag`.
    public static func fedTag(_ state: AgentLaneState) -> FedTag {
        switch state {
        case .failed: FedTag(text: "▲ agent failed", tone: .failed)
        case .queued, .running: FedTag(text: "○ waiting on agent", tone: .waiting)
        default: FedTag(text: "◆ from agent", tone: .done)
        }
    }
}
