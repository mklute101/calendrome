// Replaces the layout of App.tsx and WeekView.tsx: the main window's
// slots. Each slot is a root view owned by one feature directory; this
// file only arranges them.

import SwiftUI
import AppKit
import CalendromeKit

public struct MainWindowView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(WindowLayout.self) private var layout
    @Environment(PlacePickerPresentation.self) private var picker
    @Environment(ToastCenter.self) private var toasts
    @Environment(\.theme) private var theme

    public init() {}

    public var body: some View {
        @Bindable var layout = layout
        @Bindable var reports = ShellServices.of(context).reports!
        NavigationSplitView(columnVisibility: sidebarVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 150, ideal: 180, max: 240)
        } detail: {
            detail
        }
        .frame(minWidth: WindowLayout.minWindowSize.width, minHeight: WindowLayout.minWindowSize.height)
        .sheet(isPresented: $layout.onboardingPresented) {
            OnboardingView().appContext(context)
        }
        .sheet(isPresented: $reports.sheetPresented) {
            ReportProblemSheet().appContext(context)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await store.wake() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            Task { await store.wake() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
            Task { await store.wake() }
        }
        .onOpenURL { router.open($0) }
    }

    private var sidebarVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { layout.sidebarVisible ? .all : .detailOnly },
            set: { layout.sidebarVisible = $0 != .detailOnly }
        )
    }

    /// The detail column. Everything a placement drag crosses lives under
    /// it, so it declares the drag's coordinate space.
    private var detail: some View {
        GeometryReader { proxy in
            let fit = paneFit(available: proxy.size.width)
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    ServerStatusView()
                    routeContent
                }
                .environment(\.taskPanelFitWidth, fit.taskPanel)
                .environment(\.taskPanelFitted, true)
                .environment(\.railFolded, fit.railFolded)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                // Toasts belong to the week they describe, never on top
                // of the terminal's prompt.
                .overlay(alignment: .bottomTrailing) { ToastOverlay() }
                // The panel is switched on and there is no room: say so
                // instead of doing nothing.
                .onChange(of: fit.taskPanelHidden) { _, hidden in
                    if hidden { toasts.show(.info(Copy.Native.taskPanelNoRoom)) }
                }
                if let width = fit.terminal {
                    PaneDivider(
                        width: layout.terminalWidth, range: WindowLayout.terminalWidthRange, name: "terminal"
                    ) { layout.setTerminalWidth($0) }
                    TerminalPaneView()
                        .frame(width: width)
                        .frame(maxHeight: .infinity)
                }
            }
        }
        .background(theme.color(.bg))
        .overlay(alignment: .topLeading) {
            // The picker belongs to the grid it was opened on.
            if picker.isOpen, router.destination == .timeline {
                PlacePickerView()
                    .offset(x: picker.windowPoint.x, y: picker.windowPoint.y)
            }
        }
        .overlay(alignment: .top) {
            if layout.paletteOpen { CommandPaletteView().padding(.top, 60) }
        }
        .overlay(alignment: .top) {
            // Developer mode only: the one-line bug capture.
            if ShellServices.of(context).reports.capturePromptOpen { CaptureBugPrompt().padding(.top, 60) }
        }
        .onChange(of: layout.paletteOpen) { _, open in if open { picker.close() } }
        .coordinateSpace(PlacementDragCoordinator.coordinateSpace)
        .toolbar { TopBarToolbar() }
        // The window keeps its name (Mission Control, the Window menu),
        // but the toolbar does not spend 110pt repeating it.
        .navigationTitle(Copy.TopBar.brand)
        .toolbar(removing: .title)
    }

    /// The panes' widths for this column: wishes clamped to what fits.
    private func paneFit(available: Double) -> WindowLayout.PaneFit {
        let onWeek = router.destination == .timeline || router.destination == .compact
        // The rail pads its leading edge by 10.
        let strip = Double(DesignTokens.Geometry.railCollapsedWidth) + 10
        let open = Double(DesignTokens.Geometry.railWidth) + 10
        return WindowLayout.fit(
            available: available,
            rail: onWeek ? WindowLayout.RailColumn(width: store.railCollapsed ? strip : open, strip: strip) : nil,
            terminal: layout.terminalVisible ? layout.terminalWidth : nil,
            taskPanel: onWeek && layout.taskPanelOpen ? layout.taskPanelWidth : nil
        )
    }

    @ViewBuilder private var routeContent: some View {
        switch router.destination {
        case .timeline, .compact:
            WeekRouteView()
        case .tasks:
            TasksPageView()
        case .budget:
            BudgetView()
        case .insights:
            InsightsView()
        case .wrapped:
            WrappedView()
        }
    }
}

/// The week route: rail, plan bar over the grid, task panel.
struct WeekRouteView: View {
    @Environment(AppStore.self) private var store
    @Environment(WindowLayout.self) private var layout
    /// Set by the main window: the task panel's width once the terminal
    /// and the grid's floor are accounted for; nil hides it.
    @Environment(\.taskPanelFitWidth) private var fitWidth
    @Environment(\.taskPanelFitted) private var fitted

    var body: some View {
        HStack(spacing: 0) {
            // The rail sizes itself: 232pt, or the 34pt strip when collapsed.
            EnvelopeRailView()
                .frame(maxHeight: .infinity)
            VStack(spacing: 0) {
                // Hides itself until the plan loads.
                WeekPlanBarView()
                Group {
                    if store.viewMode == .timeline {
                        WeekTimelineView()
                    } else {
                        CompactGridView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
            if layout.taskPanelOpen, let width = fitted ? fitWidth : layout.taskPanelWidth {
                PaneDivider(
                    width: layout.taskPanelWidth, range: WindowLayout.taskPanelWidthRange, name: "taskPanel"
                ) { layout.setTaskPanelWidth($0) }
                TaskPanelView()
                    .frame(width: width)
                    .frame(maxHeight: .infinity)
            }
        }
    }
}

/// The route switcher.
struct SidebarView: View {
    @Environment(AppRouter.self) private var router

    var body: some View {
        List(selection: selection) {
            Section(Copy.TopBar.tabsLabel) {
                ForEach(AppDestination.allCases) { destination in
                    Label(destination.title, systemImage: destination.symbol)
                        .tag(destination)
                        .accessibilityIdentifier("sidebar.\(destination.rawValue)")
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) { SidebarFooterView() }
        .accessibilityIdentifier("sidebar")
    }

    private var selection: Binding<AppDestination?> {
        Binding(
            get: { router.destination },
            set: { if let destination = $0, destination != router.destination { router.go(destination) } }
        )
    }
}

/// The handle on the leading edge of a trailing pane. Dragging left widens it.
struct PaneDivider: View {
    @Environment(\.theme) private var theme
    let width: Double
    let range: ClosedRange<Double>
    let name: String
    let setWidth: (Double) -> Void
    @State private var startWidth: Double?

    var body: some View {
        theme.color(.border)
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .pointerStyle(.columnResize)
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                let start = startWidth ?? width
                                startWidth = start
                                setWidth(start - value.translation.width)
                            }
                            .onEnded { _ in startWidth = nil }
                    )
            }
            .accessibilityElement()
            .accessibilityLabel("Resize \(name)")
            .accessibilityValue("\(Int(width)) points")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: setWidth(width + 20)
                case .decrement: setWidth(width - 20)
                @unknown default: break
                }
            }
            .accessibilityIdentifier("divider.\(name)")
    }
}

extension EnvironmentValues {
    /// The task panel's width inside the main window; nil when it cannot fit.
    @Entry var taskPanelFitWidth: Double?
    /// False when `WeekRouteView` is hosted alone (a snapshot): it then
    /// uses the remembered width as is.
    @Entry var taskPanelFitted = false
    /// The envelope rail draws as its strip to make room for the panes.
    @Entry var railFolded = false
}
