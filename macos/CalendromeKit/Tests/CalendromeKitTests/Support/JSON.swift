// Test-only untyped JSON, for comparing what the client sends and keeps
// against the recorded fixtures.

import Foundation

indirect enum JSON: Codable, Sendable, Equatable, CustomStringConvertible {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let v = try? c.decode(Bool.self) {
            self = .bool(v)
        } else if let v = try? c.decode(Double.self) {
            self = .number(v)
        } else if let v = try? c.decode(String.self) {
            self = .string(v)
        } else if let v = try? c.decode([JSON].self) {
            self = .array(v)
        } else {
            self = .object(try c.decode([String: JSON].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v):
            if v.rounded() == v, abs(v) < 1e15 { try c.encode(Int(v)) } else { try c.encode(v) }
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    init(data: Data) throws {
        self = try JSONDecoder().decode(JSON.self, from: data)
    }

    init<T: Encodable>(encoding value: T) throws {
        try self.init(data: JSONEncoder().encode(value))
    }

    var data: Data {
        get throws { try JSONEncoder().encode(self) }
    }

    /// Drops object keys whose value is null, recursively: the models
    /// decode null and absent alike and re-encode both as absent.
    var strippingNulls: JSON {
        switch self {
        case .array(let items): .array(items.map(\.strippingNulls))
        case .object(let dict): .object(dict.compactMapValues { $0 == .null ? nil : $0.strippingNulls })
        default: self
        }
    }

    subscript(key: String) -> JSON? {
        if case .object(let dict) = self { return dict[key] }
        return nil
    }

    var string: String? {
        if case .string(let v) = self { return v }
        return nil
    }

    var int: Int? {
        if case .number(let v) = self { return Int(v) }
        return nil
    }

    var strings: [String]? {
        if case .array(let items) = self { return items.compactMap(\.string) }
        return nil
    }

    var description: String {
        (try? String(decoding: JSONEncoder().encode(self), as: UTF8.self)) ?? "<json>"
    }

    /// First difference between two documents, as a key path. nil when equal.
    static func firstDifference(_ a: JSON, _ b: JSON, path: String = "$") -> String? {
        switch (a, b) {
        case (.object(let x), .object(let y)):
            for key in Set(x.keys).union(y.keys).sorted() {
                guard let l = x[key] else { return "\(path).\(key): missing on the left" }
                guard let r = y[key] else { return "\(path).\(key): missing on the right" }
                if let diff = firstDifference(l, r, path: "\(path).\(key)") { return diff }
            }
            return nil
        case (.array(let x), .array(let y)):
            if x.count != y.count { return "\(path): \(x.count) vs \(y.count) items" }
            for (i, (l, r)) in zip(x, y).enumerated() {
                if let diff = firstDifference(l, r, path: "\(path)[\(i)]") { return diff }
            }
            return nil
        default:
            return a == b ? nil : "\(path): \(a) vs \(b)"
        }
    }
}
