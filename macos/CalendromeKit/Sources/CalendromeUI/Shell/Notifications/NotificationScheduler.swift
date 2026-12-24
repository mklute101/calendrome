// No React source: keeps the system's pending notifications equal to
// `NotificationPlanner.plan`, and runs the action a banner's button asks
// for, window open or not.

import Foundation
import Observation
@preconcurrency import UserNotifications
import CalendromeKit

public enum NotificationAuthorization: String, Sendable, Hashable {
    case notDetermined, denied, authorized
}

/// The slice of UNUserNotificationCenter the scheduler uses. Tests,
/// snapshots and sandboxed launches get `RecordingNotificationClient`,
/// which never reaches the system.
public protocol NotificationClient: Sendable {
    func authorization() async -> NotificationAuthorization
    func requestAuthorization() async -> Bool
    func pending() async -> [PendingNotification]
    /// - Parameter delay: seconds from the real "now" until it fires.
    func add(_ notification: PlannedNotification, delay: TimeInterval) async
    func remove(ids: [String]) async
}

public actor RecordingNotificationClient: NotificationClient {
    public private(set) var held: [String: PlannedNotification] = [:]
    public private(set) var state: NotificationAuthorization
    public private(set) var requests = 0
    private let grants: Bool

    public init(state: NotificationAuthorization = .notDetermined, grants: Bool = true) {
        self.state = state
        self.grants = grants
    }

    public func authorization() -> NotificationAuthorization { state }
    public func requestAuthorization() -> Bool {
        requests += 1
        state = grants ? .authorized : .denied
        return grants
    }
    public func pending() -> [PendingNotification] {
        held.values.map { PendingNotification(id: $0.id, signature: $0.signature) }
    }
    public func add(_ notification: PlannedNotification, delay: TimeInterval) {
        held[notification.id] = notification
    }
    public func remove(ids: [String]) {
        for id in ids { held[id] = nil }
    }
    public func ids() -> [String] { held.keys.sorted() }
}

@MainActor
@Observable
public final class NotificationScheduler {
    public private(set) var authorization: NotificationAuthorization = .notDetermined
    /// The last desired set: what Settings shows as "next up".
    public private(set) var planned: [PlannedNotification] = []
    public var settings: NotificationSettings {
        didSet {
            guard settings != oldValue else { return }
            if let prefs = context?.prefs { settings.save(to: prefs) }
            requestSync()
        }
    }
    /// True when notifications really reach the system.
    public let isLive: Bool

    @ObservationIgnored public let client: any NotificationClient
    @ObservationIgnored private weak var context: AppContext?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var syncing = false
    @ObservationIgnored private var needsSync = false
    /// Brings the main window forward for "Open".
    @ObservationIgnored public var showMainWindow: @MainActor () -> Void = {}

    public init(context: AppContext, client: any NotificationClient, isLive: Bool) {
        self.context = context
        self.client = client
        self.isLive = isLive
        settings = NotificationSettings(prefs: context.prefs)
    }

    /// Begins following the week. Idempotent.
    public func start() {
        guard !started, let context else { return }
        started = true
        // Today's week must stay loaded whatever route is showing.
        context.store.require(.currentWeek)
        observe()
        requestSync()
    }

    private func observe() {
        guard let context else { return }
        withObservationTracking {
            _ = context.store.todayWeek
            _ = context.store.meta
            _ = context.store.categoryView
            _ = context.clock.today
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.requestSync()
                self?.observe()
            }
        }
    }

    public func requestSync() {
        needsSync = true
        guard !syncing else { return }
        Task { await drain() }
    }

    private func drain() async {
        syncing = true
        while needsSync {
            needsSync = false
            await sync()
        }
        syncing = false
    }

    /// The desired set for the store's current state.
    public func desired() -> [PlannedNotification] {
        guard let context, let week = context.store.todayWeek else { return [] }
        let store = context.store
        let blocks = NowPlaying.blocks(in: week, meta: store.meta, view: store.categoryView, zone: store.zone)
        return NotificationPlanner.plan(blocks: blocks, now: liveNow(context), settings: settings, zone: store.zone)
    }

    /// The clock's source, not `clock.now`: that one moves on the minute
    /// tick and is up to 59 s old, while a notification's delay counts
    /// from the real now. (The source still honours `CALENDROME_APP_NOW`.)
    private func liveNow(_ context: AppContext) -> Date {
        context.clock.source.now()
    }

    /// One reconcile: plan, diff against pending, apply.
    public func sync() async {
        guard let context else { return }
        authorization = await client.authorization()
        // Until the payload is in, leave what is pending alone.
        // (Projects too: without them the category view cannot tell a
        // personal block from a work one.)
        let loaded = context.store.todayWeek != nil && context.store.projects.value != nil
        guard loaded || !settings.enabled else { return }
        let desired = authorization == .authorized ? desired() : []
        planned = desired
        let diff = NotificationPlanner.diff(desired: desired, pending: await client.pending())
        guard !diff.isEmpty else { return }
        if !diff.remove.isEmpty { await client.remove(ids: diff.remove) }
        let now = liveNow(context)
        for notification in diff.add {
            await client.add(notification, delay: max(1, notification.fireDate.timeIntervalSince(now)))
        }
        AppLog.debug("notifications: +\(diff.add.count) -\(diff.remove.count), \(desired.count) pending\(isLive ? "" : " (recorded, not posted)")")
    }

    public func refreshAuthorization() async {
        authorization = await client.authorization()
    }

    /// Asks once; the system remembers the answer.
    @discardableResult
    public func requestPermission() async -> Bool {
        let granted = await client.requestAuthorization()
        authorization = await client.authorization()
        requestSync()
        return granted
    }

    /// Cancels everything this app scheduled (quit of a test launch, "off").
    public func cancelAll() async {
        let ids = await client.pending().map(\.id)
        await client.remove(ids: ids)
        planned = []
    }

    // MARK: A banner's button

    /// - Parameters:
    ///   - actionID: nil when the banner itself was clicked.
    public func handle(actionID: String?, blockID: String, title: String, body: String, categoryID: String) async {
        guard let context else { return }
        let store = context.store
        if store.todayWeek == nil { await store.load(.currentWeek) }
        let action = actionID.flatMap(NotificationAction.init(rawValue:))
        let effect = NotificationResponder.effect(action: action, blockID: blockID, week: store.todayWeek, zone: store.zone)
        AppLog.debug("notifications: \(actionID ?? "tap") on \(blockID) -> \(effect)")
        switch effect {
        case .run(let plan):
            // A destructive action shows its Undo toast where the user
            // can reach it: the main window, brought forward.
            if action?.isDestructive == true { showMainWindow() }
            _ = await store.run(plan)
        case .snooze:
            let original = PlannedNotification(
                id: blockID, fireDate: context.clock.now, title: title, body: body,
                category: NotificationCategory(rawValue: categoryID) ?? .meeting, blockID: blockID, moment: .snooze
            )
            let snoozed = NotificationPlanner.snoozed(original, now: context.clock.now)
            await client.add(snoozed, delay: Double(NotificationAction.snoozeMinutes) * 60)
        case .open(let week):
            if let week { store.setWeek(week) }
            context.router.go(.timeline)
            showMainWindow()
        case .stale:
            context.toasts.info(ShellCopy.Notifications.staleToast)
        }
    }
}

// MARK: The system

/// UNUserNotificationCenter needs an app bundle; only the built app, on
/// an unsandboxed launch, constructs this.
public final class SystemNotificationClient: NSObject, NotificationClient, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let signatureKey = "calendrome.signature"
    static let blockKey = "calendrome.block"

    private let center: UNUserNotificationCenter
    /// (action id or nil, block id, title, body, category id)
    private let onResponse: @Sendable (String?, String, String, String, String) async -> Void

    public init(onResponse: @escaping @Sendable (String?, String, String, String, String) async -> Void) {
        center = UNUserNotificationCenter.current()
        self.onResponse = onResponse
        super.init()
        center.delegate = self
        center.setNotificationCategories(Set(NotificationCategory.allCases.map(Self.category)))
    }

    static func category(_ category: NotificationCategory) -> UNNotificationCategory {
        UNNotificationCategory(
            identifier: category.rawValue,
            actions: category.actions.map { action in
                var options: UNNotificationActionOptions = []
                if action.opensApp { options.insert(.foreground) }
                if action.isDestructive { options.insert(.destructive) }
                return UNNotificationAction(identifier: action.rawValue, title: action.title, options: options)
            },
            intentIdentifiers: []
        )
    }

    public func authorization() async -> NotificationAuthorization {
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional: .authorized
        case .denied: .denied
        default: .notDetermined
        }
    }

    public func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    public func pending() async -> [PendingNotification] {
        await center.pendingNotificationRequests().map {
            PendingNotification(id: $0.identifier, signature: $0.content.userInfo[Self.signatureKey] as? String ?? "")
        }
    }

    public func add(_ notification: PlannedNotification, delay: TimeInterval) async {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.sound = .default
        content.categoryIdentifier = notification.category.rawValue
        content.threadIdentifier = notification.blockID
        content.interruptionLevel = .timeSensitive
        content.userInfo = [Self.signatureKey: notification.signature, Self.blockKey: notification.blockID]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, delay), repeats: false)
        try? await center.add(UNNotificationRequest(identifier: notification.id, content: content, trigger: trigger))
    }

    public func remove(ids: [String]) async {
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    // The app is frontmost: still show it.
    public func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    public func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let content = response.notification.request.content
        guard let block = content.userInfo[Self.blockKey] as? String else { return }
        let action: String? = switch response.actionIdentifier {
        case UNNotificationDefaultActionIdentifier: nil
        case UNNotificationDismissActionIdentifier: "dismiss"
        default: response.actionIdentifier
        }
        guard action != "dismiss" else { return }
        await onResponse(action, block, content.title, content.body, content.categoryIdentifier)
    }
}
