// No React source: turns a SwiftUI view, or a live window, into a PNG.
// The view is hosted in an AppKit window that is never ordered in, so
// nothing appears on screen; AppKit-backed controls still draw, which
// ImageRenderer cannot do.

import SwiftUI
import AppKit
import CalendromeKit

@MainActor
public enum SnapshotRenderer {
    /// - Parameters:
    ///   - chrome: host in a titled window and capture its frame, so the
    ///     toolbar and title bar are in the picture.
    ///   - afterLayout: runs once the view has been laid out; the view
    ///     settles again afterwards.
    public static func render<Content: View>(
        _ view: Content,
        size: CGSize,
        appearance: ThemeScheme = .light,
        scale: Double = 2,
        settle: Double = 0.35,
        chrome: Bool = false,
        afterLayout: (@MainActor () async -> Void)? = nil
    ) async throws -> Data {
        _ = NSApplication.shared
        let style: NSWindow.StyleMask = chrome
            ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            : [.borderless]
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        if chrome { host.sceneBridgingOptions = [.title, .toolbars] }
        window.contentView = host
        window.setContentSize(size)
        defer { window.close() }

        await pause(settle)
        if let afterLayout {
            await afterLayout()
            await pause(settle)
        }
        let target: NSView = chrome ? (host.superview ?? host) : host
        guard let data = png(of: target, scale: scale) else { throw SnapshotError.renderFailed }
        return data
    }

    /// A window that is on screen, title bar and toolbar included: the
    /// app's `--snapshot` and the script's `snapshot`. Asks the window
    /// server for the composited window first, because Liquid Glass (the
    /// sidebar, toolbar items) is drawn there and `cacheDisplay` sees only
    /// a flat stand-in; falls back to `cacheDisplay` when that is refused.
    public static func png(of window: NSWindow, scale: Double? = nil) -> Data? {
        if let data = composited(window) { return data }
        guard let content = window.contentView else { return nil }
        return png(of: content.superview ?? content, scale: scale ?? window.backingScaleFactor)
    }

    /// `CGWindowListCreateImage` for one of this process's own windows.
    /// The SDK marks it unavailable in favour of ScreenCaptureKit, which
    /// needs the Screen Recording permission even for our own window;
    /// the symbol is still there, so it is looked up at run time.
    static func composited(_ window: NSWindow) -> Data? {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard window.isVisible, window.windowNumber > 0,
              let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage")
        else { return nil }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        // .null bounds, kCGWindowListOptionIncludingWindow (8),
        // kCGWindowImageBoundsIgnoreFraming (1) | kCGWindowImageBestResolution (8)
        guard let image = capture(.null, 8, UInt32(window.windowNumber), 1 | 8)?.takeRetainedValue(),
              image.width > 1, image.height > 1
        else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = window.frame.size
        return rep.representation(using: .png, properties: [:])
    }

    public static func png(of view: NSView, scale: Double = 2) -> Data? {
        view.layoutSubtreeIfNeeded()
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = NSBitmapImageRep(
                  bitmapDataPlanes: nil,
                  pixelsWide: Int((bounds.width * scale).rounded()),
                  pixelsHigh: Int((bounds.height * scale).rounded()),
                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
              )
        else { return nil }
        rep.size = bounds.size
        view.cacheDisplay(in: bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    /// True while the login session's screen is locked. The window server
    /// composites nothing then, so a live window captures blank.
    public static var screenLocked: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (session["CGSSessionScreenIsLocked"] as? Bool) == true
    }

    /// Lets layout, `.task`s and animations run on the main run loop.
    static func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .milliseconds(Int(max(0, seconds) * 1000)))
    }
}

/// A window that is never ordered in, hosting a view for as long as it
/// is kept: what a scripted run photographs (and lays its timeline grid
/// out in) while the screen is locked.
@MainActor
public final class OffscreenHost {
    private let window: NSWindow
    private let host: NSView

    public init<Content: View>(_ view: Content, size: CGSize, appearance: NSAppearance?) {
        _ = NSApplication.shared
        window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        hosting.sceneBridgingOptions = [.title, .toolbars]
        window.contentView = hosting
        window.setContentSize(size)
        host = hosting
    }

    public func png(scale: Double = 2) -> Data? {
        SnapshotRenderer.png(of: host.superview ?? host, scale: scale)
    }

    public func close() { window.close() }
}
