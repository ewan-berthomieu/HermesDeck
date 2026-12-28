import BackgroundTasks
import Foundation
import HermesDeckCore
import UIKit
import UserNotifications

// MARK: - Swift 6 Safe UNUserNotificationCenterDelegate Proxy

private final class SendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

private final class NotificationDelegateProxy: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    var onWillPresent: (@MainActor @Sendable (AgentNotificationDTO?) -> UNNotificationPresentationOptions)?
    var onResponse: (@MainActor @Sendable (String, AgentNotificationDTO?, String?) -> Void)?

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        let dto = NotificationInboxManager.decodeDTO(from: notification.request.content.userInfo)
        let box = SendableBox(completionHandler)
        Task { @MainActor in
            let opts = self.onWillPresent?(dto) ?? [.banner, .sound, .badge]
            box.value(opts)
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let actionId = response.actionIdentifier
        let userText = (response as? UNTextInputNotificationResponse)?.userText
        let dto = NotificationInboxManager.decodeDTO(from: response.notification.request.content.userInfo)
        let box = SendableBox(completionHandler)
        Task { @MainActor in
            self.onResponse?(actionId, dto, userText)
            box.value()
        }
    }
}

// MARK: - Proactive Local Notification Inbox Manager (Zero Home Assistant)

@MainActor
final class NotificationInboxManager: ObservableObject {
    nonisolated static let refreshTaskIdentifier = "com.hermesdeck.ios.refresh"
    nonisolated static let categoryIdentifier = "HERMES_AGENT_ALERT"
    nonisolated static let actionReply = "HERMES_REPLY"
    nonisolated static let actionDeepDive = "HERMES_DEEP_DIVE"
    nonisolated static let actionArchive = "HERMES_ARCHIVE"
    nonisolated private static let lastDeliveredKey = "hd_last_local_notif_id"
    nonisolated private static let payloadUserInfoKey = "hermes_notification_json"

    @Published var notifications: [AgentNotificationDTO] = []
    @Published var unreadCount: Int = 0
    @Published var activeBanner: AgentNotificationDTO?
    @Published var authStatus: UNAuthorizationStatus = .notDetermined
    @Published var isLoading = false

    var onActionReply: ((AgentNotificationDTO, String) -> Void)?
    var onActionDeepDive: ((AgentNotificationDTO) -> Void)?
    var onActionOpen: ((AgentNotificationDTO) -> Void)?
    var onActionArchive: ((AgentNotificationDTO) -> Void)?

    private let delegateProxy = NotificationDelegateProxy()
    private var bannerDismissTask: Task<Void, Never>?
    private var isConfigured = false

    private var lastDeliveredLocalId: Int {
        get { UserDefaults.standard.integer(forKey: Self.lastDeliveredKey) }
        set {
            let current = UserDefaults.standard.integer(forKey: Self.lastDeliveredKey)
            if newValue > current {
                UserDefaults.standard.set(newValue, forKey: Self.lastDeliveredKey)
            }
        }
    }

    func configureAndRequestAuthorization() {
        let center = UNUserNotificationCenter.current()
        if !isConfigured {
            isConfigured = true
            delegateProxy.onWillPresent = { [weak self] dto in
                guard let self else { return [.banner, .sound, .badge] }
                if let dto {
                    self.upsertLocal(dto)
                    if UIApplication.shared.applicationState == .active {
                        self.showBanner(dto)
                        return []
                    }
                }
                return [.banner, .sound, .badge]
            }
            delegateProxy.onResponse = { [weak self] actionId, dto, userText in
                guard let self, let dto else { return }
                self.handleNotificationAction(actionId: actionId, dto: dto, userText: userText)
            }
            center.delegate = delegateProxy

            let replyAction = UNTextInputNotificationAction(
                identifier: Self.actionReply,
                title: "Répondre",
                options: [.foreground],
                textInputButtonTitle: "Envoyer",
                textInputPlaceholder: "Répondre à Hermes…"
            )
            let deepDiveAction = UNNotificationAction(
                identifier: Self.actionDeepDive,
                title: "Approfondir",
                options: [.foreground]
            )
            let archiveAction = UNNotificationAction(
                identifier: Self.actionArchive,
                title: "Archiver",
                options: [.destructive]
            )
            let category = UNNotificationCategory(
                identifier: Self.categoryIdentifier,
                actions: [replyAction, deepDiveAction, archiveAction],
                intentIdentifiers: [],
                options: []
            )
            center.setNotificationCategories([category])
        }

        refreshAuthStatus()
    }

    func requestAuthorizationPrompt() async {
        let center = UNUserNotificationCenter.current()
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        refreshAuthStatus()
    }

    func refreshAuthStatus() {
        let center = UNUserNotificationCenter.current()
        Self.fetchAuthorizationStatus(center) { [weak self] status in
            Task { @MainActor in
                guard let self else { return }
                self.authStatus = status
                if status == .notDetermined {
                    await self.requestAuthorizationPrompt()
                }
            }
        }
    }

    func handleLiveNotification(_ notif: AgentNotificationDTO) {
        upsertLocal(notif)
        lastDeliveredLocalId = notif.id

        if UIApplication.shared.applicationState == .active {
            showBanner(notif)
            IOSHaptics.light()
        } else {
            Self.scheduleLocalNotification(notif)
        }
    }

    func refresh(using connection: ConnectionManager, scheduleLocalForNew: Bool = false) async {
        guard connection.isPaired, let client = connection.client else { return }
        if !isLoading { isLoading = true }
        defer { isLoading = false }

        do {
            let list = try await client.fetchNotifications(includeArchived: false, limit: 80)
            let previousLast = lastDeliveredLocalId
            notifications = list
            recomputeUnreadAndBadge()

            if scheduleLocalForNew || UIApplication.shared.applicationState != .active {
                let unseen = list
                    .filter { $0.isUnread && $0.id > previousLast }
                    .sorted { $0.id < $1.id }
                for item in unseen.suffix(5) {
                    Self.scheduleLocalNotification(item)
                }
            }
            if let maxId = list.map(\.id).max() {
                lastDeliveredLocalId = maxId
            }
        } catch {
            // Silent when Mac is unreachable off-LAN/VPN
        }
    }

    func markRead(_ notif: AgentNotificationDTO, using connection: ConnectionManager) {
        guard notif.isUnread else { return }
        updateLocalStatus(id: notif.id, status: "read", sessionId: notif.sessionId)
        guard let client = connection.client else { return }
        Task {
            if let updated = try? await client.updateNotification(id: notif.id, status: "read") {
                upsertLocal(updated)
            }
        }
    }

    func archive(_ notif: AgentNotificationDTO, using connection: ConnectionManager) {
        notifications.removeAll { $0.id == notif.id }
        recomputeUnreadAndBadge()
        if activeBanner?.id == notif.id {
            activeBanner = nil
        }
        guard let client = connection.client else { return }
        Task {
            _ = try? await client.updateNotification(id: notif.id, status: "archived")
        }
    }

    func markAllRead(using connection: ConnectionManager) {
        for idx in notifications.indices where notifications[idx].status == "unread" {
            notifications[idx].status = "read"
        }
        recomputeUnreadAndBadge()
        guard let client = connection.client else { return }
        Task {
            _ = try? await client.markAllNotificationsRead()
        }
    }

    func linkSession(notificationId: Int, sessionId: String, status: String = "replied", using connection: ConnectionManager) {
        updateLocalStatus(id: notificationId, status: status, sessionId: sessionId)
        guard let client = connection.client else { return }
        Task {
            if let updated = try? await client.updateNotification(id: notificationId, status: status, sessionId: sessionId) {
                upsertLocal(updated)
            }
        }
    }

    func dismissBanner() {
        bannerDismissTask?.cancel()
        activeBanner = nil
    }

    func findNotification(id: Int) -> AgentNotificationDTO? {
        notifications.first { $0.id == id }
    }

    // MARK: - Helpers

    private func handleNotificationAction(actionId: String, dto: AgentNotificationDTO, userText: String?) {
        switch actionId {
        case Self.actionReply:
            let reply = (userText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !reply.isEmpty {
                onActionReply?(dto, reply)
            } else {
                onActionOpen?(dto)
            }
        case Self.actionDeepDive:
            onActionDeepDive?(dto)
        case Self.actionArchive:
            onActionArchive?(dto)
        case UNNotificationDefaultActionIdentifier:
            onActionOpen?(dto)
        default:
            break
        }
    }

    private func showBanner(_ notif: AgentNotificationDTO) {
        bannerDismissTask?.cancel()
        activeBanner = notif
        bannerDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, !Task.isCancelled else { return }
            if self.activeBanner?.id == notif.id {
                self.activeBanner = nil
            }
        }
    }

    private func upsertLocal(_ notif: AgentNotificationDTO) {
        if notif.isArchived {
            notifications.removeAll { $0.id == notif.id }
        } else if let idx = notifications.firstIndex(where: { $0.id == notif.id }) {
            notifications[idx] = notif
        } else {
            notifications.insert(notif, at: 0)
            notifications.sort { $0.id > $1.id }
        }
        recomputeUnreadAndBadge()
    }

    private func updateLocalStatus(id: Int, status: String, sessionId: String?) {
        if let idx = notifications.firstIndex(where: { $0.id == id }) {
            notifications[idx].status = status
            if let sessionId { notifications[idx].sessionId = sessionId }
        }
        recomputeUnreadAndBadge()
    }

    private func recomputeUnreadAndBadge() {
        unreadCount = notifications.filter(\.isUnread).count
        let count = unreadCount
        UNUserNotificationCenter.current().setBadgeCount(count) { _ in }
    }

    // MARK: - Background App Refresh (Zero Paid APNs Required)

    /// Must be called strictly from `application(_:didFinishLaunchingWithOptions:)`.
    /// Declared `nonisolated` so Swift 6 does not assert `@MainActor` when `BGTaskScheduler`
    /// invokes the launch handler on its private background serial queue.
    nonisolated static func registerBackgroundRefresh() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: refreshTaskIdentifier,
            using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handleBackgroundRefreshTask(refreshTask)
        }
    }

    func scheduleBackgroundRefresh() {
        Self.enqueueBackgroundRefresh()
    }

    nonisolated static func enqueueBackgroundRefresh() {
        let req = BGAppRefreshTaskRequest(identifier: refreshTaskIdentifier)
        req.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
        try? BGTaskScheduler.shared.submit(req)
    }

    nonisolated static func handleBackgroundRefreshTask(_ task: BGAppRefreshTask) {
        enqueueBackgroundRefresh()

        let taskBox = SendableBox(task)
        let work = Task {
            let success = await pollNotificationsInBackground()
            taskBox.value.setTaskCompleted(success: success)
        }
        task.expirationHandler = {
            work.cancel()
        }
    }

    nonisolated private static func pollNotificationsInBackground() async -> Bool {
        guard let creds = ConnectionManager.loadStoredCredentials() else {
            return false
        }
        let lastId = UserDefaults.standard.integer(forKey: lastDeliveredKey)
        let candidates = [creds.baseURL] + creds.fallbackURLs

        for rawURL in candidates {
            let norm = CompanionNetworkHelpers.normalizedBaseURL(rawURL)
            guard !norm.isEmpty else { continue }
            let client = RemoteClient(baseURL: norm, token: creds.token, timeout: 6)
            do {
                let items = try await client.fetchNotifications(
                    includeArchived: false,
                    limit: 20,
                    afterId: lastId > 0 ? lastId : nil
                )
                let unread = items.filter(\.isUnread).sorted { $0.id < $1.id }
                for item in unread.suffix(5) {
                    scheduleLocalNotification(item)
                }
                if let maxId = items.map(\.id).max(), maxId > lastId {
                    UserDefaults.standard.set(maxId, forKey: lastDeliveredKey)
                }
                let allActive = try await client.fetchNotifications(includeArchived: false, limit: 80)
                let badge = allActive.filter(\.isUnread).count
                UNUserNotificationCenter.current().setBadgeCount(badge) { _ in }
                return true
            } catch {
                continue
            }
        }
        return false
    }

    // MARK: - Nonisolated SDK Helpers

    nonisolated private static func fetchAuthorizationStatus(
        _ center: UNUserNotificationCenter,
        completion: @escaping @Sendable (UNAuthorizationStatus) -> Void
    ) {
        center.getNotificationSettings { settings in
            completion(settings.authorizationStatus)
        }
    }

    nonisolated static func scheduleLocalNotification(_ notif: AgentNotificationDTO) {
        let content = UNMutableNotificationContent()
        content.title = notif.title
        if !notif.subtitle.isEmpty {
            content.subtitle = notif.subtitle
        }
        content.body = notif.message
        content.sound = .default
        content.categoryIdentifier = categoryIdentifier
        content.threadIdentifier = "hermes-\(notif.category)"
        if let jsonData = try? encodedDTO(notif),
           let jsonStr = String(data: jsonData, encoding: .utf8) {
            content.userInfo = [payloadUserInfoKey: jsonStr]
        }

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 0.2, repeats: false)
        let req = UNNotificationRequest(
            identifier: "hermes-alert-\(notif.id)",
            content: content,
            trigger: trigger
        )
        UNUserNotificationCenter.current().add(req) { _ in }
    }

    nonisolated private static func encodedDTO(_ dto: AgentNotificationDTO) throws -> Data {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        return try enc.encode(dto)
    }

    nonisolated static func decodeDTO(from userInfo: [AnyHashable: Any]) -> AgentNotificationDTO? {
        guard let raw = userInfo[payloadUserInfoKey] as? String,
              let data = raw.data(using: .utf8) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(AgentNotificationDTO.self, from: data)
    }
}
