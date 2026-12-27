// No React source: "Report a Problem". The app sends nothing: it builds
// a text the user reads, then opens their browser on a prefilled GitHub
// issue or puts the text on the pasteboard. What the text may hold is
// decided here and nowhere else.

import Foundation
import CoreGraphics

/// Everything a public report says about this Mac and this app. No field
/// can carry schedule content, a path or a name: each is either a
/// version string cut down to version characters, or one of a fixed set
/// of words.
public struct ReportFacts: Sendable, Hashable, Codable {
    public var appVersion: String
    public var build: String
    public var commit: String
    public var macOS: String
    public var machine: String
    /// The route's name: `timeline`, `budget`, …
    public var screen: String
    /// `1440 x 900`; nil when there is no window.
    public var window: String?

    public static let unknown = "unknown"

    public init(
        appVersion: String?, build: String?, commit: String?, macOS: String, machine: String,
        screen: AppDestination, windowSize: CGSize?
    ) {
        self.appVersion = Self.versionCharacters(appVersion)
        self.build = Self.versionCharacters(build)
        self.commit = Self.versionCharacters(commit)
        self.macOS = Self.versionCharacters(macOS)
        self.machine = machine
        self.screen = screen.rawValue
        window = windowSize.map { "\(Int($0.width.rounded())) x \(Int($0.height.rounded()))" }
    }

    /// Letters, digits, dot and dash, 40 at most: a version or a commit,
    /// never a sentence or a path.
    static func versionCharacters(_ raw: String?) -> String {
        let kept = (raw ?? "").unicodeScalars.filter {
            ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "." || $0 == "-"
        }
        let text = String(String.UnicodeScalarView(kept.prefix(40)))
        return text.isEmpty ? unknown : text
    }

    /// `commit=` of a bundled server's VERSION file.
    public static func commit(inVersionFile text: String?) -> String? {
        text?.split(whereSeparator: \.isNewline)
            .first { $0.hasPrefix("commit=") }
            .map { String($0.dropFirst("commit=".count)) }
    }

    /// The processor this build runs on.
    public static var machineClass: String {
        #if arch(arm64)
        "Apple Silicon"
        #else
        "Intel"
        #endif
    }

    public static func macOSVersion(_ version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> String {
        "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    /// The lines under the user's words.
    public var lines: [String] {
        [
            "Calendrome \(appVersion) (\(build)), commit \(commit)",
            "macOS \(macOS), \(machine)",
            "Screen: \(screen)" + (window.map { ", window \($0)" } ?? ""),
        ]
    }
}

public enum ProblemReport {
    public static let newIssueURL = "https://github.com/mklute101/calendrome/issues/new"
    /// GitHub answers 414 a little past 8 KB. Stay well under.
    public static let maxURLLength = 6000
    public static let titlePrefix = "Mac app: "
    public static let untitled = "problem report"
    public static let emptyNote = "(nothing written yet)"
    public static let cutMarker = "\n[cut to fit the link: paste the rest with Copy Report]"

    /// The issue title: the first line of what the user wrote.
    public static func title(note: String) -> String {
        let first = note.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        guard !first.isEmpty else { return titlePrefix + untitled }
        return titlePrefix + (first.count > 70 ? String(first.prefix(69)) + "…" : first)
    }

    /// Exactly what is included: the user's words, then the facts.
    public static func body(note: String, facts: ReportFacts) -> String {
        let words = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return ([words.isEmpty ? emptyNote : words, "", "---"] + facts.lines).joined(separator: "\n")
    }

    /// The new-issue page with title and body filled in. The user's
    /// words are cut, never the facts, until the link fits.
    public static func issueURL(note: String, facts: ReportFacts, limit: Int = maxURLLength) -> URL {
        func build(_ note: String) -> String {
            "\(newIssueURL)?title=\(encode(title(note: note)))&body=\(encode(body(note: note, facts: facts)))"
        }
        var text = build(note)
        if text.utf8.count > limit {
            let characters = Array(note.trimmingCharacters(in: .whitespacesAndNewlines))
            var low = 0, high = characters.count
            while low < high {
                let middle = (low + high + 1) / 2
                if build(String(characters.prefix(middle)) + cutMarker).utf8.count <= limit { low = middle } else { high = middle - 1 }
            }
            text = build(String(characters.prefix(low)) + cutMarker)
        }
        return URL(string: text) ?? URL(string: newIssueURL)!
    }

    /// Percent-encodes a query value: only unreserved characters stay.
    public static func encode(_ value: String) -> String {
        var allowed = CharacterSet()
        allowed.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}
