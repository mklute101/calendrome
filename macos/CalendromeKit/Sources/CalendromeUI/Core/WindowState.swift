// Replaces the `panelOpen` and picker state of WeekView.tsx, plus what
// only the native window has: pane widths, the terminal pane, the palette.

import SwiftUI
import Observation
import CalendromeKit

/// The main window's panes. Widths and visibility persist in `Prefs`.
@MainActor
@Observable
public final class WindowLayout {
    public static let taskPanelWidthRange: ClosedRange<Double> = 280...520
    public static let terminalWidthRange: ClosedRange<Double> = 320...1100
    public static let defaultTerminalWidth: Double = 520
    /// The smallest the week content may get before a pane stops growing.
    public static let minContentWidth: Double = 560
    public static let minWindowSize = CGSize(width: 980, height: 620)
    public static let defaultWindowSize = CGSize(width: 1440, height: 900)

    /// The task panel beside the week (the SPA's "Tasks" button).
    public var taskPanelOpen: Bool {
        didSet { if taskPanelOpen != oldValue { prefs.set(taskPanelOpen, for: Prefs.Key.taskPanelOpen) } }
    }

    public var taskPanelWidth: Double {
        didSet { if taskPanelWidth != oldValue { prefs.set(taskPanelWidth, for: Prefs.Key.taskPanelWidth) } }
    }

    /// The trailing terminal pane.
    public var terminalVisible: Bool {
        didSet { if terminalVisible != oldValue { prefs.set(terminalVisible, for: Prefs.Key.terminalVisible) } }
    }

    public var terminalWidth: Double {
        didSet { if terminalWidth != oldValue { prefs.set(terminalWidth, for: Prefs.Key.terminalWidth) } }
    }

    public var sidebarVisible: Bool {
        didSet { if sidebarVisible != oldValue { prefs.set(sidebarVisible, for: Prefs.Key.sidebarVisible) } }
    }

    /// The command palette overlay. Not persisted.
    public var paletteOpen = false
    /// First-run onboarding. Starts true when `Prefs.onboarded` is false.
    public var onboardingPresented: Bool

    @ObservationIgnored private let prefs: Prefs

    public init(prefs: Prefs) {
        self.prefs = prefs
        taskPanelOpen = prefs.bool(Prefs.Key.taskPanelOpen)
        taskPanelWidth = Self.clamp(
            prefs.double(Prefs.Key.taskPanelWidth) ?? DesignTokens.Geometry.tasksPanelWidth, Self.taskPanelWidthRange
        )
        terminalVisible = prefs.bool(Prefs.Key.terminalVisible)
        terminalWidth = Self.clamp(
            prefs.double(Prefs.Key.terminalWidth) ?? Self.defaultTerminalWidth, Self.terminalWidthRange
        )
        sidebarVisible = prefs.bool(Prefs.Key.sidebarVisible, default: true)
        onboardingPresented = !prefs.onboarded
    }

    /// The grid's floor inside the week route.
    public static let minGridWidth: Double = 460

    /// What the panes actually get in a detail column `available` wide.
    /// The remembered widths are wishes. When they cannot all be met the
    /// envelope rail folds to its strip first, then the terminal gives
    /// way, then the task panel; the grid never drops under its floor
    /// (a task panel that still cannot fit is not drawn until it can).
    public struct PaneFit: Sendable, Hashable {
        public var terminal: Double?
        public var taskPanel: Double?
        /// The rail is drawn as its strip although it is not collapsed.
        public var railFolded = false
    }

    /// The rail's column on the week route: its width now, and as a strip.
    public struct RailColumn: Sendable, Hashable {
        public var width: Double
        public var strip: Double
        public init(width: Double, strip: Double) {
            self.width = width
            self.strip = strip
        }
    }

    public static func fit(
        available: Double, rail: RailColumn?, terminal: Double?, taskPanel: Double?
    ) -> PaneFit {
        var fit = PaneFit()
        // Each divider is one point.
        let terminalFloor = terminal == nil ? 0 : terminalWidthRange.lowerBound + 1
        let panelFloor = (rail != nil && taskPanel != nil) ? taskPanelWidthRange.lowerBound + 1 : 0
        var weekFloor = rail.map { $0.width + minGridWidth }
        if let rail, let floor = weekFloor, floor + terminalFloor + panelFloor > available, rail.strip < rail.width {
            fit.railFolded = true
            weekFloor = rail.strip + minGridWidth
        }
        let contentFloor = weekFloor ?? minContentWidth
        var content = available
        if let terminal {
            let room = available - contentFloor - panelFloor - 1
            let width = max(terminalWidthRange.lowerBound, min(terminal, room))
            fit.terminal = width
            content -= width + 1
        }
        if let weekFloor, let taskPanel {
            let room = content - weekFloor - 1
            if room >= taskPanelWidthRange.lowerBound { fit.taskPanel = min(taskPanel, room) }
        }
        return fit
    }

    static func clamp(_ value: Double, _ range: ClosedRange<Double>) -> Double {
        min(range.upperBound, max(range.lowerBound, value))
    }

    public func setTaskPanelWidth(_ width: Double) {
        taskPanelWidth = Self.clamp(width, Self.taskPanelWidthRange)
    }

    public func setTerminalWidth(_ width: Double) {
        terminalWidth = Self.clamp(width, Self.terminalWidthRange)
    }

    /// Onboarding finished: remember it and close the sheet.
    public func completeOnboarding() {
        prefs.onboarded = true
        onboardingPresented = false
    }
}

/// The empty-slot picker (PlacePicker.tsx), shared by the two features
/// that touch it: the timeline opens it and draws the slot preview, the
/// panels render it and report the highlighted row.
@MainActor
@Observable
public final class PlacePickerPresentation {
    /// The clicked slot, nil while closed.
    public private(set) var anchor: TimelinePickerAnchor?
    /// Where to draw the picker, in `PlacementDragCoordinator.coordinateSpace`.
    public private(set) var windowPoint: CGPoint = .zero
    /// The highlighted row's length (`onHighlight`): the timeline previews
    /// it with `TimelinePicker.slotHighlight(anchor:highlightedDuration:)`.
    public var highlightedDuration: Int?
    public var isOpen: Bool { anchor != nil }

    public init() {}

    public func open(_ anchor: TimelinePickerAnchor, at windowPoint: CGPoint) {
        self.anchor = anchor
        self.windowPoint = windowPoint
        highlightedDuration = nil
    }

    public func close() {
        anchor = nil
        highlightedDuration = nil
    }

    /// The slot preview for the open picker.
    public var slotHighlight: TimelineSlotHighlight? {
        TimelinePicker.slotHighlight(anchor: anchor, highlightedDuration: highlightedDuration)
    }
}
