// The server's minute counts are integers by convention, not by schema:
// `confirm_placement` stores whatever `actual_minutes` it is handed
// (src/time-entry.ts `confirmTimeEntry`), and SQLite keeps 37.5 as a REAL.
// From there `duration_minutes` in src/gui/week-data.ts and the totals in
// src/wrapped.ts go fractional. One such row must not fail a whole payload.

import Foundation

/// An `Int` that also decodes from a fractional JSON number, rounding half
/// away from zero (37.5 -> 38), as SQLite's ROUND does for derived spans.
struct LenientInt: Decodable {
    var value: Int

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let exact = try? container.decode(Int.self) {
            value = exact
            return
        }
        let number = try container.decode(Double.self)
        guard number.isFinite, abs(number) < 9.0e15 else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "number \(number) does not fit in Int")
        }
        value = Int(number.rounded(.toNearestOrAwayFromZero))
    }
}

// Shadows the standard library's keyed `Int` decoding for this module only,
// so every synthesized `init(from:)` in CalendromeKit takes the lenient
// path with no per-model code. Whole numbers decode exactly as before.
extension KeyedDecodingContainer {
    func decode(_ type: Int.Type, forKey key: Key) throws -> Int {
        try decode(LenientInt.self, forKey: key).value
    }

    func decodeIfPresent(_ type: Int.Type, forKey key: Key) throws -> Int? {
        try decodeIfPresent(LenientInt.self, forKey: key)?.value
    }
}
