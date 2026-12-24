// A transport that answers from memory and records what it was asked.

import Foundation
@testable import CalendromeKit

actor StubTransport: HTTPTransport {
    typealias Handler = @Sendable (URLRequest) throws -> HTTPResponse

    private(set) var requests: [URLRequest] = []
    private let handler: Handler

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    /// Always answers with one response.
    init(status: Int = 200, body: Data) {
        self.handler = { _ in HTTPResponse(status: status, body: body) }
    }

    init(status: Int = 200, json: JSON) throws {
        let body = try json.data
        self.handler = { _ in HTTPResponse(status: status, body: body) }
    }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        requests.append(request)
        return try handler(request)
    }

    var last: URLRequest? { requests.last }
}

extension URLRequest {
    /// Path plus query, as api.ts writes it.
    var pathAndQuery: String {
        guard let url else { return "" }
        let path = url.path(percentEncoded: true)
        return url.query(percentEncoded: true).map { "\(path)?\($0)" } ?? path
    }
}

func makeAPI(_ transport: StubTransport) -> CalendromeAPI {
    CalendromeAPI(baseURL: URL(string: "http://127.0.0.1:3999")!, transport: transport)
}
