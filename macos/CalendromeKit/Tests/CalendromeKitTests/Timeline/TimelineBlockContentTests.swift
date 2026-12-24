// Ports tests/gui-block-content.test.ts (#159): content is budgeted from
// block height; nothing clips mid-line.

import CoreGraphics
import Foundation
import Testing
@testable import CalendromeKit

@Suite("Timeline block content (#159)")
struct TimelineBlockContentTests {
    let short = "Standup"
    let long = "Braze integration debugging session"

    private func content(_ h: CGFloat, _ title: String) -> TimelineBlockContent {
        TimelineBlockContent(height: h, title: title)
    }

    @Test("a 15-min block shows exactly one ellipsized title line")
    func fifteenMinutes() {
        let c = content(max(20, TimelineGeometry.durationToPx(15)), long)
        #expect(c == TimelineBlockContent(lines: 1, titleLines: 1, meta: false, chip: false))
    }

    @Test("a 30-min block: short title gets title + meta, long title gets a 2-line title")
    func thirtyMinutes() {
        let h = TimelineGeometry.durationToPx(30) // 30px -> 1 line at 14px after 6px padding
        #expect(content(h, short).meta == false)
        let h2: CGFloat = 2 * 14 + 6
        #expect(content(h2, short) == TimelineBlockContent(lines: 2, titleLines: 1, meta: true, chip: false))
        #expect(content(h2, long) == TimelineBlockContent(lines: 2, titleLines: 2, meta: false, chip: false))
    }

    @Test("a 1h block: short title shows title + meta; a long title clamps to 2 lines with meta")
    func oneHour() {
        let h = TimelineGeometry.durationToPx(60) // 60px -> 3 lines
        #expect(content(h, short) == TimelineBlockContent(lines: 3, titleLines: 1, meta: true, chip: false))
        #expect(content(h, long) == TimelineBlockContent(lines: 3, titleLines: 2, meta: true, chip: false))
    }

    @Test("adornments only once four lines fit")
    func chip() {
        #expect(content(TimelineGeometry.durationToPx(60), short).chip == false)
        #expect(content(TimelineGeometry.durationToPx(75), short).chip == true)
    }

    @Test("never reports fewer than one line")
    func atLeastOneLine() {
        #expect(content(0, short).lines == 1)
    }

    @Test("matches JS for every height 0...129")
    func matchesJS() throws {
        let rows = try Golden.rows("UTC", "blockContent")
        for (h, pair) in rows.enumerated() {
            for (title, any) in zip([short, long], pair) {
                let want = try #require(any as? [String: Any])
                let got = content(CGFloat(h), title)
                #expect(got.lines == Golden.int(want["lines"]!), "h=\(h)")
                #expect(got.titleLines == Golden.int(want["titleLines"]!), "h=\(h)")
                #expect(got.meta == (want["meta"] as? Bool), "h=\(h)")
                #expect(got.chip == (want["chip"] as? Bool), "h=\(h)")
            }
        }
    }

    @Test("the pixel constants are the stylesheet's")
    func constants() {
        #expect(TimelineBlockContent.padV == TimelineMetrics.blockPadding.top + TimelineMetrics.blockPadding.bottom)
        #expect(TimelineBlockContent.lineHeight == TimelineMetrics.blockLineHeight)
        #expect(TimelineBlockContent.longTitle == 22)
    }
}
