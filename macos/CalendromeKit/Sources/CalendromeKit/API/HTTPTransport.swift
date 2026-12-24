// The seam under CalendromeAPI: `fetch` in src/gui/app/api.ts. Injectable so
// tests stub it and nothing in the client depends on URLSession directly.

import Foundation

/// What a transport hands back: the status and the raw body.
public struct HTTPResponse: Sendable, Equatable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data = Data()) {
        self.status = status
        self.body = body
    }
}

/// Sends one request. Throws only when no HTTP response arrived (server
/// down, timeout, cancelled); a 4xx/5xx is a normal return.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPResponse
}

/// The production transport. No cache, no cookies: freshness data must
/// never come from an HTTP cache (#132). URLSession adds no `Origin`
/// header, which is what the server's write guard expects of a native
/// client (src/gui/server.ts).
public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = URLSessionTransport.makeSession()) {
        self.session = session
    }

    public static func makeSession(timeout: TimeInterval = 15) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = timeout
        config.waitsForConnectivity = false
        // The server is on loopback: never hand the request to a system proxy.
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config)
    }

    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return HTTPResponse(status: http.statusCode, body: data)
    }
}
