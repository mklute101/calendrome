// Route -> response model, one row per route of src/gui/server.ts. Lets a
// recorded response be checked against its model knowing only the request.

import Foundation
import Testing
@testable import CalendromeKit

enum RouteTypes {
    struct Unknown: Error, CustomStringConvertible {
        var route: String
        var description: String { "no model registered for \(route)" }
    }

    /// The model type a 200 from `method path` decodes into.
    static func model(method: String, path: String) throws -> any (Codable & Sendable).Type {
        let bare = String(path.split(separator: "?", omittingEmptySubsequences: false)[0])
        // Numeric segments are ids.
        let shape = bare.split(separator: "/").map { Int($0) == nil ? String($0) : ":id" }.joined(separator: "/")
        switch (method, shape) {
        case ("GET", "api/version"): return VersionPayload.self
        case ("GET", "api/health"): return HealthReport.self
        case ("GET", "api/projects"): return [Project].self
        case ("GET", "api/categories"): return [ProjectCategory].self
        case ("GET", "api/week"): return WeekPayload.self
        case ("GET", "api/tasks"): return TasksPayload.self
        case ("GET", "api/envelopes"): return EnvelopesPayload.self
        case ("GET", "api/moves"): return MovesPayload.self
        case ("GET", "api/supply"): return SupplyPayload.self
        case ("GET", "api/insights"): return InsightsPayload.self
        case ("GET", "api/wrapped"): return WrappedPayload.self
        case ("GET", "api/week-plan"): return WeekPlanPayload.self
        case ("GET", "api/agent-tasks"): return AgentTasksPayload.self
        case ("GET", "api/agent-runs"): return AgentRunsPayload.self
        case ("POST", "api/placements"): return PlaceTaskResult.self
        case ("POST", "api/goal-blocks"), ("POST", "api/blocks"): return PlaceBlockResult.self
        case ("POST", "api/placements/:id/move"): return MovePlacementResult.self
        case ("POST", "api/placements/:id/confirm"): return ConfirmPlacementResult.self
        case ("POST", "api/placements/:id/skip"): return SkipPlacementResult.self
        case ("POST", "api/tasks/:id/unplace"): return UnplaceTaskResult.self
        case ("POST", "api/tasks/:id/complete"), ("POST", "api/tasks/:id/reopen"), ("POST", "api/tasks/:id/snooze"):
            return TaskResult.self
        case ("POST", "api/habit-instances"): return PlaceHabitInstanceResult.self
        case ("POST", "api/habit-instances/:id/complete"), ("POST", "api/habit-instances/:id/skip"),
             ("POST", "api/habit-instances/:id/reopen"):
            return HabitInstanceResult.self
        case ("POST", "api/habit-instances/:id/unplace"): return UnplaceHabitInstanceResult.self
        case ("POST", "api/habit-instances/:id/move"): return MoveHabitInstanceResult.self
        case ("POST", "api/assign"): return AssignEnvelopeResult.self
        case ("POST", "api/pull"): return PullEnvelopeResult.self
        case ("POST", "api/week-mode"): return WeekModeResult.self
        case ("POST", "api/week-lock"): return WeekLockResult.self
        case ("POST", "api/envelope-snooze"): return SnoozeEnvelopeResult.self
        case ("POST", "api/envelope-unsnooze"): return UnsnoozeEnvelopeResult.self
        default: throw Unknown(route: "\(method) /\(shape)")
        }
    }

    /// Every route the table knows, for the coverage check against server.ts.
    static let routes: [(method: String, path: String)] = [
        ("GET", "/api/version"), ("GET", "/api/health"), ("GET", "/api/projects"), ("GET", "/api/categories"),
        ("GET", "/api/week"), ("GET", "/api/tasks"), ("GET", "/api/envelopes"), ("GET", "/api/moves"),
        ("GET", "/api/supply"), ("GET", "/api/insights"), ("GET", "/api/wrapped"), ("GET", "/api/week-plan"),
        ("GET", "/api/agent-tasks"), ("GET", "/api/agent-runs"),
        ("POST", "/api/placements"), ("POST", "/api/goal-blocks"), ("POST", "/api/placements/1/move"),
        ("POST", "/api/placements/1/confirm"), ("POST", "/api/placements/1/skip"), ("POST", "/api/tasks/1/unplace"),
        ("POST", "/api/tasks/1/complete"), ("POST", "/api/tasks/1/reopen"), ("POST", "/api/tasks/1/snooze"),
        ("POST", "/api/habit-instances/1/complete"), ("POST", "/api/habit-instances/1/skip"),
        ("POST", "/api/habit-instances"), ("POST", "/api/habit-instances/1/unplace"),
        ("POST", "/api/habit-instances/1/move"), ("POST", "/api/habit-instances/1/reopen"),
        ("POST", "/api/assign"), ("POST", "/api/pull"), ("POST", "/api/week-mode"), ("POST", "/api/week-lock"),
        ("POST", "/api/envelope-snooze"), ("POST", "/api/envelope-unsnooze"), ("POST", "/api/blocks"),
    ]

    /// Decodes `body` as the route's model. With `exact`, also requires the
    /// re-encoded value to match key for key (nulls aside). Returns a
    /// description of the first problem, nil when clean.
    static func problem(method: String, path: String, body: Data, exact: Bool = true) -> String? {
        do {
            let type = try model(method: method, path: path)
            let value = try JSONDecoder().decode(type, from: body)
            guard exact else { return nil }
            let original = try JSON(data: body).strippingNulls
            let kept = try JSON(encoding: value).strippingNulls
            return JSON.firstDifference(original, kept).map { "does not round-trip: \($0)" }
        } catch let error as Unknown {
            return error.description
        } catch {
            return CalendromeAPI.describe(error)
        }
    }
}
