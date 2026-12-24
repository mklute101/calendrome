// No React source: what the app leaves on disk for the widget extension.
// The snapshot is the server's own JSON, body by body, so the extension
// decodes it with the same models as a live response. It also names the
// server the extension may ask for something fresher.

import Foundation

public struct WidgetSnapshot: Codable, Sendable, Hashable {
    public static let currentSchema = 1

    public var schema: Int
    public var fetchedAt: Date
    /// The server these bodies came from. The extension refetches from
    /// here and nowhere else: without a snapshot it talks to nobody.
    public var server: String?
    /// The Monday the bodies were fetched for.
    public var weekStart: String
    /// Request path (with its query) to response body.
    public var responses: [String: String]

    public init(fetchedAt: Date, server: String?, weekStart: String, responses: [String: String]) {
        schema = Self.currentSchema
        self.fetchedAt = fetchedAt
        self.server = server
        self.weekStart = weekStart
        self.responses = responses
    }

    public var serverURL: URL? {
        server.flatMap(URL.init(string:))
    }

    static func key(_ request: URLRequest) -> String {
        guard let url = request.url else { return "" }
        return url.query.map { "\(url.path)?\($0)" } ?? url.path
    }
}

/// Where the snapshot lives. The app (not sandboxed) writes it; the
/// extension reads it through a read-only sandbox exception for exactly
/// this directory, which needs no team id and no App Group.
public struct WidgetSnapshotStore: Sendable, Hashable {
    /// Relative to the real home directory; the extension's entitlement
    /// (`CalendromeWidgets.entitlements`) names the same path.
    public static let homeRelativeDirectory = "Library/Application Support/Calendrome/Widgets"
    public static let fileName = "snapshot.json"
    /// Overrides the directory: sandbox runs and tests.
    public static let environmentKey = "CALENDROME_WIDGET_DIR"

    public var directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// The production directory under the user's real home, which inside
    /// an App Sandbox is not `NSHomeDirectory()`.
    public static var standard: WidgetSnapshotStore {
        WidgetSnapshotStore(directory: realHomeDirectory.appending(path: homeRelativeDirectory, directoryHint: .isDirectory))
    }

    /// `CALENDROME_WIDGET_DIR`, else nil.
    public static func override(environment: [String: String]) -> WidgetSnapshotStore? {
        guard let raw = environment[environmentKey], !raw.isEmpty else { return nil }
        return WidgetSnapshotStore(directory: URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true))
    }

    public static var realHomeDirectory: URL {
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    public var fileURL: URL {
        directory.appending(path: Self.fileName)
    }

    /// Nil when there is no file, or it is from another schema.
    public func read() -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: fileURL),
              let snapshot = try? Self.decoder.decode(WidgetSnapshot.self, from: data),
              snapshot.schema == WidgetSnapshot.currentSchema
        else { return nil }
        return snapshot
    }

    /// The snapshot holds the whole week, personal items included (the
    /// category view is applied when a widget draws), so the directory
    /// and the file are the user's alone wherever they are written.
    public func write(_ snapshot: WidgetSnapshot) throws {
        let files = FileManager.default
        try files.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        // An existing directory keeps the mode it was made with.
        try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try Self.encoder.encode(snapshot).write(to: fileURL, options: .atomic)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    public func remove() {
        try? FileManager.default.removeItem(at: fileURL)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

/// Passes requests through and keeps every 2xx body, by path.
final class CapturingTransport: HTTPTransport, @unchecked Sendable {
    private let inner: any HTTPTransport
    private let lock = NSLock()
    private var bodies: [String: String] = [:]

    init(_ inner: any HTTPTransport) {
        self.inner = inner
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        let response = try await inner.send(request)
        if (200..<300).contains(response.status) {
            let body = String(decoding: response.body, as: UTF8.self)
            lock.withLock { bodies[WidgetSnapshot.key(request)] = body }
        }
        return response
    }

    var responses: [String: String] {
        lock.withLock { bodies }
    }
}

/// Answers from a snapshot's bodies; anything else is a 404.
struct StoredTransport: HTTPTransport {
    var responses: [String: String]

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        guard request.httpMethod ?? "GET" == "GET", let body = responses[WidgetSnapshot.key(request)] else {
            return HTTPResponse(status: 404, body: Data(#"{"error":"not in the widget snapshot"}"#.utf8))
        }
        return HTTPResponse(status: 200, body: Data(body.utf8))
    }
}
