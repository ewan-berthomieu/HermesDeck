import Foundation
import HermesDeckCore
import UIKit

struct PhoneNodeLogEntry: Identifiable, Equatable {
    let id = UUID()
    let timestamp: Date
    let tool: String
    let ok: Bool
    let summary: String
}

/// Maintains a persistent WebSocket connection to `<Mac>/ws/phone-node`
/// so the Mac's `iphone-bridge` MCP server can execute authorized tools on the iPhone.
@MainActor
final class PhoneNodeClient: ObservableObject {
    @Published var isConnected = false
    @Published var activityLog: [PhoneNodeLogEntry] = []

    // Auto-Sync Cerveau (strictly additive, zero Mac duplication by default)
    @Published var autoSyncEnabled: Bool {
        didSet { UserDefaults.standard.set(autoSyncEnabled, forKey: SyncKeys.autoSync) }
    }
    @Published var syncLocation: Bool {
        didSet { UserDefaults.standard.set(syncLocation, forKey: SyncKeys.location) }
    }
    @Published var syncActivity: Bool {
        didSet { UserDefaults.standard.set(syncActivity, forKey: SyncKeys.activity) }
    }
    @Published var syncReminders: Bool {
        didSet { UserDefaults.standard.set(syncReminders, forKey: SyncKeys.reminders) }
    }
    @Published var syncDeviceState: Bool {
        didSet { UserDefaults.standard.set(syncDeviceState, forKey: SyncKeys.deviceState) }
    }
    @Published var syncCalendar: Bool {
        didSet { UserDefaults.standard.set(syncCalendar, forKey: SyncKeys.calendar) }
    }
    @Published var lastBrainSyncAt: Date?
    @Published var lastBrainSyncSummary: String = ""
    @Published var isSyncingBrain = false

    private enum SyncKeys {
        static let autoSync = "hd_sync_auto"
        static let location = "hd_sync_location"
        static let activity = "hd_sync_activity"
        static let reminders = "hd_sync_reminders"
        static let deviceState = "hd_sync_device_state"
        static let calendar = "hd_sync_calendar"
        static let lastSync = "hd_sync_last_ts"
    }

    let capabilities: PhoneCapabilities
    var onNotificationReceived: ((AgentNotificationDTO) -> Void)?
    private var task: URLSessionWebSocketTask?
    private var reconnectTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private var currentURLString: String = ""
    private var currentToken: String = ""
    private var activeRunID = UUID()

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    init(capabilities: PhoneCapabilities) {
        self.capabilities = capabilities
        let d = UserDefaults.standard
        self.autoSyncEnabled = d.object(forKey: SyncKeys.autoSync) as? Bool ?? true
        self.syncLocation = d.object(forKey: SyncKeys.location) as? Bool ?? true
        self.syncActivity = d.object(forKey: SyncKeys.activity) as? Bool ?? true
        self.syncReminders = d.object(forKey: SyncKeys.reminders) as? Bool ?? true
        self.syncDeviceState = d.object(forKey: SyncKeys.deviceState) as? Bool ?? true
        // Disabled by default so we never duplicate Mac iCloud Calendar!
        self.syncCalendar = d.object(forKey: SyncKeys.calendar) as? Bool ?? false
        if let ts = d.object(forKey: SyncKeys.lastSync) as? Double, ts > 0 {
            self.lastBrainSyncAt = Date(timeIntervalSince1970: ts)
        }
        UIDevice.current.isBatteryMonitoringEnabled = true
    }

    func syncContextToBrain(using connection: ConnectionManager, force: Bool = false) async {
        guard connection.isPaired, let client = connection.client else { return }
        if !force {
            guard autoSyncEnabled else { return }
            if let last = lastBrainSyncAt, Date().timeIntervalSince(last) < 1800 {
                return // throttled to 1x / 30 min
            }
        }
        guard !isSyncingBrain else { return }
        isSyncingBrain = true
        defer { isSyncingBrain = false }

        let entries = await capabilities.collectExclusiveContext(
            includeLocation: syncLocation,
            includeActivity: syncActivity,
            includeReminders: syncReminders,
            includeDeviceState: syncDeviceState,
            includeCalendar: syncCalendar
        )
        guard !entries.isEmpty else {
            lastBrainSyncSummary = "Aucune donnée exclusive disponible (vérifiez les permissions)."
            return
        }
        do {
            let res = try await client.syncIPhoneContext(IPhoneContextSyncRequest(entries: entries))
            let now = Date()
            lastBrainSyncAt = now
            UserDefaults.standard.set(now.timeIntervalSince1970, forKey: SyncKeys.lastSync)
            lastBrainSyncSummary = res.message
            if force { IOSHaptics.success() }
        } catch {
            lastBrainSyncSummary = "Échec sync : \(error.localizedDescription)"
            if force { IOSHaptics.error() }
        }
    }

    func updateConnection(baseURL: String, token: String, isPaired: Bool) {
        guard isPaired, !baseURL.isEmpty, !token.isEmpty else {
            disconnect()
            return
        }
        if currentURLString == baseURL && currentToken == token && isConnected {
            sendHello()
            return
        }
        currentURLString = baseURL
        currentToken = token
        connectNow()
    }

    func reconnectIfNeeded() {
        guard !currentURLString.isEmpty, !currentToken.isEmpty, !isConnected else { return }
        connectNow()
    }

    func disconnect() {
        reconnectTask?.cancel()
        reconnectTask = nil
        pingTask?.cancel()
        pingTask = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        isConnected = false
        currentURLString = ""
        currentToken = ""
    }

    func sendHello() {
        guard let task else { return }
        capabilities.refreshPermissionStates()
        let battLevel = UIDevice.current.batteryLevel
        let battPct = battLevel >= 0 ? Int((battLevel * 100).rounded()) : -1
        let battState: String = {
            switch UIDevice.current.batteryState {
            case .charging: return "charging"
            case .full: return "full"
            case .unplugged: return "unplugged"
            default: return "unknown"
            }
        }()
        let status = PhoneNodeStatusDTO(
            connected: true,
            deviceName: UIDevice.current.name,
            iosVersion: UIDevice.current.systemVersion,
            batteryPercent: battPct,
            batteryState: battState,
            capabilities: capabilities.activeCapabilities,
            allowedShortcuts: capabilities.allowedShortcuts,
            lastSeen: Date()
        )
        let env = PhoneNodeEnvelope(type: "hello", status: status)
        guard let data = try? encoder.encode(env),
              let text = String(data: data, encoding: .utf8) else { return }
        let runID = activeRunID
        Task { [weak self] in
            do {
                try await task.send(.string(text))
                if let self, self.activeRunID == runID {
                    self.isConnected = true
                }
            } catch {
                if let self, self.activeRunID == runID {
                    self.isConnected = false
                }
            }
        }
    }

    private func connectNow() {
        reconnectTask?.cancel()
        pingTask?.cancel()
        task?.cancel(with: .goingAway, reason: nil)

        guard let wsURL = buildWebSocketURL(baseURL: currentURLString) else { return }
        let runID = UUID()
        activeRunID = runID

        var req = URLRequest(url: wsURL)
        req.setValue("Bearer \(currentToken)", forHTTPHeaderField: "Authorization")
        let wsTask = URLSession.shared.webSocketTask(with: req)
        task = wsTask
        wsTask.resume()
        isConnected = false
        sendHello()

        receiveNext(wsTask: wsTask, runID: runID)
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard let self, self.activeRunID == runID, let t = self.task else { return }
                let ping = PhoneNodeEnvelope(type: "ping")
                if let data = try? self.encoder.encode(ping), let str = String(data: data, encoding: .utf8) {
                    try? await t.send(.string(str))
                }
            }
        }
    }

    private func receiveNext(wsTask: URLSessionWebSocketTask, runID: UUID) {
        Task { [weak self] in
            while !Task.isCancelled {
                let result = await Self.receiveWebSocketMessage(wsTask)
                guard let self, self.activeRunID == runID else { return }
                switch result {
                case .success(let message):
                    self.isConnected = true
                    if case .string(let text) = message {
                        await self.handleIncoming(text: text, wsTask: wsTask)
                    }
                case .failure:
                    self.isConnected = false
                    self.scheduleReconnect(runID: runID)
                    return
                }
            }
        }
    }

    nonisolated private static func receiveWebSocketMessage(
        _ wsTask: URLSessionWebSocketTask
    ) async -> Result<URLSessionWebSocketTask.Message, Error> {
        do {
            let msg = try await wsTask.receive()
            return .success(msg)
        } catch {
            return .failure(error)
        }
    }

    private func handleIncoming(text: String, wsTask: URLSessionWebSocketTask) async {
        guard let data = text.data(using: .utf8),
              let env = try? decoder.decode(PhoneNodeEnvelope.self, from: data) else { return }

        if env.type == "notification", let notification = env.notification {
            onNotificationReceived?(notification)
            return
        }

        guard env.type == "command", let requestId = env.requestId, let tool = env.tool else { return }

        let response = await capabilities.execute(tool: tool, argumentsJSON: env.argumentsJSON ?? "{}")
        let summary = response.ok ? String(response.resultJSON.prefix(120)) : (response.error ?? "Erreur")
        activityLog.insert(
            PhoneNodeLogEntry(timestamp: Date(), tool: tool, ok: response.ok, summary: summary),
            at: 0
        )
        if activityLog.count > 30 {
            activityLog.removeLast(activityLog.count - 30)
        }

        let reply = PhoneNodeEnvelope(
            type: "result",
            requestId: requestId,
            tool: tool,
            ok: response.ok,
            resultJSON: response.resultJSON,
            error: response.error
        )
        if let outData = try? encoder.encode(reply),
           let outStr = String(data: outData, encoding: .utf8) {
            try? await wsTask.send(.string(outStr))
        }
    }

    private func scheduleReconnect(runID: UUID) {
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, !Task.isCancelled, self.activeRunID == runID else { return }
            if !self.currentURLString.isEmpty && !self.currentToken.isEmpty {
                self.connectNow()
            }
        }
    }

    private func buildWebSocketURL(baseURL: String) -> URL? {
        guard var comps = URLComponents(string: CompanionNetworkHelpers.normalizedBaseURL(baseURL)) else {
            return nil
        }
        let isHTTPS = (comps.scheme == "https")
        comps.scheme = isHTTPS ? "wss" : "ws"
        comps.path = "/ws/phone-node"
        comps.queryItems = nil
        return comps.url
    }
}
