// Test support: a scriptable transport over the recorded fixtures, and
// a store wired to it. Nothing here opens a socket.

import Foundation
import Testing
import CalendromeKit
@testable import CalendromeUI

/// Answers from the fixtures unless a test says otherwise, and records
/// every request.
actor ScriptedTransport: HTTPTransport {
    private let fixtures: FixtureTransport
    private(set) var requests: [String] = []
    var stamp = "v1"
    /// Paths (prefix match, `METHOD /path`) that fail with this status.
    private var failures: [String: Int] = [:]
    /// True makes every request throw, as a dead server does.
    private var unreachable = false
    private var gates: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var gated: Set<String> = []
    private var bodies: [String: Data] = [:]

    init(set: String = "demo") throws {
        fixtures = try FixtureTransport(set: set)
    }

    func setStamp(_ value: String) { stamp = value }
    func fail(_ key: String, status: Int) { failures[key] = status }
    func succeed(_ key: String) { failures[key] = nil }
    func setUnreachable(_ value: Bool) { unreachable = value }
    func answer(_ key: String, with body: Data) { bodies[key] = body }

    /// Holds every request matching `key` until `open(key)`.
    func hold(_ key: String) { gated.insert(key) }
    func open(_ key: String) {
        gated.remove(key)
        for waiter in gates.removeValue(forKey: key) ?? [] { waiter.resume() }
    }

    func count(_ prefix: String) -> Int {
        requests.filter { $0.hasPrefix(prefix) }.count
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let url = request.url!
        let path = url.path(percentEncoded: true)
        let full = url.query(percentEncoded: true).map { "\(path)?\($0)" } ?? path
        let key = "\(request.httpMethod ?? "GET") \(full)"
        requests.append(key)
        if let gate = gated.first(where: { key.hasPrefix($0) }) {
            await withCheckedContinuation { gates[gate, default: []].append($0) }
        }
        if unreachable { throw URLError(.cannotConnectToHost) }
        if let match = failures.first(where: { key.hasPrefix($0.key) }) {
            let body = try JSONSerialization.data(withJSONObject: ["error": "refused by the test"])
            return HTTPResponse(status: match.value, body: body)
        }
        if path == "/api/version" {
            let body = try JSONSerialization.data(withJSONObject: ["db": "/tmp/test.db", "stamp": stamp])
            return HTTPResponse(status: 200, body: body)
        }
        if let match = bodies.first(where: { key.hasPrefix($0.key) }) {
            return HTTPResponse(status: 200, body: match.value)
        }
        return try await fixtures.send(request)
    }
}

@MainActor
struct Harness {
    let transport: ScriptedTransport
    let api: CalendromeAPI
    let prefs: Prefs
    let clock: AppClock
    let poller: FreshnessPoller
    let store: AppStore

    static let zone = AppContext.demoZone
    static let now = AppContext.demoNow

    init(prefs: Prefs = .ephemeral(), now: Date = Harness.now, week: String? = nil) throws {
        let transport = try ScriptedTransport()
        self.transport = transport
        let api = CalendromeAPI(baseURL: FixtureTransport.baseURL, transport: transport)
        self.api = api
        self.prefs = prefs
        clock = AppClock(source: .fixed(now), zone: Self.zone)
        // An hour between ticks: only `checkFreshness()` checks.
        poller = FreshnessPoller(interval: .seconds(3600)) { try await api.fetchVersion().stamp }
        store = AppStore(api: api, prefs: prefs, clock: clock, week: week, poller: poller)
    }
}

/// Polls a condition on the main actor, two seconds at most.
@MainActor
func eventually(
    _ comment: Comment = "condition never held",
    sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: @MainActor () async -> Bool
) async {
    for _ in 0..<200 {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
    Issue.record(comment, sourceLocation: sourceLocation)
}
