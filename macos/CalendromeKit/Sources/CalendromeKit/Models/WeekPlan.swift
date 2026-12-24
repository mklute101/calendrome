// Mirrors src/gui/app/types.ts (week plan), src/week-plan.ts and
// WeekPlanPayload in src/gui/mutations.ts.

import Foundation

public enum WeekMode: OpenEnum {
    case light
    case perfect
    case normal
    case ambitious
    case unknown(String)

    public static let allKnown: [WeekMode] = [.light, .perfect, .normal, .ambitious]

    public var rawValue: String {
        switch self {
        case .light: "light"
        case .perfect: "perfect"
        case .normal: "normal"
        case .ambitious: "ambitious"
        case .unknown(let raw): raw
        }
    }
}

public enum KeptStatus: OpenEnum {
    case kept
    case missed
    case over
    case snoozed
    case noTarget
    case inactive
    case noRecord
    case unknown(String)

    public static let allKnown: [KeptStatus] = [.kept, .missed, .over, .snoozed, .noTarget, .inactive, .noRecord]

    public var rawValue: String {
        switch self {
        case .kept: "kept"
        case .missed: "missed"
        case .over: "over"
        case .snoozed: "snoozed"
        case .noTarget: "no_target"
        case .inactive: "inactive"
        case .noRecord: "no_record"
        case .unknown(let raw): raw
        }
    }
}

public struct KeptEnvelopeSummary: Codable, Sendable, Hashable {
    public var envelopeType: EnvelopeType
    public var envelopeID: String
    public var title: String
    public var direction: TargetDirection
    public var intendedMinutes: Int?
    /// The first lock's intent, when the plan was revised afterwards.
    public var originalMinutes: Int?
    public var didMinutes: Int?
    public var status: KeptStatus
    public var line: String

    public init(
        envelopeType: EnvelopeType,
        envelopeID: String,
        title: String,
        direction: TargetDirection,
        intendedMinutes: Int? = nil,
        originalMinutes: Int? = nil,
        didMinutes: Int? = nil,
        status: KeptStatus,
        line: String
    ) {
        self.envelopeType = envelopeType
        self.envelopeID = envelopeID
        self.title = title
        self.direction = direction
        self.intendedMinutes = intendedMinutes
        self.originalMinutes = originalMinutes
        self.didMinutes = didMinutes
        self.status = status
        self.line = line
    }

    enum CodingKeys: String, CodingKey {
        case envelopeType = "envelope_type"
        case envelopeID = "envelope_id"
        case title
        case direction
        case intendedMinutes = "intended_minutes"
        case originalMinutes = "original_minutes"
        case didMinutes = "did_minutes"
        case status
        case line
    }
}

public struct WeekSummary: Codable, Sendable, Hashable {
    public var weekStart: String
    public var mode: WeekMode
    public var locked: Bool
    public var revisions: Int
    public var inProgress: Bool
    /// nil when no envelope had a target to keep.
    public var kept: Bool?
    public var counted: Int
    public var keptCount: Int
    public var envelopes: [KeptEnvelopeSummary]
    public var line: String

    public init(
        weekStart: String,
        mode: WeekMode,
        locked: Bool,
        revisions: Int,
        inProgress: Bool,
        kept: Bool? = nil,
        counted: Int,
        keptCount: Int,
        envelopes: [KeptEnvelopeSummary],
        line: String
    ) {
        self.weekStart = weekStart
        self.mode = mode
        self.locked = locked
        self.revisions = revisions
        self.inProgress = inProgress
        self.kept = kept
        self.counted = counted
        self.keptCount = keptCount
        self.envelopes = envelopes
        self.line = line
    }

    enum CodingKeys: String, CodingKey {
        case weekStart = "week_start"
        case mode
        case locked
        case revisions
        case inProgress = "in_progress"
        case kept
        case counted
        case keptCount = "kept_count"
        case envelopes
        case line
    }
}

/// GET /api/week-plan.
public struct WeekPlanPayload: Codable, Sendable, Hashable {
    public var week: String
    public var mode: WeekMode
    public var factor: Double
    /// Configured factor per mode, keyed by the mode's raw value; see `factor(for:)`.
    public var factors: [String: Double]
    public var lockedAt: String?
    public var revisions: Int
    /// The week is over in every category: mode switch and snooze refuse.
    public var finished: Bool
    public var summary: WeekSummary

    public init(
        week: String,
        mode: WeekMode,
        factor: Double,
        factors: [String: Double],
        lockedAt: String? = nil,
        revisions: Int,
        finished: Bool,
        summary: WeekSummary
    ) {
        self.week = week
        self.mode = mode
        self.factor = factor
        self.factors = factors
        self.lockedAt = lockedAt
        self.revisions = revisions
        self.finished = finished
        self.summary = summary
    }

    enum CodingKeys: String, CodingKey {
        case week
        case mode
        case factor
        case factors
        case lockedAt = "locked_at"
        case revisions
        case finished
        case summary
    }

    public var lockedAtDate: Date? { CanonicalUTC.date(from: lockedAt) }
}

/// A ceiling a mode would scale; nothing is written until it is confirmed.
public struct ModeCeiling: Codable, Sendable, Hashable {
    public var envelopeType: EnvelopeType
    public var envelopeID: String
    public var title: String
    public var standingMinutes: Int
    public var minutes: Int
    public var billable: Bool

    public init(
        envelopeType: EnvelopeType,
        envelopeID: String,
        title: String,
        standingMinutes: Int,
        minutes: Int,
        billable: Bool
    ) {
        self.envelopeType = envelopeType
        self.envelopeID = envelopeID
        self.title = title
        self.standingMinutes = standingMinutes
        self.minutes = minutes
        self.billable = billable
    }

    enum CodingKeys: String, CodingKey {
        case envelopeType = "envelope_type"
        case envelopeID = "envelope_id"
        case title
        case standingMinutes = "standing_minutes"
        case minutes
        case billable
    }
}

public struct ModeChange: Codable, Sendable, Hashable {
    public var envelopeType: EnvelopeType
    public var envelopeID: String
    public var title: String
    public var minutes: Int
    /// Server extra.
    public var standingMinutes: Int?

    public init(
        envelopeType: EnvelopeType,
        envelopeID: String,
        title: String,
        minutes: Int,
        standingMinutes: Int? = nil
    ) {
        self.envelopeType = envelopeType
        self.envelopeID = envelopeID
        self.title = title
        self.minutes = minutes
        self.standingMinutes = standingMinutes
    }

    enum CodingKeys: String, CodingKey {
        case envelopeType = "envelope_type"
        case envelopeID = "envelope_id"
        case title
        case minutes
        case standingMinutes = "standing_minutes"
    }
}

/// An envelope named in a mode result. The SPA types only name `title`; the server sends the key too.
public struct EnvelopeTitle: Codable, Sendable, Hashable {
    public var title: String
    /// Server extra.
    public var envelopeType: EnvelopeType?
    /// Server extra.
    public var envelopeID: String?

    public init(title: String, envelopeType: EnvelopeType? = nil, envelopeID: String? = nil) {
        self.title = title
        self.envelopeType = envelopeType
        self.envelopeID = envelopeID
    }

    enum CodingKeys: String, CodingKey {
        case title
        case envelopeType = "envelope_type"
        case envelopeID = "envelope_id"
    }
}

public struct KeptManualEnvelope: Codable, Sendable, Hashable {
    public var title: String
    public var minutes: Int?
    /// Server extra.
    public var envelopeType: EnvelopeType?
    /// Server extra.
    public var envelopeID: String?

    public init(
        title: String,
        minutes: Int? = nil,
        envelopeType: EnvelopeType? = nil,
        envelopeID: String? = nil
    ) {
        self.title = title
        self.minutes = minutes
        self.envelopeType = envelopeType
        self.envelopeID = envelopeID
    }

    enum CodingKeys: String, CodingKey {
        case title
        case minutes
        case envelopeType = "envelope_type"
        case envelopeID = "envelope_id"
    }
}

/// A PLANNED habit instance beyond a reduced target.
public struct SurplusInstance: Codable, Sendable, Hashable {
    public var habitID: Int
    public var instanceID: Int
    public var scheduledStart: String
    public var skipped: Bool

    public init(
        habitID: Int,
        instanceID: Int,
        scheduledStart: String,
        skipped: Bool
    ) {
        self.habitID = habitID
        self.instanceID = instanceID
        self.scheduledStart = scheduledStart
        self.skipped = skipped
    }

    enum CodingKeys: String, CodingKey {
        case habitID = "habit_id"
        case instanceID = "instance_id"
        case scheduledStart = "scheduled_start"
        case skipped
    }

    public var scheduledStartDate: Date? { CanonicalUTC.date(from: scheduledStart) }
}

/// POST /api/week-mode (ApplyWeekModeResult).
public struct WeekModeResult: Codable, Sendable, Hashable {
    public var weekStart: String
    public var mode: WeekMode
    public var factor: Double
    public var changed: [ModeChange]
    /// Mode rows removed because the target is back to standing.
    public var restored: [EnvelopeTitle]
    public var needsConfirmation: [ModeCeiling]
    public var keptManual: [KeptManualEnvelope]
    public var keptSnoozed: [EnvelopeTitle]
    public var relocked: Bool
    /// Server extra.
    public var skippedNoTarget: [EnvelopeTitle]?
    /// Server extra.
    public var surplusInstances: [SurplusInstance]?

    public init(
        weekStart: String,
        mode: WeekMode,
        factor: Double,
        changed: [ModeChange],
        restored: [EnvelopeTitle],
        needsConfirmation: [ModeCeiling],
        keptManual: [KeptManualEnvelope],
        keptSnoozed: [EnvelopeTitle],
        relocked: Bool,
        skippedNoTarget: [EnvelopeTitle]? = nil,
        surplusInstances: [SurplusInstance]? = nil
    ) {
        self.weekStart = weekStart
        self.mode = mode
        self.factor = factor
        self.changed = changed
        self.restored = restored
        self.needsConfirmation = needsConfirmation
        self.keptManual = keptManual
        self.keptSnoozed = keptSnoozed
        self.relocked = relocked
        self.skippedNoTarget = skippedNoTarget
        self.surplusInstances = surplusInstances
    }

    enum CodingKeys: String, CodingKey {
        case weekStart = "week_start"
        case mode
        case factor
        case changed
        case restored
        case needsConfirmation = "needs_confirmation"
        case keptManual = "kept_manual"
        case keptSnoozed = "kept_snoozed"
        case relocked
        case skippedNoTarget = "skipped_no_target"
        case surplusInstances = "surplus_instances"
    }
}

/// The week plan header row (src/week-plan.ts WeekPlan).
public struct WeekPlan: Codable, Sendable, Hashable {
    public var weekStart: String
    public var mode: WeekMode
    public var factor: Double
    public var note: String?
    public var lockedAt: String?
    public var relockedAt: String?
    public var revisions: Int
    public var updatedAt: String

    public init(
        weekStart: String,
        mode: WeekMode,
        factor: Double,
        note: String? = nil,
        lockedAt: String? = nil,
        relockedAt: String? = nil,
        revisions: Int,
        updatedAt: String
    ) {
        self.weekStart = weekStart
        self.mode = mode
        self.factor = factor
        self.note = note
        self.lockedAt = lockedAt
        self.relockedAt = relockedAt
        self.revisions = revisions
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case weekStart = "week_start"
        case mode
        case factor
        case note
        case lockedAt = "locked_at"
        case relockedAt = "relocked_at"
        case revisions
        case updatedAt = "updated_at"
    }

    public var lockedAtDate: Date? { CanonicalUTC.date(from: lockedAt) }
    public var relockedAtDate: Date? { CanonicalUTC.date(from: relockedAt) }
    public var updatedAtDate: Date? { CanonicalUTC.date(from: updatedAt) }
}

/// One envelope's locked intent (src/week-plan.ts WeekIntent).
public struct WeekIntent: Codable, Sendable, Hashable {
    public var weekStart: String
    public var envelopeType: EnvelopeType
    public var envelopeID: String
    public var title: String
    public var direction: TargetDirection
    public var originalMinutes: Int?
    public var intendedMinutes: Int?
    /// SQLite 0/1.
    public var snoozed: Int

    public init(
        weekStart: String,
        envelopeType: EnvelopeType,
        envelopeID: String,
        title: String,
        direction: TargetDirection,
        originalMinutes: Int? = nil,
        intendedMinutes: Int? = nil,
        snoozed: Int
    ) {
        self.weekStart = weekStart
        self.envelopeType = envelopeType
        self.envelopeID = envelopeID
        self.title = title
        self.direction = direction
        self.originalMinutes = originalMinutes
        self.intendedMinutes = intendedMinutes
        self.snoozed = snoozed
    }

    enum CodingKeys: String, CodingKey {
        case weekStart = "week_start"
        case envelopeType = "envelope_type"
        case envelopeID = "envelope_id"
        case title
        case direction
        case originalMinutes = "original_minutes"
        case intendedMinutes = "intended_minutes"
        case snoozed
    }
}

/// POST /api/week-lock (LockResult). The SPA types only name `already_locked`.
public struct WeekLockResult: Codable, Sendable, Hashable {
    public var alreadyLocked: Bool
    /// Server extra.
    public var plan: WeekPlan?
    /// Server extra.
    public var intents: [WeekIntent]?

    public init(alreadyLocked: Bool, plan: WeekPlan? = nil, intents: [WeekIntent]? = nil) {
        self.alreadyLocked = alreadyLocked
        self.plan = plan
        self.intents = intents
    }

    enum CodingKeys: String, CodingKey {
        case alreadyLocked = "already_locked"
        case plan
        case intents
    }
}

/// POST /api/envelope-snooze (SnoozeResult). The SPA types only name `cascades_to`.
public struct SnoozeEnvelopeResult: Codable, Sendable, Hashable {
    /// Activities snoozed along with a floor umbrella.
    public var cascadesTo: [EnvelopeTitle]
    /// Server extra.
    public var weekStart: String?
    /// Server extra.
    public var envelopeType: EnvelopeType?
    /// Server extra.
    public var envelopeID: String?
    /// Server extra.
    public var surplusInstances: [SurplusInstance]?
    /// Server extra.
    public var relocked: Bool?

    public init(
        cascadesTo: [EnvelopeTitle],
        weekStart: String? = nil,
        envelopeType: EnvelopeType? = nil,
        envelopeID: String? = nil,
        surplusInstances: [SurplusInstance]? = nil,
        relocked: Bool? = nil
    ) {
        self.cascadesTo = cascadesTo
        self.weekStart = weekStart
        self.envelopeType = envelopeType
        self.envelopeID = envelopeID
        self.surplusInstances = surplusInstances
        self.relocked = relocked
    }

    enum CodingKeys: String, CodingKey {
        case cascadesTo = "cascades_to"
        case weekStart = "week_start"
        case envelopeType = "envelope_type"
        case envelopeID = "envelope_id"
        case surplusInstances = "surplus_instances"
        case relocked
    }
}

/// POST /api/envelope-unsnooze.
public struct UnsnoozeEnvelopeResult: Codable, Sendable, Hashable {
    public var cleared: Bool
    public var restoredMinutes: Int?
    /// Server extra.
    public var relocked: Bool?

    public init(cleared: Bool, restoredMinutes: Int? = nil, relocked: Bool? = nil) {
        self.cleared = cleared
        self.restoredMinutes = restoredMinutes
        self.relocked = relocked
    }

    enum CodingKeys: String, CodingKey {
        case cleared
        case restoredMinutes = "restored_minutes"
        case relocked
    }
}
