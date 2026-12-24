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
