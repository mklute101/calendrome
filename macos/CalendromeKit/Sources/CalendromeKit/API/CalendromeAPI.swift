// Mirrors src/gui/app/api.ts: `request`, `post`, and the base URL the SPA
// gets for free from its own origin. Port resolution follows
// src/gui/launcher.ts (`guiPort`).

import Foundation

/// Client of the GUI HTTP server (src/gui/server.ts). One method per
/// function in api.ts, same paths, methods, query params and JSON bodies.
/// A value type over an injectable transport; safe to share across tasks.
public struct CalendromeAPI: Sendable {
    public static let defaultPort = 3737

    public let baseURL: URL
    private let transport: any HTTPTransport

    public init(
        baseURL: URL = CalendromeAPI.defaultBaseURL(),
        transport: any HTTPTransport = URLSessionTransport()
    ) {
        self.baseURL = baseURL
        self.transport = transport
    }

    /// `CALENDROME_GUI_PORT`, else `PORT`, else 3737, as the server and
    /// launcher resolve it. A value that is not a valid port falls back
    /// to 3737.
    public static func port(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Int {
        let raw = environment["CALENDROME_GUI_PORT"] ?? environment["PORT"]
        guard let raw, let port = Int(raw.trimmingCharacters(in: .whitespaces)), (1...65535).contains(port) else {
            return defaultPort
        }
        return port
    }

    /// `http://127.0.0.1:<port>`: the server binds 127.0.0.1 only.
    public static func defaultBaseURL(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        baseURL(port: port(environment: environment))
    }

    public static func baseURL(port: Int) -> URL {
        URL(string: "http://127.0.0.1:\(port)")!
    }

    // MARK: - Request plumbing

    /// GET `path` (already carrying its query string) and decode the JSON body.
    public func get<Response: Decodable>(
        _ path: String,
        as type: Response.Type = Response.self
    ) async throws -> Response {
        try await send(method: "GET", path: path, body: nil)
    }

    /// POST with no body. Like api.ts, the content-type header is still sent.
    public func post<Response: Decodable>(
        _ path: String,
        as type: Response.Type = Response.self
    ) async throws -> Response {
        try await send(method: "POST", path: path, body: nil)
    }

    /// POST a JSON body.
    public func post<Body: Encodable, Response: Decodable>(
        _ path: String,
        body: Body,
        as type: Response.Type = Response.self
    ) async throws -> Response {
        let data: Data
        do {
            data = try Self.makeEncoder().encode(body)
        } catch {
            throw CalendromeAPIError.invalidRequest("could not encode body for \(path): \(error)")
        }
        return try await send(method: "POST", path: path, body: data)
    }

    /// The exact request a call sends. Exposed for tests and diagnostics.
    public func urlRequest(method: String, path: String, body: Data?) throws -> URLRequest {
        guard let url = URL(string: path, relativeTo: baseURL)?.absoluteURL else {
            throw CalendromeAPIError.invalidRequest("bad path: \(path)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        if method == "POST" {
            request.setValue("application/json", forHTTPHeaderField: "content-type")
            request.httpBody = body
        }
        return request
    }

    private func send<Response: Decodable>(
        method: String,
        path: String,
        body: Data?
    ) async throws -> Response {
        let request = try urlRequest(method: method, path: path, body: body)
        // A cancelled task sends nothing: a write must not reach the server
        // after its caller gave up on it.
        if Task.isCancelled { throw CalendromeAPIError.cancelled }
        let response: HTTPResponse
        do {
            response = try await transport.send(request)
        } catch let error as CalendromeAPIError {
            throw error
        } catch is CancellationError {
            throw CalendromeAPIError.cancelled
        } catch let error as URLError where error.code == .cancelled {
            // URLSession reports task cancellation as URLError(.cancelled).
            throw CalendromeAPIError.cancelled
        } catch let error as URLError {
            throw CalendromeAPIError.transport(
                message: error.localizedDescription,
                urlErrorCode: error.code.rawValue
            )
        } catch {
            throw CalendromeAPIError.transport(message: error.localizedDescription, urlErrorCode: nil)
        }

        guard (200..<300).contains(response.status) else {
            throw CalendromeAPIError.http(
                status: response.status,
                message: Self.errorMessage(status: response.status, body: response.body)
            )
        }
        do {
            return try JSONDecoder().decode(Response.self, from: response.body)
        } catch {
            throw CalendromeAPIError.decoding(path: path, detail: Self.describe(error))
        }
    }

    /// The body's `error` string when there is one, else the status line.
    static func errorMessage(status: Int, body: Data) -> String {
        if let parsed = try? JSONDecoder().decode(APIErrorBody.self, from: body),
           let message = parsed.error, !message.isEmpty {
            return message
        }
        return "\(status) \(statusText(status))"
    }

    static func statusText(_ status: Int) -> String {
        switch status {
        case 400: "Bad Request"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 409: "Conflict"
        case 500: "Internal Server Error"
        case 502: "Bad Gateway"
        case 503: "Service Unavailable"
        default: HTTPURLResponse.localizedString(forStatusCode: status).capitalized
        }
    }

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// Names the key path that failed, which the default description buries.
    static func describe(_ error: any Error) -> String {
        func path(_ context: DecodingError.Context) -> String {
            let joined = context.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
            return joined.isEmpty ? "(root)" : joined
        }
        guard let error = error as? DecodingError else { return String(describing: error) }
        switch error {
        case .keyNotFound(let key, let context):
            return "missing key '\(key.stringValue)' at \(path(context))"
        case .typeMismatch(_, let context):
            return "type mismatch at \(path(context)): \(context.debugDescription)"
        case .valueNotFound(_, let context):
            return "unexpected null at \(path(context)): \(context.debugDescription)"
        case .dataCorrupted(let context):
            return "bad data at \(path(context)): \(context.debugDescription)"
        @unknown default:
            return String(describing: error)
        }
    }

    /// Builds `path?k=v&...`, skipping nil values. Values are
    /// percent-encoded so an ISO timestamp with a `+` offset survives.
    static func path(_ path: String, query: [(String, String?)]) -> String {
        let pairs = query.compactMap { name, value in
            value.map { "\(name)=\(encodeQueryValue($0))" }
        }
        return pairs.isEmpty ? path : path + "?" + pairs.joined(separator: "&")
    }

    /// RFC 3986 unreserved plus ":". ASCII only: `CharacterSet.alphanumerics`
    /// would let a non-ASCII letter through unencoded.
    private static let queryValueAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:"
    )

    static func encodeQueryValue(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: queryValueAllowed) ?? value
    }
}
