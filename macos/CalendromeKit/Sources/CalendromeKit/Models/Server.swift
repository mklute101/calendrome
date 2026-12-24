// Mirrors GET /api/version and GET /api/health in src/gui/server.ts
// (src/health/checks.ts) and the `{error}` body every failing route sends.

import Foundation

/// GET /api/version: the change stamp the freshness poll compares (#132).
public struct VersionPayload: Codable, Sendable, Hashable {
    /// Absolute path of the database this server is serving.
    public var db: String
    /// Opaque; changes on any committed write. Compare for equality only.
    public var stamp: String

    public init(db: String, stamp: String) {
        self.db = db
        self.stamp = stamp
    }

    enum CodingKeys: String, CodingKey {
        case db
        case stamp
    }
}

public struct HealthCheck: Codable, Sendable, Hashable {
    public var name: String
    public var ok: Bool
    public var detail: String

    public init(name: String, ok: Bool, detail: String) {
        self.name = name
        self.ok = ok
        self.detail = detail
    }

    enum CodingKeys: String, CodingKey {
        case name
        case ok
        case detail
    }
}

/// GET /api/health.
public struct HealthReport: Codable, Sendable, Hashable {
    public var ok: Bool
    public var failing: Int
    public var db: String
    public var checks: [HealthCheck]

    public init(
        ok: Bool,
        failing: Int,
        db: String,
        checks: [HealthCheck]
    ) {
        self.ok = ok
        self.failing = failing
        self.db = db
        self.checks = checks
    }

    enum CodingKeys: String, CodingKey {
        case ok
        case failing
        case db
        case checks
    }
}

/// The JSON body of a failing route.
public struct APIErrorBody: Codable, Sendable, Hashable {
    public var error: String?

    public init(error: String? = nil) {
        self.error = error
    }

    enum CodingKeys: String, CodingKey {
        case error
    }
}
