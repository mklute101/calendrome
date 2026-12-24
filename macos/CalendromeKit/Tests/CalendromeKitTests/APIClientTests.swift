// Request building and error mapping of CalendromeAPI against a stub
// transport: the behaviours of `request` / `post` in src/gui/app/api.ts.

import Foundation
import Testing
@testable import CalendromeKit

@Suite("API client")
struct APIClientTests {
    // MARK: - Base URL and port (src/gui/launcher.ts guiPort)

    @Test func portResolution() {
        #expect(CalendromeAPI.port(environment: [:]) == CalendromeAPI.defaultPort)
        #expect(CalendromeAPI.port(environment: ["PORT": "3838"]) == 3838)
        #expect(CalendromeAPI.port(environment: ["CALENDROME_GUI_PORT": "4000", "PORT": "3838"]) == 4000)
        #expect(CalendromeAPI.port(environment: ["PORT": "not-a-port"]) == CalendromeAPI.defaultPort)
        #expect(CalendromeAPI.port(environment: ["PORT": "70000"]) == CalendromeAPI.defaultPort)
        #expect(CalendromeAPI.defaultBaseURL(environment: [:]).absoluteString == "http://127.0.0.1:\(CalendromeAPI.defaultPort)")
        #expect(CalendromeAPI.defaultBaseURL(environment: ["PORT": "3841"]).absoluteString == "http://127.0.0.1:3841")
    }

    @Test func requestsTargetTheBaseURL() async throws {
        let transport = StubTransport(body: Data(#"{"db":"/x.db","stamp":"1-0"}"#.utf8))
        let api = CalendromeAPI(baseURL: URL(string: "http://127.0.0.1:3999")!, transport: transport)
        let version = try await api.fetchVersion()
        #expect(version == VersionPayload(db: "/x.db", stamp: "1-0"))
        let sent = try #require(await transport.last)
        #expect(sent.url?.absoluteString == "http://127.0.0.1:3999/api/version")
    }

    // MARK: - Request shape

    @Test("GETs carry no body, no content-type, no Origin")
    func getShape() async throws {
        let transport = StubTransport(body: Data(#"{"tasks":[]}"#.utf8))
        _ = try await makeAPI(transport).fetchTasks()
        let sent = try #require(await transport.last)
        #expect(sent.httpMethod == "GET")
        #expect(sent.httpBody == nil)
        #expect(sent.value(forHTTPHeaderField: "content-type") == nil)
        #expect(sent.value(forHTTPHeaderField: "Origin") == nil)
        #expect(sent.cachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
    }

    @Test("a bodyless POST still sends content-type, like api.ts")
    func bodylessPost() async throws {
        let exchange = try Fixtures.exchange("skip-placement")
        let transport = try StubTransport(json: exchange.response.body)
        _ = try await makeAPI(transport).skipPlacement(id: 79)
        let sent = try #require(await transport.last)
        #expect(sent.httpMethod == "POST")
        #expect(sent.pathAndQuery == "/api/placements/79/skip")
        #expect(sent.httpBody == nil)
        #expect(sent.value(forHTTPHeaderField: "content-type") == "application/json")
        #expect(sent.value(forHTTPHeaderField: "Origin") == nil)
    }

    private func sentBody(_ call: @Sendable (CalendromeAPI) async throws -> Void) async throws -> JSON {
        // The response will not decode; only the request matters here.
        let transport = StubTransport(body: Data("{}".utf8))
        try? await call(makeAPI(transport))
        return try JSON(data: try #require(await transport.last?.httpBody))
    }

    @Test("optional arguments are omitted, not sent as null")
    func optionalsOmitted() async throws {
        let place = try await sentBody { _ = try await $0.placeTask(taskID: 7, start: "2026-10-16T20:00:00Z") }
        #expect(place == .object(["task_id": .number(7), "start": .string("2026-10-16T20:00:00Z")]))

        // api.ts sends `{}` for a confirm with no arguments.
        let confirm = try await sentBody { _ = try await $0.confirmPlacement(id: 3) }
        #expect(confirm == .object([:]))

        let pull = try await sentBody {
            _ = try await $0.pullEnvelope(week: "2026-10-12", to: EnvelopeRef(type: .goal, id: "2"), minutes: 30)
        }
        #expect(pull == .object([
            "week": .string("2026-10-12"),
            "to": .object(["type": .string("goal"), "id": .string("2")]),
            "minutes": .number(30),
        ]))

        let mode = try await sentBody { _ = try await $0.setWeekMode(week: "2026-10-12", mode: .light) }
        #expect(mode == .object(["week": .string("2026-10-12"), "mode": .string("light")]))

        let block = try await sentBody {
            _ = try await $0.placeBlock(envelopeType: .project, envelopeID: "luxe", start: "2026-10-16T15:30:00Z", durationMinutes: 60)
        }
        #expect(block["end"] == nil)
        #expect(block["duration_minutes"] == .number(60))
    }

    @Test("null is sent where null is the value")
    func explicitNulls() async throws {
        // The server checks `'until' in body`; omitting the key is a 400.
        let snooze = try await sentBody { _ = try await $0.snoozeTask(id: 11, until: nil) }
        #expect(snooze == .object(["until": .null]))
        let until = try await sentBody { _ = try await $0.snoozeTask(id: 11, until: "2026-10-20") }
        #expect(until == .object(["until": .string("2026-10-20")]))

        // `minutes: null` snoozes the envelope; the server rejects a missing key.
        let assign = try await sentBody {
            _ = try await $0.assignEnvelope(envelopeType: .project, envelopeID: "ops", week: "2026-10-12", minutes: nil)
        }
        #expect(assign == .object([
            "envelope_type": .string("project"), "envelope_id": .string("ops"),
            "week": .string("2026-10-12"), "minutes": .null,
        ]))
    }

    @Test func queryStrings() async throws {
        let transport = StubTransport(body: Data("{}".utf8))
        let api = makeAPI(transport)
        _ = try? await api.fetchInsights(week: "2026-10-12")
        #expect(await transport.last?.pathAndQuery == "/api/insights?week=2026-10-12&weeks=6")
        _ = try? await api.fetchWrapped(year: nil, category: "work")
        #expect(await transport.last?.pathAndQuery == "/api/wrapped?category=work")
        _ = try? await api.fetchAgentRuns(taskID: 4, status: .succeeded, reviewOpen: false, limit: 10)
        #expect(await transport.last?.pathAndQuery == "/api/agent-runs?task_id=4&status=succeeded&review_open=0&limit=10")
        // A `+` offset must not reach the server as a space.
        _ = try? await api.fetchAgentTasks(since: "2026-10-16T08:00:00+02:00", until: "2026-10-16T12:45:00Z")
        #expect(await transport.last?.pathAndQuery
            == "/api/agent-tasks?since=2026-10-16T08:00:00%2B02:00&until=2026-10-16T12:45:00Z")
        // Reserved and non-ASCII characters in a category id are percent-encoded as UTF-8.
        _ = try? await api.fetchWrapped(year: 2026, category: "caf\u{e9} & co")
        #expect(await transport.last?.pathAndQuery == "/api/wrapped?year=2026&category=caf%C3%A9%20%26%20co")
        #expect(CalendromeAPI.encodeQueryValue("a=b#c?d/e") == "a%3Db%23c%3Fd%2Fe")
    }

    // MARK: - Errors

    @Test("an HTTP error carries the server's message")
    func httpErrorMessage() async throws {
        let transport = StubTransport(status: 409, body: Data(#"{"error":"cannot move a confirmed entry"}"#.utf8))
        let error = await #expect(throws: CalendromeAPIError.self) {
            _ = try await makeAPI(transport).movePlacement(id: 54, start: "2026-10-16T20:00:00Z")
        }
        #expect(error == .http(status: 409, message: "cannot move a confirmed entry"))
        #expect(error?.isConflict == true)
        #expect(error?.status == 409)
        #expect(error?.message == "cannot move a confirmed entry")
        #expect(error?.localizedDescription == "cannot move a confirmed entry")
        #expect(error?.isServerUnreachable == false)
    }

    @Test("a non-JSON error body falls back to the status line")
    func httpErrorWithoutJSON() async throws {
        for (status, body, expected) in [
            (404, "<html>Cannot POST /api/nope</html>", "404 Not Found"),
            (500, "", "500 Internal Server Error"),
            (503, #"{"message":"no error key"}"#, "503 Service Unavailable"),
            (400, #"{"error":""}"#, "400 Bad Request"),
        ] {
            let transport = StubTransport(status: status, body: Data(body.utf8))
            let error = await #expect(throws: CalendromeAPIError.self) {
                _ = try await makeAPI(transport).fetchTasks()
            }
            #expect(error == .http(status: status, message: expected))
        }
        let notFound = CalendromeAPIError.http(status: 404, message: "task 9 not found")
        #expect(notFound.isNotFound)
        #expect(!notFound.isConflict)
    }

    @Test("no response at all is a transport error")
    func transportError() async throws {
        let refused = StubTransport { _ in throw URLError(.cannotConnectToHost) }
        let error = await #expect(throws: CalendromeAPIError.self) {
            _ = try await makeAPI(refused).fetchVersion()
        }
        guard case .transport(_, let code) = try #require(error) else {
            Issue.record("expected .transport, got \(String(describing: error))")
            return
        }
        #expect(code == URLError.Code.cannotConnectToHost.rawValue)
        #expect(error?.isServerUnreachable == true)
        #expect(error?.status == nil)

        struct Boom: Error {}
        let other = StubTransport { _ in throw Boom() }
        let second = await #expect(throws: CalendromeAPIError.self) {
            _ = try await makeAPI(other).fetchVersion()
        }
        guard case .transport(_, nil) = try #require(second) else {
            Issue.record("expected .transport without a URLError code")
            return
        }
    }

    @Test("a 200 with the wrong shape is a decoding error naming the key")
    func decodingError() async throws {
        let missing = StubTransport(body: Data(#"{"db":"/x.db"}"#.utf8))
        let error = await #expect(throws: CalendromeAPIError.self) {
            _ = try await makeAPI(missing).fetchVersion()
        }
        #expect(error == .decoding(path: "/api/version", detail: "missing key 'stamp' at (root)"))

        let wrongType = StubTransport(body: Data(#"{"tasks":[{"id":"seven"}]}"#.utf8))
        let second = await #expect(throws: CalendromeAPIError.self) {
            _ = try await makeAPI(wrongType).fetchTasks()
        }
        guard case .decoding(let path, let detail) = try #require(second) else {
            Issue.record("expected .decoding")
            return
        }
        #expect(path == "/api/tasks")
        #expect(detail.contains("tasks.[0].id"))

        let html = StubTransport(body: Data("<html></html>".utf8))
        let third = await #expect(throws: CalendromeAPIError.self) {
            _ = try await makeAPI(html).fetchProjects()
        }
        guard case .decoding = try #require(third) else {
            Issue.record("expected .decoding for a non-JSON 200")
            return
        }
    }

    @Test("the real transport reports a dead port as unreachable")
    func urlSessionTransportUnreachable() async throws {
        // Port 9 (discard) on loopback: nothing listens there.
        let api = CalendromeAPI(
            baseURL: URL(string: "http://127.0.0.1:9")!,
            transport: URLSessionTransport(session: URLSessionTransport.makeSession(timeout: 2))
        )
        let error = await #expect(throws: CalendromeAPIError.self) {
            _ = try await api.fetchVersion()
        }
        #expect(error?.isServerUnreachable == true)
    }
}
