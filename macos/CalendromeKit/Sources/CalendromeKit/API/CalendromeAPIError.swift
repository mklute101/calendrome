// Mirrors `ApiError` and the error path of `request` in src/gui/app/api.ts,
// split by cause so a store can tell "server is down" from a domain guard.

import Foundation

public enum CalendromeAPIError: Error, Sendable, Equatable {
    /// No HTTP response: the server is not running, the connection dropped,
    /// or the request timed out. `urlErrorCode` is the `URLError.Code` raw
    /// value when the failure was a `URLError`.
    case transport(message: String, urlErrorCode: Int?)

    /// The server answered with a non-2xx status. `message` is the body's
    /// `error` string when present ("cannot move a confirmed entry"), else
    /// the status line, exactly what api.ts puts in a toast. The server
    /// uses 400 for a malformed request, 403 for a cross-origin write,
    /// 404 when the message says "not found", 409 for every other guard.
    case http(status: Int, message: String)

    /// A 2xx response whose body did not match the expected shape.
    case decoding(path: String, detail: String)

    /// The request could not be built (bad base URL, unencodable body).
    case invalidRequest(String)

    /// The calling task was cancelled before a response arrived (a view
    /// went away, a newer fetch replaced this one). Not a server fault:
    /// never show it, never treat it as "server down". api.ts has no
    /// counterpart because the SPA never aborts a fetch.
    case cancelled
}

extension CalendromeAPIError {
    /// The HTTP status, when the server answered.
    public var status: Int? {
        if case .http(let status, _) = self { return status }
        return nil
    }

    /// Text fit for a toast.
    public var message: String {
        switch self {
        case .transport(let message, _): message
        case .http(_, let message): message
        case .decoding(let path, let detail): "unexpected response from \(path): \(detail)"
        case .invalidRequest(let detail): detail
        case .cancelled: "cancelled"
        }
    }

    /// True when the caller's task was cancelled mid-request.
    public var isCancelled: Bool { self == .cancelled }

    /// True when no server answered: the app shell may need to start one.
    /// A cancelled request is not this.
    public var isServerUnreachable: Bool {
        if case .transport = self { return true }
        return false
    }

    /// A domain guard refused the write (409).
    public var isConflict: Bool { status == 409 }

    public var isNotFound: Bool { status == 404 }
}

extension CalendromeAPIError: LocalizedError {
    public var errorDescription: String? { message }
}
