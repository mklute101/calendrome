// Request bodies of src/gui/app/api.ts where `null` is a value, not an
// omission: the server checks `'until' in body` and `minutes !== null`.

import Foundation

/// POST /api/tasks/:id/snooze. `until: nil` clears the snooze and is sent as an explicit `null`.
public struct SnoozeTaskBody: Codable, Sendable, Hashable {
    public var until: String?

    public init(until: String?) {
        self.until = until
    }

    enum CodingKeys: String, CodingKey {
        case until
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        until = try container.decodeIfPresent(String.self, forKey: .until)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(until, forKey: .until)
    }
}

/// POST /api/assign. `minutes: nil` snoozes the envelope for the week and is sent as an explicit `null`.
public struct AssignEnvelopeBody: Codable, Sendable, Hashable {
    public var envelopeType: EnvelopeType
    public var envelopeID: String
    public var week: String
    public var minutes: Int?
    public var note: String?

    public init(envelopeType: EnvelopeType, envelopeID: String, week: String, minutes: Int?, note: String? = nil) {
        self.envelopeType = envelopeType
        self.envelopeID = envelopeID
        self.week = week
        self.minutes = minutes
        self.note = note
    }

    enum CodingKeys: String, CodingKey {
        case envelopeType = "envelope_type"
        case envelopeID = "envelope_id"
        case week
        case minutes
        case note
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        envelopeType = try container.decode(EnvelopeType.self, forKey: .envelopeType)
        envelopeID = try container.decode(String.self, forKey: .envelopeID)
        week = try container.decode(String.self, forKey: .week)
        minutes = try container.decodeIfPresent(Int.self, forKey: .minutes)
        note = try container.decodeIfPresent(String.self, forKey: .note)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(envelopeType, forKey: .envelopeType)
        try container.encode(envelopeID, forKey: .envelopeID)
        try container.encode(week, forKey: .week)
        try container.encode(minutes, forKey: .minutes)
        try container.encodeIfPresent(note, forKey: .note)
    }
}
