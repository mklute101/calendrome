// Replaces components/PlacePicker.tsx. STUB: the panels agent replaces
// this file. The scaffold draws it at `picker.windowPoint` while
// `PlacePickerPresentation.isOpen`; a pick goes through `context.pick`.

import SwiftUI
import CalendromeKit

public struct PlacePickerView: View {
    @Environment(AppContext.self) private var context
    @Environment(PlacePickerPresentation.self) private var picker

    public init() {}

    public var body: some View {
        FeaturePlaceholder("PlacePickerView", owner: "Panels/") {
            if let anchor = picker.anchor {
                Text("\(anchor.dayLabel) \(anchor.timeLabel)").textStyle(TextStyles.pickerHead)
            }
            Button("Close") { picker.close() }
                .accessibilityIdentifier("picker.close")
        }
        .frame(width: DesignTokens.Geometry.pickerWidth, height: 120)
        .accessibilityIdentifier("placePicker")
    }
}
