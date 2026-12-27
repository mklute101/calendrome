// No React source: first-run onboarding as state. The steps a launch
// shows depend on what is already true (the server is up, notifications
// are allowed), and the summary is read from the API, never invented.

import Foundation
import Observation
import CalendromeKit

public enum OnboardingStep: String, Sendable, Hashable, CaseIterable, Identifiable {
    case welcome, database, server, setup, notifications, claude, handoff
    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .welcome: "calendar.day.timeline.left"
        case .database: "externaldrive"
        case .server: "bolt.horizontal.circle"
        case .setup: "square.stack.3d.up"
        case .notifications: "bell.badge"
        case .claude: "link"
        case .handoff: "sparkles"
        }
    }
}

public enum OnboardingFlow {
    /// The steps worth showing. A server that already answers and
    /// notifications that are already allowed are not asked about again.
    /// The database is asked about once: when nothing was ever chosen
    /// and the app brings its own server (a checkout runs on its own file).
    public static func steps(
        serverReady: Bool, notifications: NotificationAuthorization, databaseNeeded: Bool = false
    ) -> [OnboardingStep] {
        OnboardingStep.allCases.filter { step in
            switch step {
            case .database: databaseNeeded
            case .server: !serverReady
            case .notifications: notifications != .authorized
            default: true
            }
        }
    }

    public static func step(after step: OnboardingStep, in steps: [OnboardingStep]) -> OnboardingStep? {
        guard let index = steps.firstIndex(of: step), index + 1 < steps.count else { return nil }
        return steps[index + 1]
    }

    public static func step(before step: OnboardingStep, in steps: [OnboardingStep]) -> OnboardingStep? {
        guard let index = steps.firstIndex(of: step), index > 0 else { return nil }
        return steps[index - 1]
    }
}

/// What the database already holds, as the setup step lists it.
public struct OnboardingSummary: Sendable, Hashable {
    public struct Category: Sendable, Hashable, Identifiable {
        public var id: String
        public var name: String
        /// "Weekdays, 09:00 to 17:00"
        public var window: String
        public var projectCount: Int
    }

    public struct ProjectChip: Sendable, Hashable, Identifiable {
        public var id: String
        public var name: String
        public var color: String
    }

    public static let maxProjects = 8

    public var categories: [Category]
    public var projects: [ProjectChip]
    /// Projects past `maxProjects`.
    public var moreProjects: Int
    public var envelopeLine: String
    /// No project at all: a fresh database (categories are seeded).
    public var isEmpty: Bool

    public init(categories: [ProjectCategory], projects: [Project], envelopes: [BudgetEnvelope], meta: ProjectMeta) {
        let active = projects.filter { $0.active != 0 }
        self.categories = categories
            .sorted { ($0.displayOrder, $0.name) < ($1.displayOrder, $1.name) }
            .map { category in
                Category(
                    id: category.id, name: category.name,
                    window: Self.windowLine(category.defaultWindow),
                    projectCount: active.filter { $0.categoryID == category.id }.count
                )
            }
        self.projects = active.prefix(Self.maxProjects).map {
            ProjectChip(id: $0.id, name: $0.name, color: meta.color(of: $0.id))
        }
        moreProjects = max(0, active.count - Self.maxProjects)
        envelopeLine = ShellCopy.Onboarding.envelopeSummary(
            projects: envelopes.filter { $0.envelopeType == .project && $0.assigned != nil }.count,
            goals: envelopes.filter { $0.envelopeType == .goal }.count,
            habits: envelopes.filter { $0.envelopeType == .habit }.count
        )
        isEmpty = active.isEmpty
    }

    static let dayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    /// 0 = Sunday, as the server's windows count.
    static func daysLine(_ days: [Int]) -> String {
        let set = Set(days.filter { (0...6).contains($0) })
        if set.count == 7 { return "Every day" }
        if set == [1, 2, 3, 4, 5] { return "Weekdays" }
        if set == [0, 6] { return "Weekends" }
        // Monday first, Sunday last.
        return [1, 2, 3, 4, 5, 6, 0].filter(set.contains).map { dayNames[$0] }.joined(separator: " ")
    }

    static func windowLine(_ window: CategoryWindow?) -> String {
        guard let window, !window.days.isEmpty else { return ShellCopy.Onboarding.windowNone }
        return ShellCopy.Onboarding.window(daysLine(window.days), window.start, window.end)
    }
}

/// The answer to "start fresh, or use a database you already have".
public enum DatabaseChoice: Sendable, Hashable {
    /// The default file in Application Support.
    case fresh
    /// A file the user picked.
    case existing(String)
    /// A server was already running: use what it has open.
    case running(String)
}

public enum ClaudeLookup: Sendable, Hashable {
    case looking
    case found(String)
    case missing
}

@MainActor
@Observable
public final class OnboardingModel {
    public enum Handoff: Sendable, Hashable { case onboard, plan, show }

    public var step: OnboardingStep = .welcome
    public var steps: [OnboardingStep] = OnboardingStep.allCases
    /// True when the last move went backwards (the transition's direction).
    public private(set) var movedBack = false
    public var claudeDirectory: URL
    public var claude: ClaudeLookup = .looking
    public var databaseChoice: DatabaseChoice = .fresh
    /// Onboarding had already been finished when this run began (Help >
    /// Replay Onboarding): the welcome speaks to someone who knows the app.
    public private(set) var isReplay = false
    /// The answer to the notification step, once given this run.
    public private(set) var notificationAnswer: Bool?

    @ObservationIgnored private weak var context: AppContext?
    @ObservationIgnored weak var services: ShellServices?
    @ObservationIgnored private let locateClaude: @Sendable (String) async -> String?

    init(context: AppContext, locateClaude: @escaping @Sendable (String) async -> String?) {
        self.context = context
        self.locateClaude = locateClaude
        claudeDirectory = context.endpoint.claudeDirectory
    }

    // MARK: Reading

    public var index: Int { steps.firstIndex(of: step) ?? 0 }
    public var canGoBack: Bool { index > 0 }
    public var isLast: Bool { step == steps.last }

    public var summary: OnboardingSummary? {
        guard let store = context?.store,
              let categories = store.categories.value, let projects = store.projects.value
        else { return nil }
        return OnboardingSummary(
            categories: categories, projects: projects,
            envelopes: store.envelopes.value?.envelopes ?? [], meta: store.meta
        )
    }

    /// True when the setup step could not read anything.
    public var summaryUnavailable: Bool {
        guard let store = context?.store else { return true }
        return summary == nil && (store.categories.error != nil || store.projects.error != nil || !store.reachability.isUp)
            && !store.categories.isLoading
    }

    public var claudeDirectoryExists: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: claudeDirectory.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    // MARK: Moving

    /// The sheet appeared: start from the top and look at what exists.
    public func begin() {
        guard let context else { return }
        step = .welcome
        steps = OnboardingStep.allCases
        isReplay = context.prefs.onboarded
        movedBack = false
        notificationAnswer = nil
        claudeDirectory = context.endpoint.claudeDirectory
        databaseChoice = services?.supervisor.state.database.map(DatabaseChoice.running) ?? .fresh
        Task { await services?.claude.refresh() }
        Task {
            await services?.notifications.refreshAuthorization()
            await loadSummary()
        }
        Task { await lookUpClaude() }
    }

    public func advance() {
        guard let context else { return }
        if step == .welcome {
            // Decide once, on the way in, so a step never vanishes under the pointer.
            steps = OnboardingFlow.steps(
                serverReady: services?.supervisor.state.isUsable ?? context.store.reachability.isUp,
                notifications: services?.notifications.authorization ?? .notDetermined,
                databaseNeeded: databaseNeeded
            )
            databaseChoice = services?.supervisor.state.database.map(DatabaseChoice.running) ?? databaseChoice
        }
        if step == .database {
            guard canLeaveDatabase else { return }
            applyDatabaseChoice()
        }
        guard let next = OnboardingFlow.step(after: step, in: steps) else { return }
        movedBack = false
        step = next
        if next == .setup { Task { await loadSummary() } }
        if next == .server { Task { await context.supervisor.ensureRunning() } }
    }

    /// Nothing chosen yet and the server is the one inside the app.
    public var databaseNeeded: Bool {
        guard let context, let supervisor = services?.supervisor else { return false }
        return context.endpoint.databaseOrigin == .fallback && supervisor.source?.isBundled == true
    }

    /// Where "start fresh" would put the file; nil when this launch has nowhere.
    public var freshDatabase: String? { previewFresh ?? services?.supervisor.support?.defaultDatabase.path }
    /// A snapshot's stand-in for the Application Support path.
    @ObservationIgnored var previewFresh: String?

    public var freshDatabaseExists: Bool {
        freshDatabase.map { FileManager.default.fileExists(atPath: $0) } ?? false
    }

    /// False while the choice names nothing usable.
    public var canLeaveDatabase: Bool {
        switch databaseChoice {
        case .fresh: freshDatabase != nil
        case .existing(let path): FileManager.default.fileExists(atPath: path)
        case .running: true
        }
    }

    /// Names the file to the server. Nothing is copied, moved or created here.
    private func applyDatabaseChoice() {
        guard let context, let supervisor = services?.supervisor else { return }
        let path: String? = switch databaseChoice {
        case .fresh: freshDatabase
        case .existing(let path), .running(let path): path
        }
        guard let path else { return }
        // Set before the server step asks for the server.
        context.endpoint.chooseDatabase(path, prefs: context.prefs)
        Task { await supervisor.chooseDatabase(path) }
    }

    public func back() {
        guard let previous = OnboardingFlow.step(before: step, in: steps) else { return }
        movedBack = true
        step = previous
    }

    func loadSummary() async {
        guard let store = context?.store else { return }
        await store.load([.projects, .categories, .envelopes])
    }

    func lookUpClaude() async {
        guard let context else { return }
        claude = .looking
        let path = await locateClaude(context.endpoint.claudeCommand)
        claude = path.map(ClaudeLookup.found) ?? .missing
    }

    // MARK: Acting

    public func retryServer() {
        Task {
            await context?.supervisor.ensureRunning()
            await loadSummary()
        }
    }

    /// The repository folder was picked on the server step.
    public func setRepository(_ url: URL) {
        guard let context else { return }
        context.endpoint.repoDirectory = url
        context.endpoint.save(to: context.prefs)
        retryServer()
    }

    public func requestNotifications() {
        Task {
            let granted = await services?.notifications.requestPermission() ?? false
            notificationAnswer = granted
            if granted { advance() }
        }
    }

    public func finish(_ handoff: Handoff) {
        guard let context else { return }
        if claudeDirectoryExists {
            context.endpoint.claudeDirectory = claudeDirectory
            context.endpoint.save(to: context.prefs)
        }
        context.layout.completeOnboarding()
        context.router.go(.timeline)
        startWaitingServer()
        // Without the plugin a skill has nowhere to land: just the week.
        guard services?.claude.blocksSkills != true else { return }
        switch handoff {
        case .onboard: services?.openClaude(prompt: ShellCopy.Onboarding.onboardPrompt)
        case .plan: services?.openClaude(prompt: ShellCopy.Onboarding.weekPrompt)
        case .show: break
        }
    }

    /// Skip Setup: remember that it ran, change nothing else.
    /// Leaves from any step. A Claude folder the user picked on the way
    /// is kept; nothing else changes and no session is started.
    public func skip() {
        guard let context else { return }
        if claudeDirectory != context.endpoint.claudeDirectory, claudeDirectoryExists {
            context.endpoint.claudeDirectory = claudeDirectory
            context.endpoint.save(to: context.prefs)
        }
        context.layout.completeOnboarding()
        startWaitingServer()
    }

    /// Setup ended without the database step: the server starts on the default.
    private func startWaitingServer() {
        guard let context, services?.supervisor.state == .waitingForSetup else { return }
        Task { await context.supervisor.ensureRunning() }
    }
}
