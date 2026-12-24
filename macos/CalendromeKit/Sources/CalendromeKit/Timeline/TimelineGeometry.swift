// Port of src/gui/app/lib/geometry.ts: the px <-> time math shared by
// rendering and the drag system. Rounding matches JS `Math.round`.

import CoreGraphics
import Foundation

public enum TimelineGeometry {
    /// 7 AM: the first visible hour.
    public static let hourStart = 7
    /// 10 PM: the end of the last visible hour.
    public static let hourEnd = 22
    public static let hourCount = hourEnd - hourStart
    /// Mirrors `--hour-height` in theme.css.
    public static let hourPx = CGFloat(DesignTokens.Geometry.hourHeight)
    public static let timelineHeight: CGFloat = CGFloat(hourCount) * hourPx
    public static let snapMinutes = 15

    /// JS `Math.round`: halves round toward positive infinity.
    static func jsRound(_ x: Double) -> Double { (x + 0.5).rounded(.down) }

    /// Local wall-clock time of a timestamp -> px from the top of the
    /// timeline body. Nil for a timestamp JS would call Invalid Date.
    public static func timeToOffset(_ iso: String, zone: ViewerZone) -> CGFloat? {
        zone.date(iso).map { timeToOffset($0, zone: zone) }
    }

    public static func timeToOffset(_ date: Date, zone: ViewerZone) -> CGFloat {
        CGFloat(zone.hoursOfDay(date) - Double(hourStart)) * hourPx
    }

    public static func durationToPx(_ minutes: Double) -> CGFloat {
        CGFloat(minutes / 60) * hourPx
    }

    public static func durationToPx(_ minutes: Int) -> CGFloat {
        durationToPx(Double(minutes))
    }

    /// Minutes since local midnight -> px from the top of the body.
    public static func minutesToOffset(_ minutes: Int) -> CGFloat {
        CGFloat(minutes - hourStart * 60) * (hourPx / 60)
    }

    /// Inverse of `timeToOffset`: px from the top -> minutes since local
    /// midnight, snapped to 15 and clamped to the visible day.
    public static func offsetToMinutes(_ y: CGFloat) -> Int {
        let raw = Double(hourStart * 60) + Double(y / hourPx) * 60
        let snapped = Int(jsRound(raw / Double(snapMinutes))) * snapMinutes
        return max(hourStart * 60, min(hourEnd * 60, snapped))
    }

    public static func pxToMinutes(_ px: CGFloat) -> Double {
        Double(px / hourPx) * 60
    }

    /// The resize rule in useTimelineDrag.ts: the pointer's distance below
    /// the block's start, snapped to 15, never under 15 minutes.
    public static func resizeDuration(pointerY y: CGFloat, startMinutes: Int) -> Int {
        let rawDur = pxToMinutes(y) - Double(startMinutes - hourStart * 60)
        return max(snapMinutes, Int(jsRound(rawDur / Double(snapMinutes))) * snapMinutes)
    }

    /// WeekTimeline.tsx `inRange`: a block renders only when its top is
    /// inside the visible hours. Earlier and later blocks are not drawn.
    public static func inRange(_ top: CGFloat) -> Bool {
        top >= 0 && top < timelineHeight
    }
}
