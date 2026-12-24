// Port of src/gui/app/lib/block-content.ts (#159): a block's content is
// budgeted from its height, never rendered and clipped mid-line.

import CoreGraphics
import Foundation

public struct TimelineBlockContent: Sendable, Hashable {
    /// 3px top + 3px bottom (styles.css `.timeline-block` padding).
    public static let padV: CGFloat = 6
    /// 14px line, 11px type (styles.css `.timeline-block` line-height).
    public static let lineHeight: CGFloat = 14
    /// Characters beyond which a title wants two lines.
    public static let longTitle = 22

    public var lines: Int
    /// 1 = one line with an ellipsis, 2 = a two-line clamp.
    public var titleLines: Int
    public var meta: Bool
    /// Adornments (the goal progress chip) are allowed.
    public var chip: Bool

    /// Under this width a block's title is one line with an ellipsis. A
    /// wrapped title in a column this narrow breaks inside a word
    /// ("Saturda / y farm..."); the SPA's title never wraps mid-word.
    public static let narrowWidth: CGFloat = 80

    /// The title's line limit in a block `width` wide.
    public func titleLines(forWidth width: CGFloat) -> Int {
        width < Self.narrowWidth ? 1 : titleLines
    }

    public init(lines: Int, titleLines: Int, meta: Bool, chip: Bool) {
        self.lines = lines
        self.titleLines = titleLines
        self.meta = meta
        self.chip = chip
    }

    ///   1 line   title only
    ///   2 lines  short title -> title + meta; long title -> 2-line title
    ///   3+ lines 1-2 line title + meta
    ///   4+ lines adornments allowed
    /// Title length is counted as JS does: UTF-16 code units.
    public init(
        height: CGFloat,
        title: String,
        padV: CGFloat = TimelineBlockContent.padV,
        lineHeight: CGFloat = TimelineBlockContent.lineHeight
    ) {
        let lines = max(1, Int(((height - padV) / lineHeight).rounded(.down)))
        let long = title.utf16.count > Self.longTitle
        if lines <= 1 {
            self.init(lines: lines, titleLines: 1, meta: false, chip: false)
        } else if lines == 2 {
            self.init(lines: lines, titleLines: long ? 2 : 1, meta: !long, chip: false)
        } else {
            self.init(lines: lines, titleLines: long ? 2 : 1, meta: true, chip: lines >= 4)
        }
    }
}
