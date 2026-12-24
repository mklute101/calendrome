// No React source: the words of what only the native app has. Kept apart
// from the verbatim files, which a test holds to the SPA's sources.

import Foundation

extension Copy {
    /// Wrapped's autoplay and share panel.
    public enum WrappedNative {
        public static let play = "Play"
        public static let pause = "Pause"
        public static let playTooltip = "Advance through the cards automatically"
        public static let share = "Share"
        public static let shareTooltip = "Share this card as an image with the numbers blurred"
        public static let shareHeading = "Share this card"
        public static let shareNote = "A 1080 x 1920 PNG. Every number is blurred."
        public static let copyImage = "Copy Image"
        public static let saveImage = "Save as PNG…"
        public static let shareMore = "Share…"
        public static let shareDone = "Done"
        public static let copied = "Copied the card image"
        public static func saved(_ filename: String) -> String { "Saved \(filename)" }
        public static let renderFailed = "Could not render the card image."
        public static func yearLabel(_ year: Int) -> String { String(year) }
    }
}
