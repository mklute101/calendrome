// No React source: the seam between every feature and the embedded
// terminal pane. Features call it ("plan this week with Claude"); the
// Terminal directory implements it.

import Foundation
import Observation

public struct TerminalSessionInfo: Sendable, Hashable, Identifiable {
    public var id: UUID
    public var title: String
    public var workingDirectory: URL?
    public var isRunning: Bool

    public init(id: UUID = UUID(), title: String, workingDirectory: URL? = nil, isRunning: Bool = true) {
        self.id = id
        self.title = title
        self.workingDirectory = workingDirectory
        self.isRunning = isRunning
    }
}

@MainActor
public protocol TerminalBridge: AnyObject {
    /// Open sessions, the active one first.
    var sessions: [TerminalSessionInfo] { get }
    var activeSessionID: UUID? { get }
    /// Shows the pane and starts `command` in a new session (a shell
    /// line: `claude "/calendrome:week"`).
    func run(command: String)
    /// Types `text` into the active session, starting one when there is
    /// none. No newline is added: end it with "\n" to submit.
    func send(text: String)
    /// Shows the pane and focuses the active session.
    func reveal()
}

/// The default until the Terminal feature installs the real one. It opens
/// the pane and remembers what was asked, so nothing is lost on the way
/// and a test can assert on it.
@MainActor
@Observable
public final class PendingTerminalBridge: TerminalBridge {
    public enum Request: Sendable, Hashable {
        case run(String)
        case send(String)
        case reveal
    }

    public private(set) var requests: [Request] = []
    public var sessions: [TerminalSessionInfo] { [] }
    public var activeSessionID: UUID? { nil }
    @ObservationIgnored private let onReveal: @MainActor () -> Void

    public init(onReveal: @escaping @MainActor () -> Void = {}) {
        self.onReveal = onReveal
    }

    public func run(command: String) {
        requests.append(.run(command))
        onReveal()
    }

    public func send(text: String) {
        requests.append(.send(text))
        onReveal()
    }

    public func reveal() {
        requests.append(.reveal)
        onReveal()
    }

    /// Hands the backlog to the real bridge when it takes over.
    public func drain() -> [Request] {
        defer { requests.removeAll() }
        return requests
    }
}
