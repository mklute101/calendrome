// The TS types use closed string unions (src/gui/app/types.ts). A newer server
// may send a value this build does not know; it must decode, not throw.

import Foundation

/// A string-backed enum with an `unknown` fallback, so an unrecognised raw
/// value decodes instead of failing the whole payload. Encodes back verbatim.
public protocol OpenEnum: RawRepresentable, Codable, Hashable, Sendable, CustomStringConvertible
where RawValue == String {
    /// Every known case, in the TS union's order.
    static var allKnown: [Self] { get }
    static func unknown(_ raw: String) -> Self
}

extension OpenEnum {
    /// Never fails: an unrecognised raw value becomes `.unknown(raw)`.
    public init(rawValue: String) {
        self = Self.resolve(rawValue)
    }

    private static func resolve(_ raw: String) -> Self {
        allKnown.first { $0.rawValue == raw } ?? .unknown(raw)
    }

    public init(from decoder: any Decoder) throws {
        self = Self.resolve(try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// True when the server sent a value this build does not know.
    public var isUnknown: Bool { !Self.allKnown.contains(self) }

    public var description: String { rawValue }
}
