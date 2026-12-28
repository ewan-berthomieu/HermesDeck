import Foundation

// MARK: - Shared Mac ↔ iOS Remote Protocol (Jalon V1)

public struct DeckSnapshotDTO: Codable, Equatable, Sendable {
    public var timestamp: Date
    public var hostName: String
    public var cpuPercent: Double
    public var gpuPercent: Double
    public var gpuMemGB: Double
    public var ramUsedGB: Double
    public var ramTotalGB: Double
    public var powerWatts: Double
    public var batteryPercent: Int
    public var onAC: Bool
    public var bypassActive: Bool
    public var thermalLabel: String
    public var thermalWarning: Bool
    public var gatewayRunning: Bool
    public var splashHealthy: Bool
    public var splashUnloaded: Bool
    public var activeEngine: String
    public var activeModel: String
    public var maxContextLabel: String
    public var gpuShare: Int
    public var decodeTokS: Double?
    public var prefillTokS: Double?
    public var ttftMs: Double?
    public var itlMs: Double?
    public var decodeAvgTokS: Double?
    public var prefillAvgTokS: Double?
    public var brainTotal: Int
    public var brainArchived: Int
    public var brainKindCounts: [String: Int]
    public var cronCount: Int
    public var companionClientsCount: Int

    public init(
        timestamp: Date = Date(),
        hostName: String = "",
        cpuPercent: Double = 0,
        gpuPercent: Double = 0,
        gpuMemGB: Double = 0,
        ramUsedGB: Double = 0,
        ramTotalGB: Double = 0,
        powerWatts: Double = 0,
        batteryPercent: Int = 0,
        onAC: Bool = true,
        bypassActive: Bool = false,
        thermalLabel: String = "Nominal",
        thermalWarning: Bool = false,
        gatewayRunning: Bool = false,
        splashHealthy: Bool = false,
        splashUnloaded: Bool = false,
        activeEngine: String = "Splash",
        activeModel: String = "",
        maxContextLabel: String = "—",
        gpuShare: Int = 100,
        decodeTokS: Double? = nil,
        prefillTokS: Double? = nil,
        ttftMs: Double? = nil,
        itlMs: Double? = nil,
        decodeAvgTokS: Double? = nil,
        prefillAvgTokS: Double? = nil,
        brainTotal: Int = 0,
        brainArchived: Int = 0,
        brainKindCounts: [String: Int] = [:],
        cronCount: Int = 0,
        companionClientsCount: Int = 0
    ) {
        self.timestamp = timestamp
        self.hostName = hostName
        self.cpuPercent = cpuPercent
        self.gpuPercent = gpuPercent
        self.gpuMemGB = gpuMemGB
        self.ramUsedGB = ramUsedGB
        self.ramTotalGB = ramTotalGB
        self.powerWatts = powerWatts
        self.batteryPercent = batteryPercent
        self.onAC = onAC
        self.bypassActive = bypassActive
        self.thermalLabel = thermalLabel
        self.thermalWarning = thermalWarning
        self.gatewayRunning = gatewayRunning
        self.splashHealthy = splashHealthy
        self.splashUnloaded = splashUnloaded
        self.activeEngine = activeEngine
        self.activeModel = activeModel
        self.maxContextLabel = maxContextLabel
        self.gpuShare = gpuShare
        self.decodeTokS = decodeTokS
        self.prefillTokS = prefillTokS
        self.ttftMs = ttftMs
        self.itlMs = itlMs
        self.decodeAvgTokS = decodeAvgTokS
        self.prefillAvgTokS = prefillAvgTokS
        self.brainTotal = brainTotal
        self.brainArchived = brainArchived
        self.brainKindCounts = brainKindCounts
        self.cronCount = cronCount
        self.companionClientsCount = companionClientsCount
    }
}

public struct PairingPayload: Codable, Equatable, Sendable {
    public var version: Int
    public var baseURL: String
    public var pairCode: String
    public var hostName: String
    public var fallbackURLs: [String]

    public init(version: Int = 1, baseURL: String, pairCode: String, hostName: String, fallbackURLs: [String] = []) {
        self.version = version
        self.baseURL = baseURL
        self.pairCode = pairCode
        self.hostName = hostName
        self.fallbackURLs = fallbackURLs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        self.baseURL = try c.decode(String.self, forKey: .baseURL)
        self.pairCode = try c.decode(String.self, forKey: .pairCode)
        self.hostName = try c.decodeIfPresent(String.self, forKey: .hostName) ?? ""
        self.fallbackURLs = try c.decodeIfPresent([String].self, forKey: .fallbackURLs) ?? []
    }
}

public struct PairExchangeRequest: Codable, Equatable, Sendable {
    public var pairCode: String
    public var deviceName: String

    public init(pairCode: String, deviceName: String) {
        self.pairCode = pairCode
        self.deviceName = deviceName
    }
}

public struct PairExchangeResponse: Codable, Equatable, Sendable {
    public var token: String
    public var hostName: String
    public var apiVersion: String

    public init(token: String, hostName: String, apiVersion: String = "1") {
        self.token = token
        self.hostName = hostName
        self.apiVersion = apiVersion
    }
}

public struct RemoteActionResponse: Codable, Equatable, Sendable {
    public var ok: Bool
    public var message: String

    public init(ok: Bool, message: String) {
        self.ok = ok
        self.message = message
    }
}

public struct GpuShareRequest: Codable, Equatable, Sendable {
    public var percent: Int

    public init(percent: Int) {
        self.percent = percent
    }
}

public struct CronToggleRequest: Codable, Equatable, Sendable {
    public var enabled: Bool

    public init(enabled: Bool) {
        self.enabled = enabled
    }
}

public struct BrainMemoryCreateRequest: Codable, Equatable, Sendable {
    public var kind: String
    public var subject: String
    public var content: String
    public var tags: String
    public var importance: Int

    public init(kind: String = "fact", subject: String = "", content: String, tags: String = "", importance: Int = 5) {
        self.kind = kind
        self.subject = subject
        self.content = content
        self.tags = tags
        self.importance = importance
    }
}

public struct ShareInboxRequest: Codable, Equatable, Sendable {
    public var title: String?
    public var text: String?
    public var url: String?
    public var imageBase64: String?
    public var sessionId: String?

    public init(title: String? = nil, text: String? = nil, url: String? = nil, imageBase64: String? = nil, sessionId: String? = nil) {
        self.title = title
        self.text = text
        self.url = url
        self.imageBase64 = imageBase64
        self.sessionId = sessionId
    }
}

public struct BrainMemoryDTO: Codable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var kind: String
    public var subject: String
    public var content: String
    public var tags: String
    public var importance: Int
    public var source: String
    public var createdAt: String

    public init(
        id: Int,
        kind: String,
        subject: String,
        content: String,
        tags: String,
        importance: Int,
        source: String,
        createdAt: String
    ) {
        self.id = id
        self.kind = kind
        self.subject = subject
        self.content = content
        self.tags = tags
        self.importance = importance
        self.source = source
        self.createdAt = createdAt
    }

    public init(from item: MemoryItem) {
        self.id = item.id
        self.kind = item.kind
        self.subject = item.subject
        self.content = item.content
        self.tags = item.tags
        self.importance = item.importance
        self.source = item.source
        if item.updatedAt > 0 {
            let f = ISO8601DateFormatter()
            self.createdAt = f.string(from: Date(timeIntervalSince1970: item.updatedAt))
        } else {
            self.createdAt = ""
        }
    }
}

public struct BrainStatsDTO: Codable, Equatable, Sendable {
    public var active: Int
    public var archived: Int
    public var edges: Int
    public var byKind: [String: Int]

    public init(active: Int = 0, archived: Int = 0, edges: Int = 0, byKind: [String: Int] = [:]) {
        self.active = active
        self.archived = archived
        self.edges = edges
        self.byKind = byKind
    }

    public init(from stats: BrainStats) {
        self.active = stats.active
        self.archived = stats.archived
        self.edges = stats.edges
        self.byKind = stats.byKind
    }
}

public struct CronJobDTO: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var schedule: String
    public var enabled: Bool
    public var state: String
    public var lastStatus: String
    public var lastRun: String

    public init(
        id: String,
        name: String,
        schedule: String,
        enabled: Bool,
        state: String,
        lastStatus: String,
        lastRun: String
    ) {
        self.id = id
        self.name = name
        self.schedule = schedule
        self.enabled = enabled
        self.state = state
        self.lastStatus = lastStatus
        self.lastRun = lastRun
    }

    public init(from item: CronJobItem) {
        self.id = item.id
        self.name = item.name
        self.schedule = item.scheduleDisplay
        self.enabled = item.enabled
        self.state = item.failureStreak > 0 ? "error" : (item.enabled ? "active" : "paused")
        self.lastStatus = item.lastStatus
        self.lastRun = item.lastRunAt
    }
}

// MARK: - Hermes Sessions, Messages & Runs

public struct HermesSessionDTO: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var source: String
    public var profile: String
    public var model: String
    public var createdAt: String
    public var updatedAt: String
    public var messageCount: Int
    public var pinned: Bool

    public init(
        id: String,
        title: String,
        source: String = "api_server",
        profile: String = "default",
        model: String = "",
        createdAt: String = "",
        updatedAt: String = "",
        messageCount: Int = 0,
        pinned: Bool = false
    ) {
        self.id = id
        self.title = title
        self.source = source
        self.profile = profile
        self.model = model
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messageCount = messageCount
        self.pinned = pinned
    }
}

public enum HermesToolStatus: String, Codable, Equatable, Sendable {
    case running
    case completed
    case failed
}

public struct HermesToolCallDTO: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var argsPreview: String
    public var resultPreview: String
    public var status: HermesToolStatus

    public init(
        id: String = UUID().uuidString,
        name: String,
        argsPreview: String = "",
        resultPreview: String = "",
        status: HermesToolStatus = .running
    ) {
        self.id = id
        self.name = name
        self.argsPreview = argsPreview
        self.resultPreview = resultPreview
        self.status = status
    }
}

public struct HermesApprovalDTO: Codable, Equatable, Identifiable, Sendable {
    public var id: String { requestId }
    public var runId: String
    public var requestId: String
    public var command: String
    public var description: String
    public var choices: [String]

    public init(
        runId: String,
        requestId: String,
        command: String = "",
        description: String = "",
        choices: [String] = ["once", "session", "deny"]
    ) {
        self.runId = runId
        self.requestId = requestId
        self.command = command
        self.description = description
        self.choices = choices
    }
}

public struct HermesMessageDTO: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var role: String
    public var content: String
    public var reasoning: String
    public var toolCalls: [HermesToolCallDTO]
    public var hasImage: Bool
    public var timestamp: Date

    public init(
        id: String = UUID().uuidString,
        role: String,
        content: String,
        reasoning: String = "",
        toolCalls: [HermesToolCallDTO] = [],
        hasImage: Bool = false,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.reasoning = reasoning
        self.toolCalls = toolCalls
        self.hasImage = hasImage
        self.timestamp = timestamp
    }
}

public struct HermesRunDTO: Codable, Equatable, Identifiable, Sendable {
    public var id: String { runId }
    public var runId: String
    public var sessionId: String
    public var status: String
    public var model: String
    public var profile: String
    public var lastEvent: String
    public var startedAt: Date
    public var pendingApproval: HermesApprovalDTO?

    public init(
        runId: String,
        sessionId: String,
        status: String,
        model: String = "",
        profile: String = "default",
        lastEvent: String = "",
        startedAt: Date = Date(),
        pendingApproval: HermesApprovalDTO? = nil
    ) {
        self.runId = runId
        self.sessionId = sessionId
        self.status = status
        self.model = model
        self.profile = profile
        self.lastEvent = lastEvent
        self.startedAt = startedAt
        self.pendingApproval = pendingApproval
    }
}

public enum HermesRunEventDTO: Equatable, Sendable {
    case runStarted(runId: String?, sessionId: String?)
    case messageDelta(String)
    case thinkingDelta(String)
    case commentary(String)
    case toolStarted(id: String, name: String, argsPreview: String, preview: String)
    case toolCompleted(id: String, name: String, preview: String)
    case toolFailed(id: String, name: String, preview: String)
    case subagentStart(name: String)
    case subagentComplete(name: String)
    case approvalRequest(HermesApprovalDTO)
    case approvalResponded(choice: String)
    case runSteered(accepted: Bool)
    case runCompleted(finalResponse: String?, sessionId: String?)
    case runFailed(message: String)
    case runCancelled
    case unknown(type: String, raw: String)
}

// MARK: - Proactive Agent Notifications & Inbox (100% Local, Zero HA)

public struct AgentNotificationDTO: Codable, Identifiable, Equatable, Sendable {
    public var id: Int
    public var title: String
    public var subtitle: String
    public var message: String
    public var category: String // bourse, mail, homelab, security, briefing, wishlist, imessage, run, general
    public var source: String   // mac-notify, companion, cron, manual
    public var sessionId: String?
    public var runId: String?
    public var status: String   // unread, read, replied, archived
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: Int,
        title: String,
        subtitle: String = "",
        message: String,
        category: String = "general",
        source: String = "mac-notify",
        sessionId: String? = nil,
        runId: String? = nil,
        status: String = "unread",
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.message = message
        self.category = category
        self.source = source
        self.sessionId = sessionId
        self.runId = runId
        self.status = status
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var isUnread: Bool { status == "unread" }
    public var isArchived: Bool { status == "archived" }

    public static func inferCategory(title: String, subtitle: String = "", message: String = "") -> String {
        let blob = "\(title) \(subtitle) \(message)".lowercased()
        if blob.contains("bourse") || blob.contains("stock") || blob.contains("ticker") || blob.contains("portefeuille") || blob.contains("intraday") {
            return "bourse"
        }
        if blob.contains("cve") || blob.contains("sécurité") || blob.contains("securite") || blob.contains("vulnérab") || blob.contains("vulnerab") {
            return "security"
        }
        if blob.contains("homelab") || blob.contains("proxmox") || blob.contains("opnsense") || blob.contains("truenas") || blob.contains("docker") || blob.contains("vm110") || blob.contains("pve") {
            return "homelab"
        }
        if blob.contains("mail") || blob.contains("outlook") || blob.contains("facture") || blob.contains("brouillon") {
            return "mail"
        }
        if blob.contains("briefing") || blob.contains("réveil") || blob.contains("reveil") || blob.contains("météo") || blob.contains("meteo") {
            return "briefing"
        }
        if blob.contains("wishlist") || blob.contains("bonne offre") || blob.contains("promo") || blob.contains("amazon") {
            return "wishlist"
        }
        if blob.contains("imessage") || blob.contains("sms") || blob.contains("message") {
            return "imessage"
        }
        if blob.contains("approbation") || blob.contains("tâche terminée") || blob.contains("erreur run") || blob.contains("run ") {
            return "run"
        }
        return "general"
    }

    public func makeReplyPrompt(userReply: String) -> String {
        var lines: [String] = [
            "[Contexte alerte proactive HermesDeck #\(id) — \(category)]",
            "Titre : \(title)",
        ]
        if !subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("Sous-titre : \(subtitle)")
        }
        lines.append("Message initial : \(message)")
        lines.append("")
        lines.append("Ma réponse / question : \(userReply)")
        return lines.joined(separator: "\n")
    }

    public func makeDeepDivePrompt() -> String {
        var lines: [String] = [
            "[Contexte alerte proactive HermesDeck #\(id) — \(category)]",
            "Titre : \(title)",
        ]
        if !subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("Sous-titre : \(subtitle)")
        }
        lines.append("Message initial : \(message)")
        lines.append("")
        lines.append("Approfondis cette alerte : vérifie les faits utiles (outils/cerveau si pertinent), résume l'impact concret et propose la meilleure prochaine action.")
        return lines.joined(separator: "\n")
    }
}

public struct AgentNotificationCreateRequest: Codable, Equatable, Sendable {
    public var title: String
    public var subtitle: String
    public var message: String
    public var category: String?
    public var source: String?
    public var sessionId: String?
    public var runId: String?

    public init(
        title: String,
        subtitle: String = "",
        message: String,
        category: String? = nil,
        source: String? = "mac-notify",
        sessionId: String? = nil,
        runId: String? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.message = message
        self.category = category
        self.source = source
        self.sessionId = sessionId
        self.runId = runId
    }
}

public struct AgentNotificationCreateResponse: Codable, Equatable, Sendable {
    public var ok: Bool
    public var notification: AgentNotificationDTO
    public var deliveredLive: Bool

    public init(ok: Bool, notification: AgentNotificationDTO, deliveredLive: Bool) {
        self.ok = ok
        self.notification = notification
        self.deliveredLive = deliveredLive
    }
}

public struct AgentNotificationUpdateRequest: Codable, Equatable, Sendable {
    public var status: String?
    public var sessionId: String?

    public init(status: String? = nil, sessionId: String? = nil) {
        self.status = status
        self.sessionId = sessionId
    }
}

// MARK: - Network Helpers (VPN auto-detect, pure Foundation + Darwin)

public enum CompanionNetworkHelpers {
    public static func normalizedBaseURL(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.isEmpty && !s.hasPrefix("http://") && !s.hasPrefix("https://") {
            s = "http://" + s
        }
        return s
    }

    public static func isVPNInterfaceName(_ name: String) -> Bool {
        name.hasPrefix("utun") || name.hasPrefix("wg") || name.hasPrefix("tun") || name.hasPrefix("ppp")
    }

    public static func isPrivateOrTunnelIPv4(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ (0...255).contains($0) }) else { return false }
        if parts[0] == 10 { return true }
        if parts[0] == 172 && (16...31).contains(parts[1]) { return true }
        if parts[0] == 192 && parts[1] == 168 { return true }
        if parts[0] == 100 && (64...127).contains(parts[1]) { return true } // CGNAT / Tailscale
        return false
    }

    public static func profilePrefix(_ profile: String) -> String {
        let trimmed = profile.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "default" {
            return ""
        }
        return "/p/\(trimmed)"
    }

    /// Converts a display/host name such as `"MacBook Pro"` or `"MacBook-Pro.local"` into
    /// a DHCP-proof Bonjour HTTP URL (`"http://MacBook-Pro.local:8742"`).
    public static func bonjourURL(hostName: String, port: Int = 8742) -> String? {
        var cleaned = hostName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let lower = cleaned.lowercased()
        if lower == "localhost" || isPrivateOrTunnelIPv4(cleaned) || cleaned == "127.0.0.1" {
            return nil
        }
        // Normalize spaces / apostrophes and fold diacritics for valid mDNS label
        let folded = cleaned.folding(options: [.diacriticInsensitive], locale: nil)
        cleaned = folded
            .replacingOccurrences(of: "’", with: "")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: " ", with: "-")
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-."))
        cleaned = String(cleaned.unicodeScalars.filter { allowed.contains($0) })
        while cleaned.contains("--") { cleaned = cleaned.replacingOccurrences(of: "--", with: "-") }
        while cleaned.hasPrefix("-") { cleaned.removeFirst() }
        while cleaned.hasSuffix("-") || cleaned.hasSuffix(".") { cleaned.removeLast() }
        guard !cleaned.isEmpty else { return nil }
        if !cleaned.lowercased().hasSuffix(".local") {
            cleaned += ".local"
        }
        let safePort = (1...65535).contains(port) ? port : 8742
        return "http://\(cleaned):\(safePort)"
    }

    /// Deduplicates `[baseURL] + fallbackURLs + [derived Bonjour URL]`, preserving priority order.
    public static func candidateURLs(baseURL: String, fallbackURLs: [String], hostName: String) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        func append(_ raw: String) {
            let norm = normalizedBaseURL(raw)
            guard !norm.isEmpty, !seen.contains(norm) else { return }
            seen.insert(norm)
            result.append(norm)
        }
        append(baseURL)
        for fb in fallbackURLs {
            append(fb)
        }
        let refPort = URLComponents(string: normalizedBaseURL(baseURL))?.port
            ?? fallbackURLs.compactMap { URLComponents(string: normalizedBaseURL($0))?.port }.first
            ?? 8742
        if let mdns = bonjourURL(hostName: hostName, port: refPort) {
            append(mdns)
        }
        return result
    }
}
