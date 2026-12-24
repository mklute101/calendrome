// Cancellation and concurrent use of the client (src/gui/app/api.ts has no
// counterpart: the SPA never aborts a fetch) and of the freshness poller
// (src/gui/app/hooks/usePolling.ts, whose effect cleanup is `stop()` here).

import Foundation
import Network
import Testing
@testable import CalendromeKit

/// A loopback listener that accepts connections and never answers, so a
/// request through the real URLSession transport hangs until cancelled.
final class SilentServer: Sendable {
    private let listener: NWListener
    let port: Int

    init() async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            // Hold the connection open and say nothing.
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { _, _, _, _ in }
        }
        let ready = AsyncStream<Int?>.makeStream()
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: ready.continuation.yield(listener.port.map { Int($0.rawValue) })
            case .failed, .cancelled: ready.continuation.yield(nil)
            default: break
            }
        }
        listener.start(queue: .global())
        var bound: Int?
        for await value in ready.stream { bound = value; break }
        guard let bound else { throw URLError(.cannotConnectToHost) }
        self.listener = listener
        self.port = bound
    }

    deinit { listener.cancel() }
}

/// A loopback HTTP server that records each raw request and answers 200
/// with a fixed JSON body: what URLSession really puts on the wire.
final class CapturingServer: Sendable {
    private let listener: NWListener
    private let captured: AsyncStream<String>
    let port: Int

    init(json: String) async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        let (captured, sink) = AsyncStream<String>.makeStream()
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            Self.read(connection, buffer: Data()) { request in
                sink.yield(request)
                let body = Data(json.utf8)
                let head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        let ready = AsyncStream<Int?>.makeStream()
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: ready.continuation.yield(listener.port.map { Int($0.rawValue) })
            case .failed, .cancelled: ready.continuation.yield(nil)
            default: break
            }
        }
        listener.start(queue: .global())
        var bound: Int?
        for await value in ready.stream { bound = value; break }
        guard let bound else { throw URLError(.cannotConnectToHost) }
        self.listener = listener
        self.captured = captured
        self.port = bound
    }

    deinit { listener.cancel() }

    /// The next raw request (head and body), as text.
    func next() async -> String? {
        for await request in captured { return request }
        return nil
    }

    /// Reads until the head and a Content-Length body are complete.
    private static func read(_ connection: NWConnection, buffer: Data, done: @escaping @Sendable (String) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, isComplete, error in
            var buffer = buffer
            if let data { buffer.append(data) }
            let text = String(decoding: buffer, as: UTF8.self)
            if let headEnd = text.range(of: "\r\n\r\n") {
                let head = text[..<headEnd.lowerBound].lowercased()
                let length = head.split(separator: "\r\n")
                    .first { $0.hasPrefix("content-length:") }
                    .flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
                if text[headEnd.upperBound...].utf8.count >= length { return done(text) }
            }
            if isComplete || error != nil { return done(text) }
            read(connection, buffer: buffer, done: done)
        }
    }
}

/// A transport whose requests wait until released or cancelled.
actor ParkedTransport: HTTPTransport {
    private(set) var started = 0
    private(set) var active = 0
    private(set) var peak = 0

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        started += 1
        active += 1
        peak = max(peak, active)
        defer { active -= 1 }
        try await Task.sleep(for: .seconds(30)) // throws CancellationError when the caller is cancelled
        return HTTPResponse(status: 200, body: Data(#"{"db":"/x.db","stamp":"1-0"}"#.utf8))
    }
}

@Suite("Cancellation and concurrency")
struct ConcurrencyTests {
    // MARK: - Client

    @Test("a cancelled request is .cancelled, never 'server unreachable'")
    func cancelledIsNotUnreachable() async throws {
        for thrown in [CancellationError() as any Error, URLError(.cancelled)] {
            let transport = StubTransport { _ in throw thrown }
            let error = await #expect(throws: CalendromeAPIError.self) {
                _ = try await makeAPI(transport).fetchVersion()
            }
            #expect(error == .cancelled)
            #expect(error?.isCancelled == true)
            #expect(error?.isServerUnreachable == false)
            #expect(error?.status == nil)
        }
        // Any other URLError is still a transport failure.
        let timedOut = StubTransport { _ in throw URLError(.timedOut) }
        let error = await #expect(throws: CalendromeAPIError.self) {
            _ = try await makeAPI(timedOut).fetchVersion()
        }
        #expect(error?.isServerUnreachable == true)
        #expect(error?.isCancelled == false)
    }

    @Test("cancelling the calling task ends an in-flight request promptly")
    func cancelInFlight() async throws {
        let transport = ParkedTransport()
        let api = CalendromeAPI(baseURL: URL(string: "http://127.0.0.1:3999")!, transport: transport)
        let task = Task { try await api.fetchWeek(start: "2026-10-12") }
        while await transport.started == 0 { await Task.yield() }
        let clock = ContinuousClock()
        let began = clock.now
        task.cancel()
        let result = await task.result
        #expect(clock.now - began < .seconds(2))
        #expect(throws: CalendromeAPIError.cancelled) { try result.get() }
        #expect(await transport.active == 0)
    }

    @Test("a task cancelled before the call sends nothing")
    func cancelledBeforeSend() async throws {
        let transport = StubTransport(body: Data(#"{"task":{}}"#.utf8))
        let api = makeAPI(transport)
        let task = Task {
            // Park until cancelled, then try a write.
            try? await Task.sleep(for: .seconds(30))
            return try await api.completeTask(id: 7)
        }
        task.cancel()
        let result = await task.result
        #expect(throws: CalendromeAPIError.cancelled) { try result.get() }
        #expect(await transport.requests.isEmpty) // the write never left
    }

    @Test("on the wire: no Origin, no cookies, JSON content-type on POST, explicit nulls kept")
    func wireFormat() async throws {
        let server = try await CapturingServer(json: #"{"db":"/x.db","stamp":"9-9"}"#)
        let api = CalendromeAPI(baseURL: CalendromeAPI.baseURL(port: server.port))

        #expect(try await api.fetchVersion().stamp == "9-9")
        let get = try #require(await server.next())
        let getLines = get.components(separatedBy: "\r\n")
        #expect(getLines.first == "GET /api/version HTTP/1.1")
        let getHead = get.lowercased()
        #expect(getHead.contains("\r\nhost: 127.0.0.1:\(server.port)\r\n"))
        #expect(!getHead.contains("\r\norigin:")) // the server's write guard keys on this header
        #expect(!getHead.contains("\r\ncookie:"))
        #expect(!getHead.contains("\r\ncontent-type:"))
        #expect(!getHead.contains("\r\nif-none-match:") && !getHead.contains("\r\nif-modified-since:"))

        // The response shape is wrong for a snooze; only the request matters here.
        _ = try? await api.snoozeTask(id: 12, until: nil)
        let post = try #require(await server.next())
        #expect(post.components(separatedBy: "\r\n").first == "POST /api/tasks/12/snooze HTTP/1.1")
        let postHead = post.lowercased()
        #expect(postHead.contains("\r\ncontent-type: application/json\r\n"))
        #expect(!postHead.contains("\r\norigin:"))
        #expect(post.hasSuffix(#"{"until":null}"#))

        // A bodyless POST still names its content type, and sends a zero-length body.
        _ = try? await api.completeTask(id: 12)
        let bare = try #require(await server.next())
        #expect(bare.components(separatedBy: "\r\n").first == "POST /api/tasks/12/complete HTTP/1.1")
        #expect(bare.lowercased().contains("\r\ncontent-type: application/json\r\n"))
        #expect(bare.hasSuffix("\r\n\r\n"))

        // Query values survive the real URL machinery too.
        _ = try? await api.fetchAgentTasks(since: "2026-10-16T08:00:00+02:00")
        let query = try #require(await server.next())
        #expect(query.hasPrefix("GET /api/agent-tasks?since=2026-10-16T08:00:00%2B02:00 HTTP/1.1"))
    }

    @Test("URLSession cancellation maps to .cancelled through the real transport")
    func realTransportCancellation() async throws {
        let server = try await SilentServer()
        let api = CalendromeAPI(
            baseURL: CalendromeAPI.baseURL(port: server.port),
            transport: URLSessionTransport(session: URLSessionTransport.makeSession(timeout: 20))
        )
        let task = Task { try await api.fetchVersion() }
        try await Task.sleep(for: .milliseconds(150)) // let the request reach the socket
        let clock = ContinuousClock()
        let began = clock.now
        task.cancel()
        let result = await task.result
        #expect(clock.now - began < .seconds(2))
        #expect(throws: CalendromeAPIError.cancelled) { try result.get() }
    }

    @Test("the real transport times out against a server that never answers")
    func realTransportTimeout() async throws {
        let server = try await SilentServer()
        let api = CalendromeAPI(
            baseURL: CalendromeAPI.baseURL(port: server.port),
            transport: URLSessionTransport(session: URLSessionTransport.makeSession(timeout: 0.5))
        )
        let error = await #expect(throws: CalendromeAPIError.self) { _ = try await api.fetchVersion() }
        guard case .transport(_, let code) = try #require(error) else {
            Issue.record("expected .transport, got \(String(describing: error))")
            return
        }
        #expect(code == URLError.Code.timedOut.rawValue)
        #expect(error?.isServerUnreachable == true)
    }

    @Test("one client value serves many concurrent calls")
    func concurrentCalls() async throws {
        let transport = StubTransport { request in
            let path = request.url?.path ?? ""
            let body = path == "/api/version" ? #"{"db":"/x.db","stamp":"1-0"}"# : #"{"tasks":[]}"#
            return HTTPResponse(status: 200, body: Data(body.utf8))
        }
        let api = makeAPI(transport)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<200 {
                group.addTask {
                    if i.isMultiple(of: 2) {
                        let version = try await api.fetchVersion()
                        #expect(version.stamp == "1-0")
                    } else {
                        let payload = try await api.fetchTasks()
                        #expect(payload.tasks.isEmpty)
                    }
                }
            }
            try await group.waitForAll()
        }
        #expect(await transport.requests.count == 200)
    }

    // MARK: - Poller

    private func record(_ poller: FreshnessPoller) async -> (EventLog, Task<Void, Never>) {
        let log = EventLog()
        let stream = await poller.events()
        let task = Task { for await event in stream { await log.append(event) } }
        return (log, task)
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(30))
    }

    @Test("stop() cancels the check in flight and reports nothing for it")
    func stopCancelsInFlightCheck() async throws {
        let transport = ParkedTransport()
        let api = CalendromeAPI(baseURL: URL(string: "http://127.0.0.1:3999")!, transport: transport)
        let poller = FreshnessPoller(api: api, interval: .milliseconds(10))
        let (log, drain) = await record(poller)
        await poller.start()
        while await transport.started == 0 { await Task.yield() }
        await poller.stop()
        await settle()
        #expect(await transport.active == 0) // the request was cancelled, not left running
        #expect(await poller.isRunning == false)
        // Not a dead server: cancellation must not flip reachability.
        #expect(await log.events.isEmpty)
        #expect(await poller.isReachable == nil)
        // And the loop is gone: no further requests.
        let after = await transport.started
        try await Task.sleep(for: .milliseconds(60))
        #expect(await transport.started == after)
        drain.cancel()
    }

    @Test("an answer that lands after stop() is discarded, and the baseline survives")
    func lateAnswerAfterStop() async throws {
        let script = StampScript()
        let poller = FreshnessPoller(interval: .seconds(30)) { try await script.fetch() }
        let (log, drain) = await record(poller)
        await poller.checkNow() // baseline "1-0"
        await script.set("2-0")
        await script.hold()
        await poller.start() // first loop check parks inside the fetch
        while await script.fetches < 2 { await Task.yield() }
        await poller.stop()
        await script.release() // the fetch now returns "2-0" to a stopped poller
        await settle()
        #expect(await log.changes.isEmpty)
        #expect(await poller.stamp == "1-0")
        // The change is not lost: the next check still sees it.
        await poller.checkNow()
        await settle()
        #expect(await log.changes == ["2-0"])
        drain.cancel()
    }

    @Test("a sleeper that ignores cancellation does not buy one more check")
    func stubbornSleeper() async throws {
        let script = StampScript()
        let gate = AsyncStream<Void>.makeStream()
        let poller = FreshnessPoller(
            interval: .milliseconds(1),
            sleep: { _ in for await _ in gate.stream { return } }, // returns normally, never throws
            fetchStamp: { try await script.fetch() }
        )
        await poller.start()
        while await script.fetches < 1 { await Task.yield() }
        await poller.stop()
        gate.continuation.yield() // the sleep "finishes" after the stop
        try await Task.sleep(for: .milliseconds(40))
        #expect(await script.fetches == 1)
    }

    @Test("a cancelled subscriber is dropped; the others keep hearing")
    func subscriberCancellation() async throws {
        let script = StampScript()
        let poller = FreshnessPoller { try await script.fetch() }
        let (a, taskA) = await record(poller)
        let (b, taskB) = await record(poller)
        #expect(await poller.subscriberCount == 2)
        await poller.checkNow()
        taskA.cancel()
        await taskA.value
        for _ in 0..<50 where await poller.subscriberCount != 1 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await poller.subscriberCount == 1)
        await script.set("2-0")
        await poller.checkNow()
        await settle()
        #expect(await a.changes.isEmpty)
        #expect(await b.changes == ["2-0"])
        taskB.cancel()
    }

    @Test("releasing the poller stops the loop and ends every stream")
    func deallocationStopsEverything() async throws {
        let script = StampScript()
        var poller: FreshnessPoller? = FreshnessPoller(interval: .milliseconds(5)) { try await script.fetch() }
        let stream = await poller!.events()
        let finished = Task { for await _ in stream {} ; return true }
        await poller!.start()
        while await script.fetches < 2 { await Task.yield() }
        poller = nil
        // The stream ends (deinit finishes it); nothing keeps the loop alive.
        let ended = await withTaskGroup(of: Bool.self) { group in
            group.addTask { await finished.value }
            group.addTask { try? await Task.sleep(for: .seconds(2)); return false }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        #expect(ended)
        try await Task.sleep(for: .milliseconds(40))
        let after = await script.fetches
        try await Task.sleep(for: .milliseconds(60))
        #expect(await script.fetches == after)
        finished.cancel()
    }

    @Test("checks never overlap, however many callers race")
    func racingChecks() async throws {
        let transport = ParkedTransport()
        let api = CalendromeAPI(baseURL: URL(string: "http://127.0.0.1:3999")!, transport: transport)
        let poller = FreshnessPoller(api: api, interval: .milliseconds(1))
        await poller.start()
        let hammer = Task {
            await withTaskGroup(of: Void.self) { group in
                for i in 0..<100 {
                    group.addTask {
                        if i.isMultiple(of: 10) { await poller.setPaused(i.isMultiple(of: 20)) }
                        await poller.checkNow()
                    }
                }
            }
        }
        try await Task.sleep(for: .milliseconds(80))
        hammer.cancel()
        await poller.stop()
        await hammer.value
        await settle() // the cancelled request unwinds asynchronously
        #expect(await transport.peak == 1) // one request in flight at a time, as usePolling's `inflight`
        #expect(await transport.active == 0)
    }

    @Test("start and stop from many tasks leave one loop or none")
    func racingStartStop() async throws {
        let script = StampScript()
        let poller = FreshnessPoller(interval: .milliseconds(2)) { try await script.fetch() }
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<60 {
                group.addTask { if i.isMultiple(of: 2) { await poller.start() } else { await poller.stop() } }
            }
        }
        await poller.stop()
        #expect(await poller.isRunning == false)
        try await Task.sleep(for: .milliseconds(40))
        let after = await script.fetches
        try await Task.sleep(for: .milliseconds(60))
        #expect(await script.fetches == after) // no orphaned loop still polling
    }
}
