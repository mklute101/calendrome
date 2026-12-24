// Loads the JSON recorded by macos/scripts/record-fixtures.sh.

import Foundation
import Testing
@testable import CalendromeKit

enum Fixtures {
    static let root: URL = {
        guard let url = Bundle.module.url(forResource: "Fixtures", withExtension: nil) else {
            fatalError("Fixtures directory missing from the test bundle")
        }
        return url
    }()

    /// Raw body of a GET fixture.
    static func get(_ name: String) throws -> Data {
        try Data(contentsOf: root.appendingPathComponent("get/\(name).json"))
    }

    /// GET fixture name -> the path it was recorded from.
    static func getIndex() throws -> [String: String] {
        try JSONDecoder().decode([String: String].self, from: get("_index"))
    }

    static func exchange(_ name: String) throws -> Exchange {
        let data = try Data(contentsOf: root.appendingPathComponent("exchanges/\(name).json"))
        return try JSONDecoder().decode(Exchange.self, from: data)
    }

    static func exchangeNames() throws -> [String] {
        try FileManager.default
            .contentsOfDirectory(atPath: root.appendingPathComponent("exchanges").path)
            .filter { $0.hasSuffix(".json") }
            .map { String($0.dropLast(5)) }
            .sorted()
    }

    /// Decodes a GET fixture and checks nothing was dropped on the way.
    static func decode<T: Codable>(_ type: T.Type, get name: String) throws -> T {
        try roundTrip(type, from: get(name), label: name)
    }

    /// Decodes `data` as `T`, re-encodes it, and requires the result to
    /// match the original key for key (nulls aside). A field the server
    /// sends that the model does not carry fails here.
    static func roundTrip<T: Codable>(_ type: T.Type, from data: Data, label: String) throws -> T {
        let value = try JSONDecoder().decode(T.self, from: data)
        let original = try JSON(data: data).strippingNulls
        let reencoded = try JSON(encoding: value).strippingNulls
        if let diff = JSON.firstDifference(original, reencoded) {
            Issue.record("\(label): \(T.self) does not round-trip the recorded JSON: \(diff)")
        }
        return value
    }
}

/// One recorded request + response pair.
struct Exchange: Decodable, Sendable {
    struct Request: Decodable, Sendable {
        var method: String
        var path: String
        var body: JSON?
        var headers: [String: String]?

        /// A numeric path segment, e.g. segment 2 of /api/tasks/21/unplace.
        func id(_ segment: Int = 2) throws -> Int {
            let parts = path.split(separator: "?")[0].split(separator: "/")
            return try #require(Int(parts[segment]))
        }

        func string(_ key: String) throws -> String {
            try #require(body?[key]?.string, "request body has no string '\(key)'")
        }

        func optionalString(_ key: String) -> String? { body?[key]?.string }

        func int(_ key: String) throws -> Int {
            try #require(body?[key]?.int, "request body has no number '\(key)'")
        }

        func optionalInt(_ key: String) -> Int? { body?[key]?.int }

        func ref(_ key: String) throws -> EnvelopeRef? {
            guard let value = body?[key] else { return nil }
            return EnvelopeRef(
                type: EnvelopeType(rawValue: try #require(value["type"]?.string)),
                id: try #require(value["id"]?.string)
            )
        }

        var envelopeType: EnvelopeType {
            get throws { EnvelopeType(rawValue: try string("envelope_type")) }
        }
    }

    struct Response: Decodable, Sendable {
        var status: Int
        var body: JSON
    }

    var name: String
    var request: Request
    var response: Response
}
