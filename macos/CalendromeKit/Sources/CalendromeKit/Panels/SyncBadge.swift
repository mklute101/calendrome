// Port of src/gui/app/components/SyncBadge.tsx: calendar import staleness.
// Calendrome never fetches Google Calendar itself, so the week view shows
// when the last import happened instead of being silently trusted.

import Foundation

public struct SyncBadgeModel: Sendable, Hashable {
    public enum Tone: String, Sendable, Hashable {
        /// Recent and covering the week.
        case fresh
        /// Never synced, older than a day, or the sync did not cover this week: amber.
        case stale
        /// The last sync carried warnings: red.
        case warned

        public var color: ColorToken {
            switch self {
            case .fresh: .textMuted
            case .stale: .stUnderfunded
            case .warned: .stOverspent
            }
        }

        public var border: ColorMix? {
            switch self {
            case .fresh: nil
            case .stale: DerivedColor.syncBadgeStaleBorder
            case .warned: DerivedColor.syncBadgeWarnedBorder
            }
        }
    }

    public var tone: Tone
    public var text: String
    public var tooltip: String

    /// A sync older than this is stale.
    public static let staleAfter: TimeInterval = 24 * 60 * 60

    public init(lastSync: LastSync?, now: Date = Date()) {
        guard let lastSync else {
            tone = .stale
            text = Copy.Sync.never
            tooltip = Copy.Sync.neverTooltip
            return
        }
        // Date.parse of an unreadable stamp is NaN: never stale by age, age prints as 0m.
        let age = PanelInstant.date(from: lastSync.syncedAt).map { now.timeIntervalSince($0) }
        let stale = (age ?? 0) > Self.staleAfter || !lastSync.coversRange
        let warned = !lastSync.warnings.isEmpty
        let counts = Copy.Sync.counts(received: lastSync.received, inserted: lastSync.inserted, updated: lastSync.updated, deleted: lastSync.deleted)
        if warned {
            tooltip = Copy.Sync.warnedTooltip(lastSync.warnings, counts: counts)
        } else if lastSync.coversRange {
            tooltip = Copy.Sync.coveredTooltip(syncedAt: lastSync.syncedAt, counts: counts)
        } else {
            tooltip = Copy.Sync.notCoveredTooltip(syncedAt: lastSync.syncedAt, from: lastSync.windowFrom, to: lastSync.windowTo)
        }
        tone = warned ? .warned : (stale ? .stale : .fresh)
        text = lastSync.coversRange ? Copy.Sync.synced(Self.age(age ?? 0)) : Copy.Sync.notCovered
    }

    /// `fmtAge`: "12m", "5h", "3d".
    public static func age(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(JSNumber.round(seconds / 60)))
        if minutes < 60 { return "\(minutes)m" }
        let hours = Int(JSNumber.round(Double(minutes) / 60))
        if hours < 48 { return "\(hours)h" }
        return "\(Int(JSNumber.round(Double(hours) / 24)))d"
    }
}
