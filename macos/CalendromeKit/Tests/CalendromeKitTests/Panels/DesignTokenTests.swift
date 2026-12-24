// The design tokens and the copy against the SPA's own source files.
// These read src/gui/app from the repo this package sits in; outside the
// repo (a bare package checkout) they are skipped.

import Foundation
import Testing
@testable import CalendromeKit

enum SourceTree {
    /// <repo>/macos/CalendromeKit/Tests/CalendromeKitTests/Panels/<this file>
    static let repo: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 { url.deleteLastPathComponent() }
        return url
    }()

    static let app = repo.appendingPathComponent("src/gui/app")
    static let kit = repo.appendingPathComponent("macos/CalendromeKit/Sources/CalendromeKit")
    static let available = FileManager.default.fileExists(atPath: app.appendingPathComponent("theme.css").path)

    static func read(_ relative: String) throws -> String {
        try String(contentsOf: app.appendingPathComponent(relative), encoding: .utf8)
    }

    /// Every .ts / .tsx / .css file of the SPA, whitespace collapsed.
    static func corpus() throws -> String {
        var out = ""
        let files = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)
        while let url = files?.nextObject() as? URL {
            guard ["ts", "tsx", "css"].contains(url.pathExtension) else { continue }
            out += try String(contentsOf: url, encoding: .utf8) + "\n"
        }
        return collapse(out)
    }

    static func collapse(_ s: String) -> String {
        s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// `--name: value;` declarations of the first block that follows `selector`.
    static func variables(in css: String, after selector: String) throws -> [String: String] {
        // The selector is given with its opening brace.
        let open = try #require(css.range(of: selector))
        let close = try #require(css.range(of: "}", range: open.upperBound..<css.endIndex))
        var out: [String: String] = [:]
        for line in css[open.upperBound..<close.lowerBound].split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("--"), let colon = trimmed.firstIndex(of: ":"), let semi = trimmed.firstIndex(of: ";") else { continue }
            let name = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<colon])
            out[name] = trimmed[trimmed.index(after: colon)..<semi].trimmingCharacters(in: .whitespaces)
        }
        return out
    }
}

@Suite("Design tokens against theme.css", .enabled(if: SourceTree.available))
struct DesignTokenTests {
    func check(_ palette: ThemePalette, _ hexes: [ColorToken: String], _ css: [String: String], label: String) throws {
        for token in ColorToken.allCases {
            let declared = try #require(css[token.rawValue], "\(label): theme.css has no --\(token.rawValue)")
            if token == .laneHatch {
                // rgba(r, g, b, a)
                let parts = declared.dropFirst(5).dropLast().split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                let color = palette.color(token)
                #expect(parts.count == 4)
                #expect(parts == [(color.red * 255).rounded(), (color.green * 255).rounded(), (color.blue * 255).rounded(), color.alpha], "\(label) lane-hatch")
            } else {
                #expect(hexes[token] == declared, "\(label) --\(token.rawValue)")
                #expect(palette.hex(token) == declared, "\(label) --\(token.rawValue) resolved")
            }
        }
        // Every colour the stylesheet declares has a token (shadows and fonts aside).
        let colourNames = css.filter { $0.value.hasPrefix("#") || $0.value.hasPrefix("rgba(") }.keys
        #expect(Set(colourNames) == Set(ColorToken.allCases.map(\.rawValue)), "\(label): tokens and theme.css colour variables differ")
    }

    func shadow(_ declared: String) -> [Double] {
        // "0 1px 1.5px rgba(29, 33, 38, 0.09)"
        declared.replacingOccurrences(of: "rgba(", with: "").replacingOccurrences(of: ")", with: "")
            .replacingOccurrences(of: "px", with: "").replacingOccurrences(of: ",", with: " ")
            .split(separator: " ").compactMap { Double($0) }
    }

    func values(_ s: ShadowToken) -> [Double] {
        [s.x, s.y, s.blur, (s.color.red * 255).rounded(), (s.color.green * 255).rounded(), (s.color.blue * 255).rounded(), s.color.alpha]
    }

    @Test("light: every colour, both shadows")
    func light() throws {
        let css = try SourceTree.variables(in: try SourceTree.read("theme.css"), after: ":root {")
        try check(.light, ThemePalette.lightHex, css, label: "light")
        let card = try #require(css["shadow-card"]), pop = try #require(css["shadow-pop"])
        #expect(values(ThemePalette.light.shadowCard) == shadow(card))
        #expect(values(ThemePalette.light.shadowPop) == shadow(pop))
    }

    @Test("dark: the pinned block and the media-query block agree with the palette")
    func dark() throws {
        let source = try SourceTree.read("theme.css")
        for selector in [":root[data-theme='dark'] {", ":root:not([data-theme='light']) {"] {
            let css = try SourceTree.variables(in: source, after: selector)
            try check(.dark, ThemePalette.darkHex, css, label: selector)
            let card = try #require(css["shadow-card"]), pop = try #require(css["shadow-pop"])
            #expect(values(ThemePalette.dark.shadowCard) == shadow(card))
            #expect(values(ThemePalette.dark.shadowPop) == shadow(pop))
        }
    }

    @Test("geometry and font stacks")
    func geometry() throws {
        let css = try SourceTree.variables(in: try SourceTree.read("theme.css"), after: ":root {")
        func px(_ name: String) throws -> Double {
            let declared = try #require(css[name])
            return try #require(Double(declared.replacingOccurrences(of: "px", with: "")))
        }
        #expect(try px("hour-height") == DesignTokens.Geometry.hourHeight)
        #expect(try px("radius") == DesignTokens.Radius.radius)
        #expect(try px("radius-lg") == DesignTokens.Radius.radiusLarge)
        #expect(try px("rail-w") == DesignTokens.Geometry.railWidth)
        #expect(try px("gutter-w") == DesignTokens.Geometry.gutterWidth)
        #expect(try px("agent-lane-w") == DesignTokens.Geometry.agentLaneWidth)
        func stack(_ name: String) throws -> [String] {
            try #require(css[name]).split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " '")) }
        }
        #expect(try stack("sans") == DesignTokens.FontFamily.sans)
        #expect(try stack("mono") == DesignTokens.FontFamily.mono)
    }

    @Test("every font size, weight and radius the stylesheets use is a token")
    func scales() throws {
        var sizes = Set<Double>()
        var weights = Set<Int>()
        var radii = Set<Double>()
        for file in ["styles.css", "components/insights.css", "components/wrapped.css"] {
            let css = try SourceTree.read(file)
            for line in css.split(separator: "\n") {
                for declaration in line.split(separator: ";") {
                    let parts = declaration.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                    guard parts.count == 2 else { continue }
                    let property = parts[0].split(separator: " ").last.map(String.init) ?? parts[0]
                    let property2 = property.split(separator: "{").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? property
                    let value = parts[1]
                    switch property2 {
                    case "font-size":
                        // clamp(min, vw, max): the bounds are the tokens.
                        let terms = value.replacingOccurrences(of: "clamp(", with: "").replacingOccurrences(of: ")", with: "").split(separator: ",")
                        for term in terms {
                            let t = term.trimmingCharacters(in: .whitespaces)
                            if t.hasSuffix("rem"), let v = Double(t.dropLast(3)) { sizes.insert((v * 16 * 1000).rounded() / 1000) }
                            else if t.hasSuffix("px"), let v = Double(t.dropLast(2)) { sizes.insert(v) }
                        }
                    case "font-weight":
                        if let w = Int(value) { weights.insert(w) }
                    case "border-radius":
                        for term in value.split(separator: " ") where term.hasSuffix("px") {
                            if let v = Double(term.dropLast(2)), v > 0 { radii.insert(v) }
                        }
                    default:
                        break
                    }
                }
            }
        }
        #expect(sizes.count > 20)
        #expect(sizes.subtracting(TextStyles.sizes) == [], "font sizes in the CSS with no token")
        #expect(weights.subtracting(TextStyles.weights) == [], "font weights in the CSS with no token")
        #expect(radii.subtracting(DesignTokens.Radius.all) == [], "radii in the CSS with no token")
        #expect(DesignTokens.Radius.all.contains(DesignTokens.Radius.radius))
    }

    @Test("project palette and fallbacks match lib/colors.ts")
    func palette() throws {
        let source = try SourceTree.read("lib/colors.ts")
        for hex in ProjectPalette.colors + [ProjectPalette.unassigned] {
            #expect(source.contains("'\(hex)'"), "\(hex) is not in colors.ts")
        }
        #expect(ProjectPalette.colors.count == 10)
        #expect(try SourceTree.read("components/TaskRow.tsx").contains("'\(ProjectPalette.rowFallback)'"))
    }

    @Test("colour maths: hex round trip, srgb and oklab mixes")
    func mixes() throws {
        let accent = try #require(RGBA(hex: "#4c5fd5"))
        #expect(accent.hex == "#4c5fd5")
        #expect(RGBA(hex: "#fff")?.hex == "#ffffff")
        #expect(RGBA(hex: "#00000080")?.alpha == 128.0 / 255)
        #expect(RGBA(hex: "nope") == nil)
        let white = try #require(RGBA(hex: "#ffffff")), black = try #require(RGBA(hex: "#000000"))
        #expect(black.mixed(0.5, with: white).hex == "#808080")
        #expect(black.mixed(1, with: white) == black)
        #expect(black.mixed(0, with: white) == white)
        // Mixing with transparent keeps the hue and scales alpha.
        let faded = ColorMix(.stOverspent, 0.16).resolve(in: .light)
        #expect(abs(faded.alpha - 0.16) < 1e-9)
        #expect(faded.withAlpha(1).hex == ThemePalette.light.hex(.stOverspent))
        // oklab: identity at the ends, and a mid grey lighter than the srgb midpoint.
        #expect(black.mixedOklab(1, with: white).hex == "#000000")
        #expect(black.mixedOklab(0, with: white).hex == "#ffffff")
        #expect(black.mixedOklab(0.5, with: white).hex == "#636363")
        #expect(DerivedColor.wrappedTones.count == 4)
        #expect(DerivedColor.pillText(.snoozed) == .textMuted)
        #expect(DerivedColor.pillFill(.overspent) == ColorMix(.stOverspent, 0.16))
        #expect(ThemePref.dark.palette(systemIsDark: false).scheme == .dark)
        #expect(ThemePref.auto.palette(systemIsDark: false).scheme == .light)
    }

    @Test("rem resolves against 16px")
    func rem() {
        #expect(TextStyles.button.size == 12.8)
        #expect(TextStyles.body.size == 13)
        #expect(TextStyles.railTitle.uppercase)
        #expect(TextStyles.railTitle.tracking == 0.12)
        #expect(TextStyles.tileValue.size == 21.6)
        #expect(TextStyles.wrappedHeadlineMin == 27.2)
    }
}

@Suite("Copy is verbatim", .enabled(if: SourceTree.available))
struct CopyVerbatimTests {
    /// Plain `static let name = "..."` literals of a Swift file (no interpolation).
    static func literals(_ file: String) throws -> [(name: String, value: String)] {
        let source = try String(contentsOf: SourceTree.kit.appendingPathComponent(file), encoding: .utf8)
        var out: [(String, String)] = []
        for line in source.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("public static let "), let eq = trimmed.range(of: " = \""), trimmed.hasSuffix("\"") else { continue }
            let name = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 18)..<eq.lowerBound])
            let value = String(trimmed[eq.upperBound..<trimmed.index(before: trimmed.endIndex)])
            if value.contains("\\(") { continue }
            out.append((name, value.replacingOccurrences(of: "\\\"", with: "\"")))
        }
        return out
    }

    /// Split across JSX elements or lines in the source, so not one substring there.
    static let composed: Set<String> = [
        "empty", // BudgetView's empty state wraps create_goal in <code>
        "storageKey", "collapsedValue", "openValue",
    ]

    @Test("every plain string constant appears in the SPA's sources", arguments: [
        "Panels/Copy/PanelCopy.swift", "Panels/Copy/PanelCopy+Insights.swift", "Panels/Copy/PanelCopy+Wrapped.swift",
    ])
    func verbatim(_ file: String) throws {
        let corpus = try SourceTree.corpus()
        let literals = try Self.literals(file)
        #expect(literals.count > 20, "\(file): found \(literals.count) literals")
        for (name, value) in literals where !Self.composed.contains(name) {
            #expect(corpus.contains(SourceTree.collapse(value)), "\(file): \(name) = \"\(value)\" is not in src/gui/app")
        }
    }

    @Test("the strings split across JSX are still the SPA's words")
    func composedStrings() throws {
        let corpus = try SourceTree.corpus()
        for piece in ["No envelopes yet — envelopes appear once you have projects, goals,", "or habits. Ask Claude to <code>create_goal</code> or set a weekly", "budget, then come back."] {
            #expect(corpus.contains(piece))
        }
        #expect(Copy.Budget.empty.contains(Copy.Budget.emptyCodeWord))
        #expect(corpus.contains("would also change these committed hours. They are still at their standing target. Tick the ones to scale."))
        for key in [ThemePref.storageKey, CategoryView.storageKey, WeekViewMode.storageKey, RailPref.storageKey] {
            #expect(corpus.contains("'\(key)'"), "\(key) is not a storage key in the SPA")
        }
    }
}
