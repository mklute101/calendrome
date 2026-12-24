// Replaces components/WrappedView.tsx (+ wrapped.css): the year as a
// tap-through deck. A thin renderer over Kit's WrappedViewModel; every
// control goes through WrappedActions. Native additions: autoplay and a
// share panel (copy / save / the system share sheet).

import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CalendromeKit

/// What the deck's controls do. The view, the commands and the tests all
/// call these.
@MainActor
public struct WrappedActions {
    let context: AppContext
    let store: AppStore
    let state: ViewsState

    /// Seconds a card stays up while autoplay runs.
    public static let autoplaySeconds = 6.0

    public init(context: AppContext) {
        self.context = context
        store = context.store
        state = ViewsState.of(context)
    }

    public var model: WrappedViewModel {
        WrappedViewModel(
            payload: store.wrapped.value,
            requestedYear: store.wrappedYear,
            error: store.wrapped.error,
            index: state.wrappedIndex,
            now: context.clock.now,
            zone: store.zone
        )
    }

    private func commit(_ next: WrappedViewModel, from index: Int) {
        guard next.index != index else { return }
        state.wrappedDirection = next.index > index ? 1 : -1
        state.wrappedAutoplayProgress = 0
        state.wrappedIndex = next.index
    }

    public func go(_ delta: Int) {
        var model = model
        let index = model.index
        model.go(delta)
        commit(model, from: index)
    }

    /// Arrow keys, Space / Return, Home / End; Escape leaves for the week.
    public func handle(_ key: WrappedViewModel.Key) {
        var model = model
        let index = model.index
        if model.handle(key) == .exit {
            exit()
        } else {
            commit(model, from: index)
        }
    }

    /// A press and release on the stage, in the stage's coordinates.
    public func pointer(down: CGPoint, up: CGPoint, stageWidth: Double) {
        var model = model
        let index = model.index
        model.pointer(downX: down.x, downY: down.y, upX: up.x, upY: up.y, stageMinX: 0, stageWidth: stageWidth)
        commit(model, from: index)
    }

    public func exit() {
        state.wrappedAutoplay = false
        state.sharePresented = false
        context.router.go(.timeline)
    }

    public func showYear(_ year: Int) {
        reset()
        context.router.go(.wrapped, year: year)
    }

    /// A new deck starts on its first card (`setIndex(0)` after a fetch).
    public func reset() {
        state.wrappedIndex = 0
        state.wrappedDirection = 1
        state.wrappedAutoplayProgress = 0
        state.sharePresented = false
    }

    public func toggleAutoplay() {
        let model = model
        guard model.current != nil else { return }
        state.wrappedAutoplayProgress = 0
        // Play on the last card starts the deck over.
        if !state.wrappedAutoplay, !model.canGoForward, model.count > 1 { handle(.home) }
        state.wrappedAutoplay.toggle()
    }

    /// One autoplay tick of `seconds`. At the end of a card it steps on;
    /// at the end of the deck it stops.
    public func advanceAutoplay(by seconds: Double) {
        guard state.wrappedAutoplay, !state.sharePresented else { return }
        let model = model
        guard model.current != nil else { return }
        let next = state.wrappedAutoplayProgress + seconds / Self.autoplaySeconds
        if next < 1 {
            state.wrappedAutoplayProgress = next
        } else if model.canGoForward {
            go(1)
        } else {
            state.wrappedAutoplayProgress = 1
            state.wrappedAutoplay = false
        }
    }

    // MARK: Share

    /// The share card of the card on stage.
    public var shareSpec: ShareSpec? {
        guard let payload = store.wrapped.value, let card = model.current else { return nil }
        return WrappedShare.spec(for: card, payload)
    }

    public func presentShare() {
        guard model.canDownload else { return }
        state.sharePresented = true
    }

    public func dismissShare() {
        state.sharePresented = false
    }

    /// `download`: the current card as a PNG, numbers blurred.
    public func renderShare(theme: Theme) -> WrappedShareImage? {
        guard let spec = shareSpec else { return nil }
        state.shareBusy = true
        defer { state.shareBusy = false }
        guard let image = WrappedShareImage.render(spec, theme: theme) else {
            context.toasts.error(Copy.WrappedNative.renderFailed)
            return nil
        }
        return image
    }

    public func copyShare(theme: Theme, to pasteboard: NSPasteboard = .general) {
        guard let image = renderShare(theme: theme) else { return }
        image.copy(to: pasteboard)
        context.toasts.info(Copy.WrappedNative.copied)
    }

    /// Writes the PNG to `url`; with none, asks where with a save panel.
    public func saveShare(theme: Theme, to url: URL? = nil) {
        guard let image = renderShare(theme: theme) else { return }
        var target = url
        if target == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.png]
            panel.nameFieldStringValue = image.filename
            panel.canCreateDirectories = true
            guard panel.runModal() == .OK else { return }
            target = panel.url
        }
        guard let target else { return }
        do {
            try image.write(to: target)
            context.toasts.info(Copy.WrappedNative.saved(target.lastPathComponent))
        } catch {
            context.toasts.error(error.localizedDescription)
        }
    }
}

public struct WrappedView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool

    public init() {}

    public var body: some View {
        let state = ViewsState.of(context)
        let actions = WrappedActions(context: context)
        let model = actions.model
        VStack(spacing: 0) {
            WrappedProgress(
                segments: model.segments,
                progress: state.wrappedAutoplay ? state.wrappedAutoplayProgress : nil
            )
            .frame(maxWidth: DesignTokens.Geometry.wrappedChromeMaxWidth)
            .padding(.horizontal, 16)
            .padding(.top, 10)

            WrappedStage(model: model, actions: actions, direction: state.wrappedDirection, animates: !reduceMotion)
                .overlay {
                    if state.sharePresented, let spec = actions.shareSpec {
                        WrappedSharePanel(spec: spec, actions: actions)
                            .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    }
                }

            WrappedControls(model: model, actions: actions)
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.color(.bg))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: state.sharePresented)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(.rightArrow) { key(.right, actions) }
        .onKeyPress(.leftArrow) { key(.left, actions) }
        .onKeyPress(.space) { key(.space, actions) }
        .onKeyPress(.return) { key(.enter, actions) }
        .onKeyPress(.home) { key(.home, actions) }
        .onKeyPress(.end) { key(.end, actions) }
        .onKeyPress(.escape) {
            if state.sharePresented {
                actions.dismissShare()
            } else {
                actions.handle(.escape)
            }
            return .handled
        }
        // A new year or category is a new deck.
        .onChange(of: DeckKey(year: store.wrappedYear, category: store.categoryView.id)) { _, _ in actions.reset() }
        .task(id: state.wrappedAutoplay) {
            guard state.wrappedAutoplay else { return }
            let tick = 1.0 / 30
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(tick))
                if Task.isCancelled { break }
                actions.advanceAutoplay(by: tick)
            }
        }
        .onDisappear {
            state.wrappedAutoplay = false
            state.sharePresented = false
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.regionLabel)
        .accessibilityIdentifier("view.WrappedView")
    }

    private struct DeckKey: Hashable {
        var year: Int?
        var category: String
    }

    private func key(_ key: WrappedViewModel.Key, _ actions: WrappedActions) -> KeyPress.Result {
        guard !ViewsState.of(context).sharePresented else { return .ignored }
        actions.handle(key)
        return .handled
    }
}

/// `.wr-progress`: one segment per card. While autoplay runs the current
/// one fills, Stories-style.
private struct WrappedProgress: View {
    @Environment(\.theme) private var theme
    let segments: [WrappedViewModel.Segment]
    let progress: Double?

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                Capsule()
                    .fill(theme.color(fill(segment)))
                    .overlay(alignment: .leading) {
                        if segment == .now, let progress {
                            GeometryReader { proxy in
                                Capsule()
                                    .fill(theme.color(.accent))
                                    .frame(width: proxy.size.width * min(1, max(0, progress)))
                            }
                        }
                    }
                    .frame(height: 3)
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }

    private func fill(_ segment: WrappedViewModel.Segment) -> ColorToken {
        switch segment {
        case .done: .textMuted
        case .now: progress == nil ? .accent : .border
        case .ahead: .border
        }
    }
}

/// `.wr-stage`: the card, centred. A click on the left third goes back,
/// anywhere else advances; a horizontal drag past 48pt steps.
private struct WrappedStage: View {
    let model: WrappedViewModel
    let actions: WrappedActions
    let direction: Int
    let animates: Bool

    var body: some View {
        GeometryReader { proxy in
            let available = CGSize(width: max(0, proxy.size.width - 32), height: max(0, proxy.size.height - 24))
            let width = min(available.width, DesignTokens.Geometry.wrappedCardMaxWidth)
            let height = min(width / DesignTokens.Geometry.wrappedCardAspect, available.height)
            ZStack {
                if let placeholder = model.placeholder {
                    WrappedCardView(copy: placeholder, visual: .none, tone: 0, cardID: model.error == nil ? "loading" : "error")
                        .frame(width: width, height: height)
                } else if let card = model.current {
                    WrappedCardView(copy: card.copy, visual: card.visual, tone: card.tone, cardID: card.id.rawValue)
                        .frame(width: width, height: height)
                        .id("\(card.id.rawValue)-\(model.index)")
                        .transition(animates ? Self.cardTransition(direction) : .identity)
                }
            }
            .animation(animates ? .easeOut(duration: 0.26) : nil, value: model.index)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onEnded { value in
                        actions.pointer(down: value.startLocation, up: value.location, stageWidth: proxy.size.width)
                    }
            )
            .accessibilityElement(children: .contain)
            .accessibilityValue(model.positionLabel)
            .accessibilityIdentifier("wrapped.stage")
        }
    }

    /// `@keyframes wr-in`: from 24pt aside, 98%, transparent. A step back
    /// comes in from the other side.
    static func cardTransition(_ direction: Int) -> AnyTransition {
        .asymmetric(
            insertion: .offset(x: 24 * CGFloat(direction)).combined(with: .scale(scale: 0.98)).combined(with: .opacity),
            removal: .offset(x: -24 * CGFloat(direction)).combined(with: .opacity)
        )
    }
}

/// `.wr-card`: kicker, headline, visual, body, footnote on a toned gradient.
struct WrappedCardView: View {
    @Environment(\.theme) private var theme
    let copy: CardCopy
    let visual: WrappedVisual
    let tone: Int
    let cardID: String

    var body: some View {
        let tones = DerivedColor.wrappedTones
        VStack(alignment: .leading, spacing: 14) {
            Text(copy.kicker)
                .textStyle(TextStyles.wrappedKicker)
            Text(copy.headline)
                .textStyle(TextStyles.wrappedHeadline)
                .lineSpacing(-2)
                .minimumScaleFactor(TextStyles.wrappedHeadlineMin / TextStyles.wrappedHeadline.size)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            WrappedVisualView(visual: visual)
            if !copy.body.isEmpty {
                Text(copy.body)
                    .textStyle(TextStyles.wrappedBody)
                    .lineSpacing(TextStyles.wrappedBody.size * 0.2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let footnote = copy.footnote, !footnote.isEmpty {
                Text(footnote)
                    .textStyle(TextStyles.wrappedFootnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(40)
        .background(
            LinearGradient(
                stops: [
                    .init(color: theme.color(tones[tone % tones.count]), location: 0),
                    .init(color: theme.color(.surface), location: 0.85),
                ],
                startPoint: UnitPoint(x: 0.32, y: 0), endPoint: UnitPoint(x: 0.68, y: 1)
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.wrappedCard, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.wrappedCard, style: .continuous)
                .strokeBorder(theme.color(.borderSoft), lineWidth: 1)
        )
        .themeShadow(theme.shadowPop)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("wrapped.card.\(cardID)")
    }
}

/// `Visual`: what a card draws between the headline and the body.
private struct WrappedVisualView: View {
    @Environment(\.theme) private var theme
    let visual: WrappedVisual

    var body: some View {
        switch visual {
        case .none:
            EmptyView()
        case .stats(let stats):
            HStack(alignment: .top, spacing: 8) {
                ForEach(stats) { stat in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(stat.value)
                            .textStyle(TextStyles.wrappedStatValue)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(stat.label).textStyle(TextStyles.wrappedStatLabel)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(tile)
                    .accessibilityElement(children: .combine)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        case .list(let rows, _):
            VStack(spacing: 8) {
                ForEach(rows) { row in WrappedListRowView(row: row) }
            }
        case .bars(let columns):
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(columns) { column in
                    UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2)
                        .fill(column.isHot ? theme.color(.accent) : theme.color(DerivedColor.wrappedBar))
                        .frame(maxWidth: .infinity)
                        .frame(height: 120 * column.height)
                        .help(column.tooltip)
                }
            }
            .frame(height: 120, alignment: .bottom)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Copy.Wrapped.barChartLabel)
        case .letters(let letters):
            HStack(spacing: 8) {
                ForEach(letters) { letter in
                    VStack(spacing: 4) {
                        Text(letter.letter).textStyle(TextStyles.wrappedLetter)
                        Text(letter.name)
                            .textStyle(TextStyles.wrappedLetterName)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .padding(.vertical, 10)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity)
                    .background(tile)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var tile: some View {
        RoundedRectangle(cornerRadius: DesignTokens.Radius.radiusLarge).fill(theme.color(DerivedColor.wrappedTile))
    }
}

/// `.wr-row`: rank, dot, title, value over a share bar.
private struct WrappedListRowView: View {
    @Environment(\.theme) private var theme
    let row: WrappedListRow

    var body: some View {
        HStack(spacing: 8) {
            if let rank = row.rank {
                Text(String(rank)).textStyle(TextStyles.wrappedRank).frame(width: 14, alignment: .leading)
            }
            if row.showsDot {
                Circle()
                    .fill(row.dotColor.map { theme.color(hex: $0) } ?? theme.color(.stNeutral))
                    .frame(width: 10, height: 10)
            }
            Text(row.title)
                .textStyle(TextStyles.wrappedRowTitle)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(row.value).textStyle(TextStyles.wrappedRowValue).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(alignment: .leading) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    theme.color(DerivedColor.wrappedTile)
                    if let bar = row.bar {
                        theme.color(DerivedColor.wrappedRowBar).frame(width: proxy.size.width * bar)
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.radiusLarge))
        .accessibilityElement(children: .combine)
    }
}

/// `.wr-bar`: the year, the card stepper, autoplay and Share.
private struct WrappedControls: View {
    @Environment(AppContext.self) private var context
    @Environment(\.theme) private var theme
    let model: WrappedViewModel
    let actions: WrappedActions

    var body: some View {
        let state = ViewsState.of(context)
        HStack(spacing: 10) {
            ControlGroup {
                Button { actions.showYear(model.previousYear) } label: {
                    Label(Copy.Wrapped.previousYear, systemImage: "chevron.left")
                }
                .help(Copy.Wrapped.previousYear)
                .accessibilityIdentifier("wrapped.year.previous")
                Button { actions.showYear(model.nextYear) } label: {
                    Label(Copy.Wrapped.nextYear, systemImage: "chevron.right")
                }
                .help(Copy.Wrapped.nextYear)
                .accessibilityIdentifier("wrapped.year.next")
            }
            .labelStyle(.iconOnly)
            .fixedSize()

            Text(Copy.WrappedNative.yearLabel(model.year))
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(theme.color(.text))
                .accessibilityIdentifier("wrapped.year")

            Spacer(minLength: 4)

            if model.count > 0 {
                Text(model.positionLabel)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.color(.textMuted))
                    .accessibilityIdentifier("wrapped.position")
            }

            Spacer(minLength: 4)

            ControlGroup {
                Button { actions.go(-1) } label: {
                    Label(Copy.Wrapped.back, systemImage: "chevron.backward")
                }
                .disabled(!model.canGoBack)
                .help(Copy.Wrapped.backLabel)
                .accessibilityLabel(Copy.Wrapped.backLabel)
                .accessibilityIdentifier("wrapped.back")
                Button { actions.toggleAutoplay() } label: {
                    Label(
                        state.wrappedAutoplay ? Copy.WrappedNative.pause : Copy.WrappedNative.play,
                        systemImage: state.wrappedAutoplay ? "pause.fill" : "play.fill"
                    )
                }
                .disabled(model.count < 2)
                .help(Copy.WrappedNative.playTooltip)
                .accessibilityIdentifier("wrapped.autoplay")
                Button { actions.go(1) } label: {
                    Label(Copy.Wrapped.next, systemImage: "chevron.forward")
                }
                .disabled(!model.canGoForward)
                .help(Copy.Wrapped.nextLabel)
                .accessibilityLabel(Copy.Wrapped.nextLabel)
                .accessibilityIdentifier("wrapped.next")
            }
            .labelStyle(.iconOnly)
            .fixedSize()

            Button { actions.presentShare() } label: {
                Label(Copy.WrappedNative.share, systemImage: "square.and.arrow.up")
            }
            .disabled(!model.canDownload)
            .help(Copy.WrappedNative.shareTooltip)
            .accessibilityIdentifier("wrapped.share")
        }
        .controlSize(.regular)
        .frame(maxWidth: DesignTokens.Geometry.wrappedChromeMaxWidth)
    }
}

/// The share panel: the image as it will be saved, and what to do with it.
struct WrappedSharePanel: View {
    @Environment(AppContext.self) private var context
    @Environment(\.theme) private var theme
    let spec: ShareSpec
    let actions: WrappedActions

    private static let previewHeight: CGFloat = 400
    /// What ShareLink hands out, rendered once per card and theme.
    @State private var image: WrappedShareImage?

    var body: some View {
        let state = ViewsState.of(context)
        let scale = Self.previewHeight / WrappedShareCanvas.size.height
        ZStack {
            theme.color(.bg).opacity(0.82)
                .contentShape(Rectangle())
                .onTapGesture { actions.dismissShare() }
                .accessibilityHidden(true)
            VStack(spacing: 14) {
                VStack(spacing: 3) {
                    Text(Copy.WrappedNative.shareHeading)
                        .font(.headline)
                        .foregroundStyle(theme.color(.text))
                        .accessibilityAddTraits(.isHeader)
                    Text(Copy.WrappedNative.shareNote)
                        .font(.caption)
                        .foregroundStyle(theme.color(.textMuted))
                }
                WrappedShareCanvas(spec: spec)
                    .scaleEffect(scale, anchor: .topLeading)
                    .frame(
                        width: WrappedShareCanvas.size.width * scale,
                        height: Self.previewHeight, alignment: .topLeading
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(theme.color(.border), lineWidth: 1)
                    )
                    .accessibilityIdentifier("wrapped.share.preview")
                HStack(spacing: 8) {
                    Button { actions.copyShare(theme: theme) } label: {
                        Label(Copy.WrappedNative.copyImage, systemImage: "doc.on.doc")
                    }
                    .accessibilityIdentifier("wrapped.share.copy")
                    Button { actions.saveShare(theme: theme) } label: {
                        Label(state.shareBusy ? Copy.Wrapped.downloading : Copy.WrappedNative.saveImage, systemImage: "arrow.down.to.line")
                    }
                    .help(Copy.Wrapped.downloadTooltip)
                    .accessibilityIdentifier("wrapped.share.save")
                    if let image {
                        ShareLink(
                            item: image,
                            preview: SharePreview(image.title, image: Image(systemName: "sparkles.rectangle.stack"))
                        ) {
                            Label(Copy.WrappedNative.shareMore, systemImage: "square.and.arrow.up")
                        }
                        .accessibilityIdentifier("wrapped.share.link")
                    }
                }
                .disabled(state.shareBusy)
                Button(Copy.WrappedNative.shareDone) { actions.dismissShare() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("wrapped.share.done")
            }
            .padding(20)
            .background(theme.color(.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(theme.color(.border), lineWidth: 1)
            )
            .themeShadow(theme.shadowPop)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("wrapped.share.panel")
        }
        .task(id: ShareKey(spec: spec, theme: theme)) { image = WrappedShareImage.render(spec, theme: theme) }
    }

    private struct ShareKey: Hashable {
        var spec: ShareSpec
        var theme: Theme
    }
}
