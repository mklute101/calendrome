// No React source: keeps the widget extension's snapshot file current.
// Whenever the store's week changes it asks the server once more through
// Kit's `WidgetDataLoader`, writes the answer where the extension reads
// it, and tells WidgetKit to redraw.

import Foundation
import Observation
import WidgetKit
import CalendromeKit

@MainActor
public final class WidgetSnapshotPublisher {
    public let directory: WidgetSnapshotStore
    private weak var store: AppStore?
    private let transport: (any HTTPTransport)?
    private let reload: @MainActor () -> Void
    private let debounce: Duration
    private var pending: Task<Void, Never>?
    private var lastWritten: [String: String]?
    /// How many snapshots were written. Tests.
    public private(set) var writeCount = 0

    /// - Parameters:
    ///   - transport: nil talks HTTP to the store's server; tests pass a stub.
    ///   - reload: what "tell the widgets" means; the default asks WidgetKit
    ///     when this process is the app that embeds the extension.
    public init(
        store: AppStore,
        directory: WidgetSnapshotStore,
        transport: (any HTTPTransport)? = nil,
        debounce: Duration = .milliseconds(400),
        reload: (@MainActor () -> Void)? = nil
    ) {
        self.store = store
        self.directory = directory
        self.transport = transport
        self.debounce = debounce
        self.reload = reload ?? Self.reloadWidgets
    }

    /// Where a launch publishes, nil when it must not: `CALENDROME_WIDGET_DIR`
    /// wins; otherwise only a real launch of the bundled app writes the
    /// standard directory. A sandboxed launch, a test and a snapshot
    /// render never do, so a test server is never named to the widgets.
    public static func directory(for options: LaunchOptions, bundle: Bundle = .main) -> WidgetSnapshotStore? {
        if let override = WidgetSnapshotStore.override(environment: options.environment) { return override }
        guard !options.isSandboxed, embedsWidgets(bundle) else { return nil }
        return .standard
    }

    /// True inside Calendrome.app built with its widget extension.
    public static func embedsWidgets(_ bundle: Bundle = .main) -> Bool {
        guard let plugins = bundle.builtInPlugInsURL,
              let items = try? FileManager.default.contentsOfDirectory(atPath: plugins.path)
        else { return false }
        return items.contains { $0.hasSuffix(".appex") }
    }

    static func reloadWidgets() {
        guard embedsWidgets() else { return }
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Publishes now and again after every change of the week the widgets show.
    public func start() {
        observe()
        schedule()
    }

    public func stop() {
        pending?.cancel()
        pending = nil
        store = nil
    }

    private func observe() {
        guard let store else { return }
        withObservationTracking {
            _ = store.week.value
            _ = store.currentWeek.value
            _ = store.meta
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.schedule()
                self?.observe()
            }
        }
    }

    private func schedule() {
        pending?.cancel()
        let debounce = debounce
        pending = Task { [weak self] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled else { return }
            // Its own task: a later change cancels the wait, never a
            // capture half way through (which would write a partial week).
            _ = await Task { await self?.publish() }.value
        }
    }

    /// One capture and one write. A dead server leaves the last snapshot
    /// in place: stale blocks beat an empty widget.
    @discardableResult
    public func publish() async -> Bool {
        guard let store else { return false }
        guard let captured = try? await WidgetDataLoader.capture(
            baseURL: store.api.baseURL, transport: transport, now: store.clock.now, zone: store.zone
        ) else { return false }
        // The same bodies as last time: nothing for a widget to redraw.
        if captured.snapshot.responses == lastWritten { return true }
        do {
            try directory.write(captured.snapshot)
        } catch {
            AppLog.debug("widgets: could not write \(directory.fileURL.path): \(error)")
            return false
        }
        lastWritten = captured.snapshot.responses
        writeCount += 1
        AppLog.debug("widgets: snapshot written to \(directory.fileURL.path)")
        reload()
        return true
    }
}
