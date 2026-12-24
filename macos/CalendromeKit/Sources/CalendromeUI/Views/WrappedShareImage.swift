// Replaces lib/wrapped-share.ts: a ShareSpec drawn as a 1080 x 1920 card
// with every numeric token blurred, then rendered to PNG. The drawing is
// the canvas code of `renderSharePng`, line for line.

import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CalendromeKit

/// `ShareColors`: the live theme tokens, so the PNG matches light or dark.
struct WrappedShareColors {
    var bg: Color
    var text: Color
    var muted: Color
    var accent: Color

    init(_ theme: Theme) {
        bg = theme.color(.bg)
        text = theme.color(.text)
        muted = theme.color(.textMuted)
        accent = theme.color(.accent)
    }
}

/// The share card at its native size. Scale it down for a preview.
struct WrappedShareCanvas: View {
    @Environment(\.theme) private var theme
    let spec: ShareSpec

    static let size = CGSize(width: 1080, height: 1920)

    var body: some View {
        let colors = WrappedShareColors(theme)
        Canvas(opaque: true, rendersAsynchronously: false) { context, size in
            Self.draw(spec, colors: colors, in: &context, size: size)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .accessibilityHidden(true)
    }

    private static func font(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        .system(size: size, weight: weight)
    }

    private static func width(_ text: String, _ font: Font, _ context: GraphicsContext) -> CGFloat {
        context.resolve(Text(text).font(font)).measure(in: CGSize(width: CGFloat.infinity, height: .infinity)).width
    }

    /// `wrap`: greedy word wrap by measured width.
    static func wrap(_ text: String, font: Font, maxWidth: CGFloat, context: GraphicsContext) -> [String] {
        var lines: [String] = []
        var line = ""
        for word in text.split(whereSeparator: \.isWhitespace).map(String.init) {
            let probe = line.isEmpty ? word : "\(line) \(word)"
            if line.isEmpty || width(probe, font, context) <= maxWidth {
                line = probe
            } else {
                lines.append(line)
                line = word
            }
        }
        if !line.isEmpty { lines.append(line) }
        return lines
    }

    /// `drawLine`: one line at baseline `y`, its numeric tokens blurred.
    private static func drawLine(
        _ line: String, x: CGFloat, y: CGFloat, size: CGFloat, font: Font, color: Color, context: GraphicsContext
    ) {
        var cx = x
        for token in WrappedShare.splitNumbers(line) {
            let resolved = context.resolve(Text(token.text).font(font).foregroundStyle(color))
            let measured = resolved.measure(in: CGSize(width: CGFloat.infinity, height: .infinity))
            let origin = CGPoint(x: cx, y: y - resolved.firstBaseline(in: measured))
            if token.numeric {
                var blurred = context
                blurred.addFilter(.blur(radius: max(8, (size * 0.4).rounded())))
                blurred.draw(resolved, at: origin, anchor: .topLeading)
            } else {
                context.draw(resolved, at: origin, anchor: .topLeading)
            }
            cx += measured.width
        }
    }

    private static func plain(_ text: String, x: CGFloat, y: CGFloat, font: Font, color: Color, context: GraphicsContext) {
        let resolved = context.resolve(Text(text).font(font).foregroundStyle(color))
        let measured = resolved.measure(in: CGSize(width: CGFloat.infinity, height: .infinity))
        context.draw(resolved, at: CGPoint(x: x, y: y - resolved.firstBaseline(in: measured)), anchor: .topLeading)
    }

    static func draw(_ spec: ShareSpec, colors: WrappedShareColors, in context: inout GraphicsContext, size canvas: CGSize) {
        let W = canvas.width
        let H = canvas.height
        let full = Path(CGRect(origin: .zero, size: canvas))

        // Ground + a soft accent wash.
        context.fill(full, with: .color(colors.bg))
        var wash = context
        wash.opacity = 0.22
        wash.fill(full, with: .linearGradient(
            Gradient(colors: [colors.accent, colors.bg]), startPoint: .zero, endPoint: CGPoint(x: W, y: H)
        ))

        let pad: CGFloat = 96
        var y: CGFloat = 180
        plain(spec.title.uppercased(), x: pad, y: y, font: font(34, .semibold), color: colors.muted, context: context)
        y += 140
        plain(spec.kicker, x: pad, y: y, font: font(40, .bold), color: colors.accent, context: context)
        y += 60

        // The headline shrinks until it fits three lines (or reaches 56).
        var size: CGFloat = 112
        var lines: [String]
        var headlineFont: Font
        repeat {
            headlineFont = font(size, .heavy)
            lines = wrap(spec.headline, font: headlineFont, maxWidth: W - pad * 2, context: context)
            size -= 8
        } while lines.count > 3 && size > 56
        for line in lines {
            y += size * 1.12
            drawLine(line, x: pad, y: y, size: size, font: headlineFont, color: colors.text, context: context)
        }
        y += 70

        if let bars = spec.bars, !bars.isEmpty {
            let top = CGFloat(max(bars.max() ?? 0, 1))
            let gap: CGFloat = 6
            let barWidth = max(4, (W - pad * 2 - gap * CGFloat(bars.count - 1)) / CGFloat(bars.count))
            let chartHeight: CGFloat = 260
            var path = Path()
            for (i, value) in bars.enumerated() {
                let h = max(value > 0 ? 6 : 0, CGFloat(value) / top * chartHeight)
                path.addRect(CGRect(x: pad + CGFloat(i) * (barWidth + gap), y: y + chartHeight - h, width: barWidth, height: h))
            }
            context.fill(path, with: .color(colors.accent))
            y += chartHeight + 70
        }

        let bodyFont = font(42, .medium)
        for line in wrap(spec.body, font: bodyFont, maxWidth: W - pad * 2, context: context) {
            y += 58
            drawLine(line, x: pad, y: y, size: 42, font: bodyFont, color: colors.text, context: context)
        }
        if let footnote = spec.footnote, !footnote.isEmpty {
            y += 40
            let noteFont = font(32, .regular)
            for line in wrap(footnote, font: noteFont, maxWidth: W - pad * 2, context: context) {
                y += 44
                drawLine(line, x: pad, y: y, size: 32, font: noteFont, color: colors.muted, context: context)
            }
        }

        plain(spec.footer, x: pad, y: H - 120, font: font(32, .semibold), color: colors.muted, context: context)
    }
}

/// A rendered share card: what Copy, Save and ShareLink hand out.
public struct WrappedShareImage: Transferable, Sendable, Hashable {
    public var png: Data
    public var filename: String
    public var title: String

    public static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { $0.png }
            .suggestedFileName { $0.filename }
    }

    /// `renderSharePng`: the spec as a 1080 x 1920 PNG in the theme's colours.
    @MainActor
    public static func render(_ spec: ShareSpec, theme: Theme) -> WrappedShareImage? {
        let renderer = ImageRenderer(content: WrappedShareCanvas(spec: spec).environment(\.theme, theme))
        renderer.scale = 1
        renderer.isOpaque = true
        guard let image = renderer.cgImage else { return nil }
        let rep = NSBitmapImageRep(cgImage: image)
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        return WrappedShareImage(png: png, filename: spec.filename, title: spec.title)
    }

    /// `downloadBlob`, natively: write the PNG where the user (or a test) says.
    public func write(to url: URL) throws {
        try png.write(to: url, options: .atomic)
    }

    /// Puts the PNG on a pasteboard (the general one unless a test passes its own).
    @MainActor
    public func copy(to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
    }
}
