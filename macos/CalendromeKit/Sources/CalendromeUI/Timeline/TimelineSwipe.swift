// No React source: a two-finger horizontal swipe over the timeline pages
// the week, as Calendar does. Vertical scrolling is left alone.

import SwiftUI
import AppKit

/// Reports one horizontal trackpad swipe per gesture. Put it in the
/// background of the view that should take swipes.
struct HorizontalSwipeCatcher: NSViewRepresentable {
    /// -1: fingers moved right (previous), +1: fingers moved left (next).
    let onSwipe: @MainActor (Int) -> Void

    func makeNSView(context: Context) -> SwipeView {
        let view = SwipeView()
        view.onSwipe = onSwipe
        return view
    }

    func updateNSView(_ view: SwipeView, context: Context) {
        view.onSwipe = onSwipe
    }

    static func dismantleNSView(_ view: SwipeView, coordinator: ()) {
        view.removeMonitor()
    }

    final class SwipeView: NSView {
        var onSwipe: (@MainActor (Int) -> Void)?
        private var monitor: Any?
        private var tracker = SwipeTracker()

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) }
                return event
            }
        }

        func removeMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        private func handle(_ event: NSEvent) {
            guard event.window === window, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
            // Trackpad gestures only: a mouse wheel has no phase.
            if event.phase.contains(.began) { tracker.begin() }
            guard event.phase.contains(.changed) || event.phase.contains(.began) else {
                if !event.phase.isEmpty { tracker.end() }
                return
            }
            if let direction = tracker.add(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY) {
                onSwipe?(direction)
            }
        }
    }
}

/// Accumulates one gesture's deltas and fires once when it is clearly
/// horizontal and long enough.
struct SwipeTracker {
    static let distance: CGFloat = 70
    static let dominance: CGFloat = 2.5

    private var x: CGFloat = 0
    private var y: CGFloat = 0
    private var fired = false

    mutating func begin() {
        x = 0
        y = 0
        fired = false
    }

    mutating func end() {
        fired = true
    }

    /// The page direction, once per gesture. With natural scrolling a
    /// leftward swipe reports negative deltas: the next week.
    mutating func add(dx: CGFloat, dy: CGFloat) -> Int? {
        guard !fired else { return nil }
        x += dx
        y += dy
        guard abs(x) >= Self.distance, abs(x) > abs(y) * Self.dominance else { return nil }
        fired = true
        return x < 0 ? 1 : -1
    }
}
