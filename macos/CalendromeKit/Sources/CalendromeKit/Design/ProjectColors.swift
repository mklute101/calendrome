// Port of src/gui/app/lib/colors.ts and the ProjectMeta type of types.ts.

import Foundation

/// What the views need to know about a project: name, dot colour, category.
public struct ProjectMetaEntry: Sendable, Hashable {
    public var name: String
    /// A CSS colour string as stored on the project, or a palette hex.
    public var color: String
    public var categoryID: String

    public init(name: String, color: String, categoryID: String = "work") {
        self.name = name
        self.color = color
        self.categoryID = categoryID
    }
}

/// projectId -> {name, color, category_id}, built from /api/projects.
public struct ProjectMeta: Sendable, Hashable {
    public var entries: [String: ProjectMetaEntry]

    public init(_ entries: [String: ProjectMetaEntry] = [:]) {
        self.entries = entries
    }

    /// `buildProjectMeta`: a project without a colour takes the palette slot
    /// of its position in the list; a missing category reads as work.
    public init(projects: [Project]) {
        var entries: [String: ProjectMetaEntry] = [:]
        for (index, project) in projects.enumerated() {
            let stored = project.color ?? ""
            let category = project.categoryID ?? ""
            entries[project.id] = ProjectMetaEntry(
                name: project.name,
                color: stored.isEmpty ? ProjectPalette.colors[index % ProjectPalette.colors.count] : stored,
                categoryID: category.isEmpty ? ProjectMeta.defaultCategory : category
            )
        }
        self.entries = entries
    }

    /// The category a project with no metadata is filed under.
    public static let defaultCategory = "work"

    public subscript(projectID: String) -> ProjectMetaEntry? {
        entries[projectID]
    }

    /// `meta[id]?.category_id ?? 'work'`
    public func category(of projectID: String) -> String {
        entries[projectID]?.categoryID ?? Self.defaultCategory
    }

    /// `meta[id]?.name`, falling back to the id.
    public func name(of projectID: String) -> String {
        let name = entries[projectID]?.name ?? ""
        return name.isEmpty ? projectID : name
    }

    /// `colorOf`: the project's dot colour, grey when unassigned or unknown.
    public func color(of projectID: String?) -> String {
        guard let projectID, !projectID.isEmpty else { return ProjectPalette.unassigned }
        return entries[projectID]?.color ?? ProjectPalette.unassigned
    }

    /// The colour the task rows and drag ghosts use: `meta[id]?.color || '#58a6ff'`.
    public func rowColor(of projectID: String) -> String {
        let color = entries[projectID]?.color ?? ""
        return color.isEmpty ? ProjectPalette.rowFallback : color
    }
}

public enum ProjectPalette {
    /// `PALETTE`
    public static let colors = [
        "#58a6ff", "#3fb950", "#d29922", "#f85149", "#bc8cff",
        "#79c0ff", "#56d364", "#e3b341", "#ff7b72", "#d2a8ff",
    ]

    /// `UNASSIGNED_COLOR`
    public static let unassigned = "#8b949e"

    /// The literal fallback in TaskRow.tsx and WeekView.tsx.
    public static let rowFallback = "#58a6ff"
}
