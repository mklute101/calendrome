// No React source: an HTTPTransport that answers from the fixtures
// recorded for the Kit tests (Tests/CalendromeKitTests/Fixtures), so a
// snapshot or a UI test needs no server. Development tooling only.

import Foundation
import CalendromeKit

public struct FixtureTransport: HTTPTransport {
    public static let defaultSet = "demo"

    public enum FixtureError: Error, CustomStringConvertible {
        case missingDirectory(URL)
        case unknownSet(String)

        public var description: String {
            switch self {
            case .missingDirectory(let url):
                "fixtures not found at \(url.path); set CALENDROME_FIXTURES to Tests/CalendromeKitTests/Fixtures"
            case .unknownSet(let name):
                "no fixtures named '\(name)-*' in Fixtures/rare (sets: demo, after-writes, rare, empty, lossy)"
            }
        }
    }

    /// `CALENDROME_FIXTURES`, else the checkout this file was built from.
    public static func defaultDirectory(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let override = environment["CALENDROME_FIXTURES"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        #if DEBUG
        // …/Sources/CalendromeUI/Core/Snapshot/FixtureTransport.swift -> package root
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        return root.appending(path: "Tests/CalendromeKitTests/Fixtures", directoryHint: .isDirectory)
        #else
        // A release build carries no build path: fixtures need CALENDROME_FIXTURES.
        return URL(fileURLWithPath: "Tests/CalendromeKitTests/Fixtures", isDirectory: true)
        #endif
    }

    /// The port in the base URL of an API built on fixtures. Never 3737.
    public static let baseURL = URL(string: "http://127.0.0.1:1")!

    private struct Answer: Sendable {
        var status: Int
        var body: Data
    }

    /// Exact `METHOD path?query`.
    private var exact: [String: Answer] = [:]
    /// `METHOD path`, for a query nobody recorded (another week).
    private var byPath: [String: Answer] = [:]
    public let set: String

    /// - Parameter set:
    ///   - `demo`: the GET fixtures of the demo week (Mon 2026-10-12);
    ///   - `after-writes`: the same, as recorded after the write exchanges;
    ///   - `rare`, `empty`, `lossy`: the demo set with the `Fixtures/rare`
    ///     exchanges of that prefix laid over it.
    public init(set: String = FixtureTransport.defaultSet, directory: URL? = nil) throws {
        let directory = directory ?? Self.defaultDirectory()
        self.set = set
        let getDirectory = directory.appending(path: "get")
        guard let indexData = try? Data(contentsOf: getDirectory.appending(path: "_index.json")),
              let index = try? JSONDecoder().decode([String: String].self, from: indexData)
        else { throw FixtureError.missingDirectory(directory) }

        let preferAfterWrites = set == "after-writes"
        // Base names first, so a `-after-writes` twin only wins when asked for.
        let names = index.keys.sorted { a, b in
            let aw = a.hasSuffix("-after-writes"), bw = b.hasSuffix("-after-writes")
            if aw != bw { return preferAfterWrites ? bw : aw }
            return a.count > b.count
        }
        for name in names {
            guard let path = index[name],
                  let body = try? Data(contentsOf: getDirectory.appending(path: "\(name).json"))
            else { continue }
            register(method: "GET", path: path, answer: Answer(status: 200, body: body))
        }

        // Recorded writes answer a POST to the same route.
        for exchange in Self.exchanges(in: directory.appending(path: "exchanges")) where exchange.method == "POST" {
            guard exchange.status < 400 else { continue }
            register(method: "POST", path: exchange.path, answer: Answer(status: exchange.status, body: exchange.body))
        }

        if !["demo", "after-writes"].contains(set) {
            let overlay = Self.exchanges(in: directory.appending(path: "rare"))
                .filter { $0.name.hasPrefix("\(set)-") && $0.method == "GET" && $0.status == 200 }
            guard !overlay.isEmpty else { throw FixtureError.unknownSet(set) }
            // Longest name first so the plain one (`rare-week`) lands last and wins.
            for exchange in overlay.sorted(by: { $0.name.count > $1.name.count }) {
                register(method: "GET", path: exchange.path, answer: Answer(status: 200, body: exchange.body))
            }
        }
    }

    private mutating func register(method: String, path: String, answer: Answer) {
        exact["\(method) \(path)"] = answer
        let bare = path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? path
        byPath["\(method) \(Self.shape(bare))"] = answer
    }

    /// `/api/tasks/21/complete` -> `/api/tasks/*/complete`: a write to
    /// another id gets the recorded answer for the same route.
    private static func shape(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: false)
            .map { !$0.isEmpty && $0.allSatisfy(\.isNumber) ? "*" : String($0) }
            .joined(separator: "/")
    }

    private struct Recorded {
        var name: String
        var method: String
        var path: String
        var status: Int
        var body: Data
    }

    private static func exchanges(in directory: URL) -> [Recorded] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { $0.path < $1.path }.compactMap { file in
            guard let data = try? Data(contentsOf: file),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let request = root["request"] as? [String: Any],
                  let response = root["response"] as? [String: Any],
                  let method = request["method"] as? String,
                  let path = request["path"] as? String,
                  let status = response["status"] as? Int,
                  let bodyObject = response["body"],
                  let body = try? JSONSerialization.data(withJSONObject: bodyObject, options: [.fragmentsAllowed])
            else { return nil }
            return Recorded(
                name: (root["name"] as? String) ?? file.deletingPathExtension().lastPathComponent,
                method: method, path: path, status: status, body: body
            )
        }
    }

    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        let method = request.httpMethod ?? "GET"
        guard let url = request.url else { return Self.notRecorded(method, "?") }
        let path = url.path(percentEncoded: true)
        let full = url.query(percentEncoded: true).map { "\(path)?\($0)" } ?? path
        if let answer = exact["\(method) \(full)"] ?? byPath["\(method) \(Self.shape(path))"] {
            return HTTPResponse(status: answer.status, body: answer.body)
        }
        return Self.notRecorded(method, full)
    }

    private static func notRecorded(_ method: String, _ path: String) -> HTTPResponse {
        let body = try? JSONSerialization.data(withJSONObject: ["error": "fixtures: \(method) \(path) is not recorded"])
        return HTTPResponse(status: 501, body: body ?? Data())
    }
}
