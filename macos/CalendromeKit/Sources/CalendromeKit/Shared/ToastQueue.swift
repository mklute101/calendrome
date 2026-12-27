// Port of src/gui/app/components/Toasts.tsx: the toast shape and the queue
// rules. Time is injected; the view owns the timer.

import Foundation

public enum ToastKind: String, Sendable, Hashable {
    case info
    case error
    case warn

    /// The toast's left stripe: `.toast`, `.toast-error`, `.toast-warn`.
    public var stripe: ColorToken {
        switch self {
        case .info: .stOnTrack
        case .error: .stOverspent
        case .warn: .stUnderfunded
        }
    }
}

/// What a flow asks the queue to show. `undo` is the inverse call; the
/// caller sends it and refetches.
/// A named button on a toast ("Reveal"). The owner of the queue keeps
/// what it does.
public struct ToastAction: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

public struct ToastSpec: Sendable, Hashable {
    public var kind: ToastKind
    public var message: String
    public var undo: APICall?
    public var actions: [ToastAction]

    public init(kind: ToastKind, message: String, undo: APICall? = nil, actions: [ToastAction] = []) {
        self.kind = kind
        self.message = message
        self.undo = undo
        self.actions = actions
    }

    public static func info(_ message: String, undo: APICall? = nil) -> ToastSpec {
        ToastSpec(kind: .info, message: message, undo: undo)
    }
}

/// A toast on screen.
public struct ToastItem: Sendable, Hashable, Identifiable {
    public var id: Int
    public var kind: ToastKind
    public var message: String
    public var undo: APICall?
    public var actions: [ToastAction] = []
    /// When the toast dismisses itself.
    public var expiresAt: Date

    public var hasUndo: Bool { undo != nil }
}

/// The `ToastProvider` state: newest last, at most four on screen, each
/// gone six seconds after it was shown.
public struct ToastQueue: Sendable, Hashable {
    /// `TOAST_MS`
    public static let lifetime: TimeInterval = 6
    /// A toast with buttons stays long enough to reach them.
    public static let actionLifetime: TimeInterval = 15
    /// `ts.slice(-3)` + the new one.
    public static let maxVisible = 4

    public private(set) var toasts: [ToastItem] = []
    private var nextID = 1

    public init() {}

    /// `show`: keeps the newest three and appends. Returns the new toast's id.
    @discardableResult
    public mutating func show(_ spec: ToastSpec, now: Date = Date()) -> Int {
        let id = nextID
        nextID += 1
        toasts = Array(toasts.suffix(Self.maxVisible - 1))
        toasts.append(ToastItem(
            id: id,
            kind: spec.kind,
            message: spec.message,
            undo: spec.undo,
            actions: spec.actions,
            expiresAt: now.addingTimeInterval(spec.actions.isEmpty ? Self.lifetime : Self.actionLifetime)
        ))
        return id
    }

    public mutating func show(_ specs: [ToastSpec], now: Date = Date()) {
        for spec in specs { show(spec, now: now) }
    }

    /// The close button, and the timer firing.
    public mutating func dismiss(_ id: Int) {
        toasts.removeAll { $0.id == id }
    }

    /// The Undo button: dismisses the toast and hands back the call to send.
    public mutating func undo(_ id: Int) -> APICall? {
        let call = toasts.first { $0.id == id }?.undo
        dismiss(id)
        return call
    }

    /// Drops every toast whose six seconds are up.
    public mutating func expire(now: Date = Date()) {
        toasts.removeAll { $0.expiresAt <= now }
    }

    /// When the next toast expires, for scheduling one timer.
    public var nextExpiry: Date? {
        toasts.map(\.expiresAt).min()
    }
}
