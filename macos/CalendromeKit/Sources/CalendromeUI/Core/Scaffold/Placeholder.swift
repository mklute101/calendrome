// No React source: what a feature's stub root view renders until its
// owner replaces it. Delete the use, not this file.

import SwiftUI
import CalendromeKit

/// A labelled box naming the view that belongs here and its owner.
public struct FeaturePlaceholder<Detail: View>: View {
    @Environment(\.theme) private var theme
    let name: String
    let owner: String
    let detail: Detail

    public init(_ name: String, owner: String, @ViewBuilder detail: () -> Detail = { EmptyView() }) {
        self.name = name
        self.owner = owner
        self.detail = detail()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(name).textStyle(TextStyles.panelTitle)
                Text(owner).textStyle(TextStyles.countBadge)
                Spacer(minLength: 0)
            }
            detail
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(theme.color(.surface))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.radiusLarge)
                .strokeBorder(theme.color(.border), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        )
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.radiusLarge))
        .padding(4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("placeholder.\(name)")
    }
}
