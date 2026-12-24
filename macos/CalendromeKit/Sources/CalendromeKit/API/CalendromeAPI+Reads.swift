// Mirrors the reads in src/gui/app/api.ts one-to-one, plus the four GET
// routes of src/gui/server.ts the SPA has no wrapper for (marked below).

import Foundation

extension CalendromeAPI {
    /// GET /api/version: the cheap change stamp for freshness polling.
    public func fetchVersion() async throws -> VersionPayload {
        try await get("/api/version")
    }

    /// GET /api/projects: active projects.
    public func fetchProjects() async throws -> [Project] {
        try await get("/api/projects")
    }

    /// GET /api/week?start=: `start` is YYYY-MM-DD; the SPA always sends a Monday.
    /// Note the route materializes habit instances for the week, so the
    /// first read of a new week moves the version stamp once.
    public func fetchWeek(start: String) async throws -> WeekPayload {
        try await get(Self.path("/api/week", query: [("start", start)]))
    }

    /// GET /api/tasks: pending tasks, priority then due then id.
    public func fetchTasks() async throws -> TasksPayload {
        try await get("/api/tasks")
    }

    // MARK: Budget view (#106 M2)

    /// GET /api/envelopes?week=: `week` is a Monday ISO date.
    public func fetchEnvelopes(week: String) async throws -> EnvelopesPayload {
        try await get(Self.path("/api/envelopes", query: [("week", week)]))
    }

    /// GET /api/moves?week=
    public func fetchMoves(week: String) async throws -> MovesPayload {
        try await get(Self.path("/api/moves", query: [("week", week)]))
    }

    /// GET /api/supply?week=
    public func fetchSupply(week: String) async throws -> SupplyPayload {
        try await get(Self.path("/api/supply", query: [("week", week)]))
    }

    // MARK: Insights and wrapped (read-only)

    /// GET /api/insights?week=&weeks=: `weeks` is the trend length.
    public func fetchInsights(week: String, weeks: Int = 6) async throws -> InsightsPayload {
        try await get(Self.path("/api/insights", query: [("week", week), ("weeks", String(weeks))]))
    }

    /// GET /api/wrapped: one calendar year as a deck of review cards.
    /// `year` nil = the server's current local year; `category` nil = every category.
    public func fetchWrapped(year: Int?, category: String?) async throws -> WrappedPayload {
        try await get(Self.path("/api/wrapped", query: [("year", year.map(String.init)), ("category", category)]))
    }

    // MARK: Week plan

    /// GET /api/week-plan?week=
    public func fetchWeekPlan(week: String) async throws -> WeekPlanPayload {
        try await get(Self.path("/api/week-plan", query: [("week", week)]))
    }

    // MARK: Routes with no api.ts wrapper

    /// GET /api/categories. Not in api.ts.
    public func fetchCategories() async throws -> [ProjectCategory] {
        try await get("/api/categories")
    }

    /// GET /api/health: the invariant checks over the served database. Not in api.ts.
    public func fetchHealth() async throws -> HealthReport {
        try await get("/api/health")
    }

    /// GET /api/agent-tasks: agent tasks whose placement has come due.
    /// `since` / `until` are ISO bounds on the placement start; `until`
    /// defaults to the server's now. Not in api.ts.
    public func fetchAgentTasks(since: String? = nil, until: String? = nil) async throws -> AgentTasksPayload {
        try await get(Self.path("/api/agent-tasks", query: [("since", since), ("until", until)]))
    }

    /// GET /api/agent-runs: newest first, with badge counts. `reviewOpen`
    /// true narrows to finished runs the human still owes a look. Not in api.ts.
    public func fetchAgentRuns(
        taskID: Int? = nil,
        status: AgentRunStatus? = nil,
        reviewOpen: Bool? = nil,
        limit: Int? = nil
    ) async throws -> AgentRunsPayload {
        try await get(Self.path("/api/agent-runs", query: [
            ("task_id", taskID.map(String.init)),
            ("status", status?.rawValue),
            ("review_open", reviewOpen.map { $0 ? "1" : "0" }),
            ("limit", limit.map(String.init)),
        ]))
    }
}
