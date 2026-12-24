// Replaces components/PlacePicker.tsx: the empty-slot placement picker.
// The scaffold draws it at `picker.windowPoint`; this view clamps itself
// on screen, filters as you type, moves a highlight with the arrows and
// places the highlighted row on Return. A pick goes through `context.pick`.

import SwiftUI
import CalendromeKit

public struct PlacePickerView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(PlacePickerPresentation.self) private var picker
    @Environment(\.theme) private var theme
    @FocusState private var searchFocused: Bool
    /// The detail column the scaffold offsets us in.
    @State private var container: CGSize = .zero

    public init() {}

    public var body: some View {
        let state = PanelsState.of(context)
        if let model = state.pickerModel() {
            let point = picker.windowPoint
            let place = PlacePickerModel.origin(
                anchor: (Double(point.x), Double(point.y)),
                window: (Double(container.width), Double(container.height))
            )
            let clamped = container != .zero
            card(model, state)
                .frame(width: place.width)
                .frame(maxHeight: clamped ? place.maxHeight : 420, alignment: .top)
                .fixedSize(horizontal: false, vertical: true)
                // The backdrop: a click anywhere else closes (`.place-picker-backdrop`).
                .background(alignment: .topLeading) {
                    if clamped {
                        Color.clear
                            .frame(width: container.width, height: container.height)
                            .contentShape(Rectangle())
                            .onTapGesture { picker.close() }
                            .offset(x: -place.x, y: -place.y)
                            .accessibilityHidden(true)
                    }
                }
                // Stay on screen when the click was near an edge.
                .offset(x: clamped ? place.x - point.x : 0, y: clamped ? place.y - point.y : 0)
                .onGeometryChange(for: CGSize.self) { proxy in
                    proxy.bounds(of: PlacementDragCoordinator.coordinateSpace)?.size ?? .zero
                } action: { container = $0 }
                .onAppear {
                    state.resetPicker()
                    searchFocused = true
                    store.beginEditing()
                }
                .onDisappear { store.endEditing() }
                .onChange(of: picker.anchor) { state.resetPicker() }
                .onChange(of: model.rows.map(\.key)) { state.reportHighlight() }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Copy.Picker.dialogLabel)
                .accessibilityAddTraits(.isModal)
                .accessibilityIdentifier("placePicker")
        }
    }

    private func card(_ model: PlacePickerModel, _ state: PanelsState) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(model.heading).textStyle(TextStyles.pickerHead)
                Spacer(minLength: 0)
                Button { picker.close() } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.color(.textMuted))
                    .help(Copy.Native.pickerClose)
                    .accessibilityLabel(Copy.Native.pickerClose)
                    .accessibilityIdentifier("picker.close")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            theme.color(.border).frame(height: 1)
            search(model, state)
            list(model, state)
            theme.color(.borderSoft).frame(height: 1)
            Text(Copy.Native.pickerHint)
                .textStyle(TextStyles.railNote)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .accessibilityHidden(true)
        }
        .background(theme.color(.surface))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.radiusLarge))
        .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.radiusLarge).strokeBorder(theme.color(.border), lineWidth: 1))
        .themeShadow(theme.shadowPop)
    }

    private func search(_ model: PlacePickerModel, _ state: PanelsState) -> some View {
        TextField(Copy.Picker.searchPlaceholder, text: Binding(get: { model.query }, set: { state.setPickerQuery($0) }))
            .textFieldStyle(.plain)
            .font(theme.font(TextStyles.field))
            .foregroundStyle(theme.color(.text))
            .focused($searchFocused)
            .onSubmit { state.pickerKey(.enter) }
            .onExitCommand { state.pickerKey(.escape) }
            .onMoveCommand { direction in
                switch direction {
                case .down: state.pickerKey(.arrowDown)
                case .up: state.pickerKey(.arrowUp)
                default: break
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(theme.color(.surface3))
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                    .strokeBorder(theme.color(searchFocused ? .accent : .border), lineWidth: 1)
            )
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .accessibilityLabel(Copy.Picker.searchLabel)
            .accessibilityIdentifier("picker.search")
    }

    private func list(_ model: PlacePickerModel, _ state: PanelsState) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let empty = model.emptyText {
                        Text(empty)
                            .textStyle(TextStyles.empty)
                            .frame(maxWidth: .infinity)
                            .padding(12)
                            .accessibilityIdentifier("picker.empty")
                    }
                    ForEach(Array(model.rows.enumerated()), id: \.element.key) { index, row in
                        if model.startsGroup(at: index) {
                            Text(row.kind.groupLabel)
                                .textStyle(TextStyles.pickerGroup)
                                .padding(.horizontal, 12)
                                .padding(.top, 6)
                                .padding(.bottom, 2)
                                .accessibilityAddTraits(.isHeader)
                        }
                        rowView(row, highlighted: index == model.highlight) { state.pick(row) }
                            .onHover { if $0 { state.hoverPicker(index) } }
                            .id(row.key)
                    }
                }
                .padding(.vertical, 4)
            }
            .onChange(of: model.current?.key) { _, key in
                if let key { proxy.scrollTo(key) }
            }
        }
    }

    private func rowView(_ row: PickerRow, highlighted: Bool, pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            HStack(spacing: 8) {
                Circle().fill(theme.color(hex: store.meta.color(of: row.projectID))).frame(width: 8, height: 8)
                Text(row.title)
                    .textStyle(TextStyles.pickerRow)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(row.detail).textStyle(TextStyles.taskDuration).monospacedDigit().fixedSize()
            }
            .padding(EdgeInsets(DesignTokens.Spacing.pickerRowPadding))
            .background(highlighted ? theme.color(.accentSoft) : .clear)
            .overlay(alignment: .leading) {
                if highlighted { theme.color(.accent).frame(width: 2) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(row.title), \(row.detail)")
        .accessibilityAddTraits(highlighted ? [.isSelected] : [])
        .accessibilityIdentifier("picker.row.\(row.key)")
    }
}
