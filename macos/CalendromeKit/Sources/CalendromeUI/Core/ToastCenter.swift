// Replaces the ToastProvider of components/Toasts.tsx: Kit's ToastQueue
// plus the timer the view owned in the SPA.

import Foundation
import Observation
import CalendromeKit

@MainActor
@Observable
public final class ToastCenter {
    public private(set) var queue = ToastQueue()
    public var toasts: [ToastItem] { queue.toasts }

    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var handlers: [Int: [String: @MainActor () -> Void]] = [:]
    /// The last toasts shown, oldest first: a bug report quotes them.
    public private(set) var history: [ToastRecord] = []
    public static let historyLimit = 20

    /// Real time by default: a toast lives six real seconds even when the
    /// app clock is pinned.
    public init(
        now: @escaping @Sendable () -> Date = { Date() },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.now = now
        self.sleep = sleep
    }

    @discardableResult
    public func show(_ spec: ToastSpec) -> Int {
        let id = queue.show(spec, now: now())
        history.append(ToastRecord(at: now(), kind: spec.kind, message: spec.message))
        if history.count > Self.historyLimit { history.removeFirst(history.count - Self.historyLimit) }
        schedule()
        return id
    }

    /// A toast with buttons: each action's title, and what it does.
    @discardableResult
    public func show(
        _ message: String, kind: ToastKind = .info, actions: [ToastButton]
    ) -> Int {
        let named = actions.enumerated().map { ToastAction(id: "action\($0.offset)", title: $0.element.title) }
        let id = show(ToastSpec(kind: kind, message: message, actions: named))
        handlers[id] = Dictionary(uniqueKeysWithValues: zip(named.map(\.id), actions.map(\.run)))
        return id
    }

    /// A toast button: runs it and removes the toast.
    public func perform(_ action: String, on id: Int) {
        let run = handlers[id]?[action]
        dismiss(id)
        run?()
    }

    public func show(_ specs: [ToastSpec]) {
        for spec in specs { show(spec) }
    }

    public func info(_ message: String) { show(.info(message)) }
    public func error(_ message: String) { show(ToastSpec(kind: .error, message: message)) }

    public func dismiss(_ id: Int) {
        queue.dismiss(id)
        schedule()
    }

    /// The Undo button: removes the toast and returns the call to send.
    /// `AppStore.undo(toast:)` is the usual caller.
    public func takeUndo(_ id: Int) -> APICall? {
        let call = queue.undo(id)
        schedule()
        return call
    }

    /// Drops what is due. The timer calls it; a test may too.
    public func expire() {
        queue.expire(now: now())
        schedule()
    }

    private func schedule() {
        let live = Set(queue.toasts.map(\.id))
        handlers = handlers.filter { live.contains($0.key) }
        timer?.cancel()
        guard let next = queue.nextExpiry else {
            timer = nil
            return
        }
        let delay = max(0, next.timeIntervalSince(now()))
        let sleep = sleep
        timer = Task { [weak self] in
            do { try await sleep(.milliseconds(Int(delay * 1000) + 10)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.expire()
        }
    }
}

/// A button on a toast and what it does.
@MainActor
public struct ToastButton {
    public var title: String
    public var run: @MainActor () -> Void

    public init(_ title: String, run: @escaping @MainActor () -> Void) {
        self.title = title
        self.run = run
    }
}

/// A toast that was shown: kept for the developer bug report.
public struct ToastRecord: Sendable, Hashable {
    public var at: Date
    public var kind: ToastKind
    public var message: String
}
