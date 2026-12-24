// No React source: the payloads every widget is drawn from, and the one
// loader both the app (to write the snapshot) and the extension (to read
// it, or to ask the server) go through. Reads only.

import Foundation

public struct WidgetData: Sendable, Hashable {
    public var meta: ProjectMeta
    /// The week holding `fetchedAt`'s "now", unfiltered.
    public var week: WeekPayload
    /// The week after, so "next" on a Sunday evening is Monday's first block.
    public var nextWeek: WeekPayload?
    public var weekStart: String
    public var fetchedAt: Date

    public init(meta: ProjectMeta, week: WeekPayload, nextWeek: WeekPayload? = nil, weekStart: String, fetchedAt: Date) {
        self.meta = meta
        self.week = week
        self.nextWeek = nextWeek
        self.weekStart = weekStart
        self.fetchedAt = fetchedAt
    }

    /// Every block of both weeks under the category view, by start.
    public func blocks(view: CategoryView = .work, zone: ViewerZone = .current) -> [NowPlaying.Block] {
        var all = NowPlaying.blocks(in: week, meta: meta, view: view, zone: zone)
        if let nextWeek {
            let seen = Set(all.map(\.id))
            all += NowPlaying.blocks(in: nextWeek, meta: meta, view: view, zone: zone).filter { !seen.contains($0.id) }
            all.sort { ($0.start, $0.id) < ($1.start, $1.id) }
        }
        return all
    }

    /// True while `now` is inside the week the budgets were fetched for.
    public func isCurrentWeek(_ now: Date, zone: ViewerZone = .current) -> Bool {
        zone.monday(of: now) == weekStart
    }

    /// True while the blocks still say something about `now`: this week,
    /// or the one after when it was fetched too.
    public func covers(_ now: Date, zone: ViewerZone = .current) -> Bool {
        let monday = zone.monday(of: now)
        return monday == weekStart || (nextWeek != nil && monday == ViewerZone.addDays(weekStart, 7))
    }

    /// The envelope rail's model: the Budgets widget draws its rows.
    public func rail(view: CategoryView = .work) -> EnvelopeRailModel {
        EnvelopeRailModel(
            envelopes: week.envelopes, supply: week.supply, meta: meta, view: view,
            weekStart: weekStart, readOnly: true, viewMode: .compact
        )
    }
}

public enum WidgetDataLoader {
    /// A widget must answer fast: a dead server costs this long, once.
    public static let timeout: TimeInterval = 4

    /// Projects, this week, next week. The same three GETs whoever asks.
    public static func load(
        api: CalendromeAPI, weekStart: String, fetchedAt: Date, needsNextWeek: Bool = true
    ) async throws -> WidgetData {
        async let projects = api.fetchProjects()
        async let week = api.fetchWeek(start: weekStart)
        // The week after is a nicety: its failure never fails the load.
        let next: WeekPayload? = needsNextWeek
            ? try? await api.fetchWeek(start: ViewerZone.addDays(weekStart, 7))
            : nil
        return WidgetData(
            meta: ProjectMeta(projects: try await projects), week: try await week, nextWeek: next,
            weekStart: weekStart, fetchedAt: fetchedAt
        )
    }

    /// Asks a server and keeps what it said: the data, and the snapshot
    /// to leave on disk.
    public static func capture(
        baseURL: URL,
        transport: (any HTTPTransport)? = nil,
        now: Date,
        zone: ViewerZone = .current
    ) async throws -> (data: WidgetData, snapshot: WidgetSnapshot) {
        let capturing = CapturingTransport(
            transport ?? URLSessionTransport(session: URLSessionTransport.makeSession(timeout: timeout))
        )
        let weekStart = zone.monday(of: now)
        let data = try await load(
            api: CalendromeAPI(baseURL: baseURL, transport: capturing), weekStart: weekStart, fetchedAt: now
        )
        let snapshot = WidgetSnapshot(
            fetchedAt: now, server: baseURL.absoluteString, weekStart: weekStart, responses: capturing.responses
        )
        return (data, snapshot)
    }

    /// The data a snapshot holds, decoded exactly as a live response is.
    public static func restore(_ snapshot: WidgetSnapshot) async throws -> WidgetData {
        let api = CalendromeAPI(
            baseURL: snapshot.serverURL ?? CalendromeAPI.baseURL(port: 0),
            transport: StoredTransport(responses: snapshot.responses)
        )
        return try await load(api: api, weekStart: snapshot.weekStart, fetchedAt: snapshot.fetchedAt)
    }

    /// What the extension does for a timeline: the snapshot on disk, then
    /// the server it names when that answers in time. Nil when there is
    /// neither: the widget asks the user to open the app.
    public static func current(
        store: WidgetSnapshotStore,
        now: Date,
        zone: ViewerZone = .current,
        transport: (any HTTPTransport)? = nil
    ) async -> WidgetData? {
        guard let snapshot = store.read() else { return nil }
        if let url = snapshot.serverURL,
           let fresh = try? await capture(baseURL: url, transport: transport, now: now, zone: zone) {
            return fresh.data
        }
        return try? await restore(snapshot)
    }
}
