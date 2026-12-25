// Replaces components/Toasts.tsx (the view half; the queue is Kit's).

import SwiftUI
import CalendromeKit

public struct ToastOverlay: View {
    @Environment(ToastCenter.self) private var toasts
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme

    public init() {}

    public var body: some View {
        VStack(alignment: .trailing, spacing: DesignTokens.Spacing.toastGap) {
            ForEach(toasts.toasts) { toast in
                row(toast)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(16)
        .animation(.snappy(duration: 0.2), value: toasts.toasts.map(\.id))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("toasts")
    }

    private func row(_ toast: ToastItem) -> some View {
        HStack(spacing: 10) {
            Text(toast.message)
                .textStyle(TextStyles.toast)
                .fixedSize(horizontal: false, vertical: true)
            if toast.hasUndo {
                Button(Copy.Toast.undo) {
                    Task { await store.undo(toast: toast.id) }
                }
                .buttonStyle(.plain)
                .textStyle(TextStyles.toastUndo)
                .accessibilityIdentifier("toast.undo.\(toast.id)")
            }
            ForEach(toast.actions) { action in
                Button(action.title) { toasts.perform(action.id, on: toast.id) }
                    .buttonStyle(.plain)
                    .textStyle(TextStyles.toastUndo)
                    .accessibilityIdentifier("toast.action.\(toast.id).\(action.id)")
            }
            Button {
                toasts.dismiss(toast.id)
            } label: {
                Text(Copy.Toast.dismissGlyph).textStyle(TextStyles.toastClose)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Copy.Toast.dismissLabel)
            .accessibilityIdentifier("toast.dismiss.\(toast.id)")
        }
        .padding(EdgeInsets(DesignTokens.Spacing.toastPadding))
        .padding(.leading, 3)
        .frame(maxWidth: DesignTokens.Geometry.toastMaxWidth, alignment: .leading)
        .fixedSize(horizontal: true, vertical: false)
        .background(theme.color(.surface))
        .overlay(alignment: .leading) {
            theme.color(toast.kind.stripe).frame(width: 3)
        }
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.radiusLarge))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.radiusLarge)
                .strokeBorder(theme.color(.border), lineWidth: 1)
        )
        .themeShadow(theme.shadowPop)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(toast.message)
    }
}
