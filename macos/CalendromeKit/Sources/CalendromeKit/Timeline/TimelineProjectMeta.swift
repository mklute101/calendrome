// Port of src/gui/app/lib/colors.ts (PALETTE, buildProjectMeta, colorOf)
// and the `ProjectMeta` record in src/gui/app/types.ts. Colours stay the
// server's hex strings; the view turns them into its own colour type.

import Foundation

/// projectId -> {name, color, category_id}, built from `/api/projects`.
public struct TimelineProjectMeta: Sendable, Hashable {
    public struct Entry: Sendable, Hashable {
        public var name: String
        public var color: String
        public var categoryID: String

        public init(name: String, color: String, categoryID: String) {
            self.name = name
            self.color = color
            self.categoryID = categoryID
        }
    }

    public static let palette = [
        "#58a6ff", "#3fb950", "#d29922", "#f85149", "#bc8cff",
        "#79c0ff", "#56d364", "#e3b341", "#ff7b72", "#d2a8ff",
    ]
    public static let unassignedColor = "#8b949e"
    /// WeekView.tsx: the colour of a panel or rail drag whose project is unknown.
    public static let dragFallbackColor = "#58a6ff"

    public var entries: [String: Entry]

    public init(entries: [String: Entry] = [:]) {
        self.entries = entries
    }

    /// colors.ts `buildProjectMeta`: an empty colour takes the palette slot
    /// of the project's position; a missing category reads as `work`.
    public init(projects: [Project]) {
        var out: [String: Entry] = [:]
        for (i, p) in projects.enumerated() {
            let color = (p.color?.isEmpty == false ? p.color : nil) ?? Self.palette[i % Self.palette.count]
            let category = (p.categoryID?.isEmpty == false ? p.categoryID : nil) ?? "work"
            out[p.id] = Entry(name: p.name, color: color, categoryID: category)
        }
        entries = out
    }

    public subscript(projectID: String) -> Entry? { entries[projectID] }

    /// colors.ts `colorOf`: no project, or an unknown one, is grey.
    public func color(of projectID: String?) -> String {
        guard let projectID, !projectID.isEmpty else { return Self.unassignedColor }
        return entries[projectID]?.color ?? Self.unassignedColor
    }

    /// The colour a panel or rail row drags with.
    public func dragColor(of projectID: String) -> String {
        entries[projectID]?.color ?? Self.dragFallbackColor
    }

    /// The category a project shows under; unknown projects read as `work`.
    public func categoryID(of projectID: String) -> String {
        entries[projectID]?.categoryID ?? "work"
    }
}
