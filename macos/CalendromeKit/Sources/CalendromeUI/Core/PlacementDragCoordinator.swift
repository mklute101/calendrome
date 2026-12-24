// Replaces the window-level pointer handling of hooks/useTimelineDrag.ts:
// one drag session shared by the rows that start a drag (task panel,
// envelope rail, the timeline's own blocks) and the grid that receives it.

import SwiftUI
import AppKit
import Observation
import CalendromeKit

// Mechanism: a shared gesture coordinate space, not NSItemProvider
// drag-and-drop. The SPA's drag is pointer-driven: the row captures the
// pointer, the grid is measured, and every move snaps a ghost to a
// 15-minute slot with a grab offset, a 4pt click threshold and a validity
// rule. System drag-and-drop hands the destination a drop location and an
// opaque item only: no session state, a drag image the system owns, no
// threshold, and a spring-loaded cancel animation. A SwiftUI DragGesture
// keeps reporting to the view it started on after the pointer leaves it,
// which is exactly pointer capture, so the row feeds this coordinator
// positions in the window's named coordinate space and the timeline, which
// registered its grid frame in the same space, draws `ghost`. Kit's
// TimelineDragSession stays the single state machine for both kinds of drag.

@MainActor
@Observable
public final class PlacementDragCoordinator {
    /// The coordinate space every position is in. The main window's root
    /// view declares it; use `.coordinateSpace` in gestures and geometry.
    public nonisolated static let spaceName = "calendrome.window"
    public nonisolated static var coordinateSpace: NamedCoordinateSpace { .named(spaceName) }

    // MARK: Read by the timeline

    /// The live session, nil when nothing is being dragged.
    public private(set) var session: TimelineDragSession?
    /// What is being dragged (also before the threshold).
    public var source: TimelineDragSource? { session?.source }
    /// The snapped preview, nil under the threshold. Draw it with
    /// `TimelineGhostBlock(ghost)` and `grid.frame(of:)`.
    public private(set) var ghost: TimelineDragGhost?
    /// `dragging` in the SPA: a ghost exists. Dim `source`'s own block.
    public var isDragging: Bool { ghost != nil }
    /// The pointer in window coordinates, for a floating chip while the
    /// pointer is still outside the grid.
    public private(set) var pointer: CGPoint?
    /// How the last session ended.
    public private(set) var lastEnd: TimelineDragEnd?

    // MARK: Registered by the timeline

    /// The grid's top-left in window coordinates and its layout, nil while
    /// no timeline is on screen (compact layout, another route).
    public private(set) var gridFrame: CGRect?
    public private(set) var grid: TimelineGrid?
    public var acceptsDrags: Bool { grid != nil && gridFrame != nil }
    /// The scrolling body's visible rect in window coordinates: a release
    /// outside it (over the pinned header, the plan bar, the toolbar)
    /// cancels instead of placing at an hour that is scrolled away.
    public private(set) var viewportFrame: CGRect?

    /// Called on a valid drop. `AppContext` installs the default: plan it
    /// with `TimelinePlanner.drop` and run it through the store.
    @ObservationIgnored public var onDrop: (@MainActor (TimelineDragSource, TimelineDropTarget) -> Void)?
    /// Called when a drag passes or leaves the threshold: the store pauses its poll.
    @ObservationIgnored public var onDraggingChange: (@MainActor (Bool) -> Void)?

    /// The viewer's zone for the next drag; `AppContext` keeps it in
    /// step with the clock's.
    @ObservationIgnored public var zone: ViewerZone
    @ObservationIgnored private var escapeMonitor: Any?
    @ObservationIgnored private let monitorsEscape: Bool

    /// - Parameter monitorsEscape: false in tests and snapshots, where
    ///   there is no event stream to watch.
    public init(zone: ViewerZone = .current, monitorsEscape: Bool = true) {
        self.zone = zone
        self.monitorsEscape = monitorsEscape
    }

    // MARK: Timeline side

    /// The timeline calls this whenever its grid moves or resizes
    /// (`onGeometryChange` of the grid, in `coordinateSpace`).
    /// `frame.origin` is the grid's top-left: the corner of the hour gutter.
    public func registerGrid(frame: CGRect, grid: TimelineGrid) {
        if gridFrame != frame { gridFrame = frame }
        if self.grid != grid { self.grid = grid }
    }

    /// The visible part of the grid's scrolling body, in `coordinateSpace`.
    public func registerViewport(frame: CGRect?) {
        if viewportFrame != frame { viewportFrame = frame }
    }

    /// The viewport as a range of grid y.
    private var visibleY: ClosedRange<CGFloat>? {
        guard let viewportFrame, let gridFrame, viewportFrame.height > 0 else { return nil }
        return (viewportFrame.minY - gridFrame.minY)...(viewportFrame.maxY - gridFrame.minY)
    }

    /// The timeline left the screen: drags from rows become no-ops.
    public func unregisterGrid() {
        gridFrame = nil
        grid = nil
        viewportFrame = nil
        if session != nil { cancel() }
    }

    /// Window coordinates to grid coordinates.
    public func gridPoint(_ windowPoint: CGPoint) -> CGPoint? {
        gridFrame.map { CGPoint(x: windowPoint.x - $0.minX, y: windowPoint.y - $0.minY) }
    }

    /// The window point of a slot's top-centre: scripts and tests aim drags with it.
    public func windowPoint(dayIndex: Int, minutes: Int) -> CGPoint? {
        guard let grid, let gridFrame else { return nil }
        let x = grid.dayX(dayIndex) + grid.columnWidth / 2
        let y = grid.bodyTop + TimelineGeometry.minutesToOffset(minutes)
        return CGPoint(x: gridFrame.minX + x, y: gridFrame.minY + y)
    }

    // MARK: Source side

    /// Pointer down on something draggable. `windowPoint` is in
    /// `coordinateSpace`. Returns false when no grid is registered.
    /// - Parameter blockTop: for a block of the timeline, its measured
    ///   top edge in grid coordinates (see `TimelineDragSession`).
    @discardableResult
    public func begin(_ source: TimelineDragSource, at windowPoint: CGPoint, blockTop: CGFloat? = nil) -> Bool {
        guard let grid, let point = gridPoint(windowPoint) else { return false }
        if session != nil { cancel() }
        session = TimelineDragSession(source: source, at: point, grid: grid, zone: zone, blockTop: blockTop)
        ghost = nil
        pointer = windowPoint
        lastEnd = nil
        installEscapeMonitor()
        return true
    }

    /// Pointer moved.
    public func move(to windowPoint: CGPoint) {
        guard var current = session, let grid, let point = gridPoint(windowPoint) else { return }
        let wasDragging = current.isDragging
        let next = current.move(to: point, grid: grid, visibleY: visibleY)
        session = current
        pointer = windowPoint
        if ghost != next { ghost = next }
        if current.isDragging != wasDragging { onDraggingChange?(current.isDragging) }
    }

    /// Pointer released. A valid drop reaches `onDrop`; the result says
    /// whether this was a click (under 4pt), a cancel or a drop.
    @discardableResult
    public func end() -> TimelineDragEnd {
        guard let current = session else { return .cancelled }
        let result = current.end()
        finish(result)
        if case .drop(let source, let target) = result { onDrop?(source, target) }
        return result
    }

    /// Escape, or the gesture was interrupted.
    public func cancel() {
        guard let current = session else { return }
        finish(current.cancel())
    }

    private func finish(_ result: TimelineDragEnd) {
        let wasDragging = session?.isDragging ?? false
        session = nil
        ghost = nil
        pointer = nil
        lastEnd = result
        removeEscapeMonitor()
        if wasDragging { onDraggingChange?(false) }
    }

    // MARK: Escape

    private func installEscapeMonitor() {
        guard monitorsEscape, escapeMonitor == nil else { return }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }
            let active = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.session != nil else { return false }
                self.cancel()
                return true
            }
            return active ? nil : event
        }
    }

    private func removeEscapeMonitor() {
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
    }
}

extension View {
    /// Makes a row draggable onto the timeline. `source` is asked on
    /// pointer-down (build it with `TimelineDragSource.place(task, meta:)`
    /// and friends); nil means "not draggable right now". `onClick` fires
    /// when the pointer was released under the 4pt threshold.
    public func placementDragSource(
        _ coordinator: PlacementDragCoordinator,
        onClick: (@MainActor () -> Void)? = nil,
        source: @escaping @MainActor () -> TimelineDragSource?
    ) -> some View {
        modifier(PlacementDragSourceModifier(coordinator: coordinator, onClick: onClick, source: source))
    }
}

struct PlacementDragSourceModifier: ViewModifier {
    let coordinator: PlacementDragCoordinator
    let onClick: (@MainActor () -> Void)?
    let source: @MainActor () -> TimelineDragSource?
    @State private var active = false

    func body(content: Content) -> some View {
        content.gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: PlacementDragCoordinator.coordinateSpace)
                .onChanged { value in
                    if !active {
                        guard let source = source(), coordinator.begin(source, at: value.startLocation) else { return }
                        active = true
                    }
                    coordinator.move(to: value.location)
                }
                .onEnded { value in
                    guard active else {
                        onClick?()
                        return
                    }
                    active = false
                    coordinator.move(to: value.location)
                    if coordinator.end() == .click { onClick?() }
                }
        )
        // A row removed mid-drag (a refetch took it away) never gets
        // `onEnded`: without this the session, the ghost and the poll
        // pause would stay until Escape.
        .onDisappear {
            guard active else { return }
            active = false
            coordinator.cancel()
        }
    }
}
