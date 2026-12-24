// No React source: the terminal pane in a window of its own (pop-out),
// and the AppKit host that puts a session's SwiftTerm view in SwiftUI.

import AppKit
import SwiftUI
import CalendromeKit

/// Hosts the active session's terminal view. The view belongs to the
/// session, not to this container, so it survives tab switches and the
/// move between the docked pane and the window.
struct TerminalHostView: NSViewRepresentable {
    let session: TerminalSession

    func makeNSView(context: Context) -> TerminalContainerView {
        TerminalContainerView()
    }

    let background: NSColor

    func updateNSView(_ container: TerminalContainerView, context: Context) {
        container.background = background
        container.host(session.view)
    }
}

final class TerminalContainerView: NSView {
    override var isFlipped: Bool { true }

    /// Painted here as well as by the terminal's layer: an offscreen
    /// render (snapshots) does not composite layer backgrounds.
    var background: NSColor = .textBackgroundColor {
        didSet { if background != oldValue { needsDisplay = true } }
    }

    override func draw(_ dirtyRect: NSRect) {
        background.setFill()
        bounds.fill()
    }

    func host(_ view: NSView) {
        guard view.superview !== self else { return }
        for subview in subviews { subview.removeFromSuperview() }
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        addSubview(view)
    }
}

/// The pop-out window. Its frame is kept in `Prefs`, not in the app's
/// own defaults domain, so a sandboxed launch leaves nothing behind.
@MainActor
final class TerminalWindowController: NSObject, NSWindowDelegate {
    static let defaultSize = CGSize(width: 820, height: 560)
    static let minSize = CGSize(width: 420, height: 260)
    static let identifier = "terminal"

    private let window: NSWindow
    private weak var bridge: SwiftTermBridge?
    private let prefs: Prefs

    init(bridge: SwiftTermBridge, context: AppContext, prefs: Prefs) {
        self.bridge = bridge
        self.prefs = prefs
        let saved = prefs.string(TerminalSettings.Key.windowFrame).map(NSRectFromString)
        let frame = saved.flatMap { $0.width >= Self.minSize.width && $0.height >= Self.minSize.height ? $0 : nil }
        window = NSWindow(
            contentRect: frame ?? CGRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: true
        )
        super.init()
        window.title = TerminalCopy.windowTitle
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = Self.minSize
        window.identifier = NSUserInterfaceItemIdentifier(Self.identifier)
        window.contentView = NSHostingView(rootView: TerminalPaneView(detached: true).appContext(context))
        if let frame { window.setFrame(frame, display: false) } else { window.center() }
        window.delegate = self
    }

    var isVisible: Bool { window.isVisible }
    var frameDescription: String { "\(window.frame) visible \(window.isVisible)" }

    func show() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func hide() {
        saveFrame()
        window.orderOut(nil)
    }

    /// Closes without telling the bridge: it asked.
    func close() {
        saveFrame()
        window.delegate = nil
        window.close()
    }

    private func saveFrame() {
        prefs.set(NSStringFromRect(window.frame), for: TerminalSettings.Key.windowFrame)
    }

    func windowDidEndLiveResize(_ notification: Notification) { saveFrame() }
    func windowDidMove(_ notification: Notification) { saveFrame() }

    func windowWillClose(_ notification: Notification) {
        saveFrame()
        bridge?.windowDidClose()
    }
}
