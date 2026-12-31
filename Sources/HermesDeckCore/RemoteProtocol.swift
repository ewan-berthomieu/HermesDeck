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
    public var eventDate: String?

    public init(
        id: Int,
        kind: String,
        subject: String,
        content: String,
        tags: String,
        importance: Int,
        source: String,
        createdAt: String,
        eventDate: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.subject = subject
        self.content = content
        self.tags = tags
        self.importance = importance
        self.source = source
        self.createdAt = createdAt
        self.eventDate = eventDate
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
    public var memoryLinks: Int?
    public var openQuestions: Int?
    public var openProposals: Int?
    public var byKind: [String: Int]

    public init(
        active: Int = 0,
        archived: Int = 0,
        edges: Int = 0,
        memoryLinks: Int? = nil,
        openQuestions: Int? = nil,
        openProposals: Int? = nil,
        byKind: [String: Int] = [:]
    ) {
        self.active = active
        self.archived = archived
        self.edges = edges
        self.memoryLinks = memoryLinks
        self.openQuestions = openQuestions
        self.openProposals = openProposals
        self.byKind = byKind
    }

    public init(from stats: BrainStats) {
        self.active = stats.active
        self.archived = stats.archived
        self.edges = stats.edges
        self.byKind = stats.byKind
    }
}

public struct BrainEdgeDTO: Codable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var src: String
    public var rel: String
    public var dst: String
    public var evidence: String?
    public var confidence: Double?
    public var createdAt: String?
}

public struct MemoryLinkDTO: Codable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var srcId: Int
    public var srcSubject: String
    public var dstId: Int
    public var dstSubject: String
    public var rel: String
    public var rationale: String?
    public var strength: Double?
    public var createdAt: String?
}

public struct BrainGraphDTO: Codable, Equatable, Sendable {
    public var edges: [BrainEdgeDTO]
    public var memoryLinks: [MemoryLinkDTO]

    public init(edges: [BrainEdgeDTO] = [], memoryLinks: [MemoryLinkDTO] = []) {
        self.edges = edges
        self.memoryLinks = memoryLinks
    }
}

public struct BrainQuestionDTO: Codable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var question: String
    public var context: String
    public var category: String
    public var suggestedOptions: [String]
    public var relatedMemoryIds: [Int]
    public var status: String
    public var answer: String
    public var createdAt: String?
}

public struct ProactiveProposalDTO: Codable, Equatable, Identifiable, Sendable {
    public var id: Int
    public var title: String
    public var summary: String
    public var rationale: String
    public var actionPlan: String
    public var category: String
    public var priority: Int
    public var status: String
    public var createdAt: String?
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

public struct HermesRunStatusDTO: Codable, Equatable, Sendable {
    public var runId: String
    public var status: String
    public var sessionId: String?
    public var finalResponse: String?
    public var error: String?

    enum CodingKeys: String, CodingKey {
        case runId = "run_id"
        case status
        case sessionId = "session_id"
        case output
        case finalResponse = "final_response"
        case error
    }

    public init(
        runId: String,
        status: String,
        sessionId: String? = nil,
        finalResponse: String? = nil,
        error: String? = nil
    ) {
        self.runId = runId
        self.status = status
        self.sessionId = sessionId
        self.finalResponse = finalResponse
        self.error = error
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.runId = (try? c.decode(String.self, forKey: .runId)) ?? ""
        self.status = (try? c.decode(String.self, forKey: .status)) ?? ""
        self.sessionId = try? c.decodeIfPresent(String.self, forKey: .sessionId)
        let out = try? c.decodeIfPresent(String.self, forKey: .output)
        let fin = try? c.decodeIfPresent(String.self, forKey: .finalResponse)
        self.finalResponse = (out?.isEmpty == false) ? out : fin
        self.error = try? c.decodeIfPresent(String.self, forKey: .error)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(runId, forKey: .runId)
        try c.encode(status, forKey: .status)
        try c.encodeIfPresent(sessionId, forKey: .sessionId)
        try c.encodeIfPresent(finalResponse, forKey: .finalResponse)
        try c.encodeIfPresent(error, forKey: .error)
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

// MARK: - Meta Muse Local Suite DTOs (v3.0 Mac / v2.0 iOS)

// 1. Sentinel Security & Audit
public struct SentinelRuleDTO: Codable, Identifiable, Equatable, Sendable {
    public var id: String { toolPattern }
    public var toolPattern: String
    public var accessLevel: String // read, write, external
    public var policy: String      // auto, ask, deny
    public var note: String
    public var updatedAt: Date

    public init(
        toolPattern: String,
        accessLevel: String = "read",
        policy: String = "auto",
        note: String = "",
        updatedAt: Date = Date()
    ) {
        self.toolPattern = toolPattern
        self.accessLevel = accessLevel
        self.policy = policy
        self.note = note
        self.updatedAt = updatedAt
    }
}

public struct SentinelRuleUpsertRequest: Codable, Equatable, Sendable {
    public var toolPattern: String
    public var accessLevel: String
    public var policy: String
    public var note: String

    public init(toolPattern: String, accessLevel: String, policy: String, note: String = "") {
        self.toolPattern = toolPattern
        self.accessLevel = accessLevel
        self.policy = policy
        self.note = note
    }
}

public struct SentinelAuditEntryDTO: Codable, Identifiable, Equatable, Sendable {
    public var id: Int
    public var tool: String
    public var accessLevel: String
    public var decision: String // allowed, asked, denied
    public var summary: String
    public var secretName: String?
    public var source: String
    public var createdAt: Date

    public init(
        id: Int,
        tool: String,
        accessLevel: String = "read",
        decision: String = "allowed",
        summary: String = "",
        secretName: String? = nil,
        source: String = "companion",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.tool = tool
        self.accessLevel = accessLevel
        self.decision = decision
        self.summary = summary
        self.secretName = secretName
        self.source = source
        self.createdAt = createdAt
    }
}

// 2. Artifacts Vault
public struct ArtifactDTO: Codable, Identifiable, Equatable, Sendable {
    public var id: String { name }
    public var name: String
    public var sizeBytes: Int
    public var mimeType: String
    public var modifiedAt: Date
    public var urlPath: String

    public init(name: String, sizeBytes: Int, mimeType: String, modifiedAt: Date = Date(), urlPath: String) {
        self.name = name
        self.sizeBytes = sizeBytes
        self.mimeType = mimeType
        self.modifiedAt = modifiedAt
        self.urlPath = urlPath
    }
}

public struct ArtifactUploadRequest: Codable, Equatable, Sendable {
    public var filename: String
    public var base64Data: String

    public init(filename: String, base64Data: String) {
        self.filename = filename
        self.base64Data = base64Data
    }
}

// 3. Routines (Crons)
public struct RoutineCreateRequest: Codable, Equatable, Sendable {
    public var name: String
    public var schedule: String
    public var prompt: String
    public var enabled: Bool

    public init(name: String, schedule: String, prompt: String, enabled: Bool = true) {
        self.name = name
        self.schedule = schedule
        self.prompt = prompt
        self.enabled = enabled
    }
}

// 4. Transparent Memory ("Oublie ça")
public struct BrainMemoryUpdateRequest: Codable, Equatable, Sendable {
    public var kind: String?
    public var subject: String?
    public var content: String?
    public var tags: String?
    public var importance: Int?

    public init(
        kind: String? = nil,
        subject: String? = nil,
        content: String? = nil,
        tags: String? = nil,
        importance: Int? = nil
    ) {
        self.kind = kind
        self.subject = subject
        self.content = content
        self.tags = tags
        self.importance = importance
    }
}

public struct BrainForgetTopicRequest: Codable, Equatable, Sendable {
    public var query: String

    public init(query: String) {
        self.query = query
    }
}

public struct BrainForgetTopicResponse: Codable, Equatable, Sendable {
    public var ok: Bool
    public var archivedCount: Int
    public var message: String

    public init(ok: Bool, archivedCount: Int, message: String) {
        self.ok = ok
        self.archivedCount = archivedCount
        self.message = message
    }
}

// 5. Live Browser
public struct LiveBrowserStatusDTO: Codable, Equatable, Sendable {
    public var running: Bool
    public var url: String
    public var title: String
    public var pausedForUser: Bool
    public var hasScreenshot: Bool
    public var updatedAt: Date?

    public init(
        running: Bool = false,
        url: String = "",
        title: String = "",
        pausedForUser: Bool = false,
        hasScreenshot: Bool = false,
        updatedAt: Date? = nil
    ) {
        self.running = running
        self.url = url
        self.title = title
        self.pausedForUser = pausedForUser
        self.hasScreenshot = hasScreenshot
        self.updatedAt = updatedAt
    }
}

public struct LiveBrowserNavigateRequest: Codable, Equatable, Sendable {
    public var url: String

    public init(url: String) {
        self.url = url
    }
}

public struct LiveBrowserActionRequest: Codable, Equatable, Sendable {
    public var action: String // pause, resume, reload, back, close
    public var x: Double?
    public var y: Double?
    public var deltaY: Double?

    public init(action: String, x: Double? = nil, y: Double? = nil, deltaY: Double? = nil) {
        self.action = action
        self.x = x
        self.y = y
        self.deltaY = deltaY
    }
}

// 6. Voice Live TTS & Fast Direct Voice Chat
public struct VoiceTTSRequest: Codable, Equatable, Sendable {
    public var text: String
    public var voice: String?
    public var engine: String? // "kokoro" | "qwen3-tts"
    public var speed: Double?

    public init(text: String, voice: String? = nil, engine: String? = nil, speed: Double? = nil) {
        self.text = text
        self.voice = voice
        self.engine = engine
        self.speed = speed
    }
}

public struct VoiceChatTurnDTO: Codable, Equatable, Sendable {
    public var role: String
    public var content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

public struct VoiceChatRequest: Codable, Equatable, Sendable {
    public var text: String
    public var history: [VoiceChatTurnDTO]
    public var useBrainContext: Bool

    public init(text: String, history: [VoiceChatTurnDTO] = [], useBrainContext: Bool = true) {
        self.text = text
        self.history = history
        self.useBrainContext = useBrainContext
    }
}

// 7. Coaching (Santé / Budget / Wishlist)
public struct CoachingSummaryDTO: Codable, Equatable, Sendable {
    public var healthEntries: [BrainMemoryDTO]
    public var invoices: [String]
    public var budgetNotes: [BrainMemoryDTO]
    public var wishlistItems: [String]
    public var wishlistAlerts: [AgentNotificationDTO]

    public init(
        healthEntries: [BrainMemoryDTO] = [],
        invoices: [String] = [],
        budgetNotes: [BrainMemoryDTO] = [],
        wishlistItems: [String] = [],
        wishlistAlerts: [AgentNotificationDTO] = []
    ) {
        self.healthEntries = healthEntries
        self.invoices = invoices
        self.budgetNotes = budgetNotes
        self.wishlistItems = wishlistItems
        self.wishlistAlerts = wishlistAlerts
    }
}

// 8. Local Media Studio (Fast + Edit + Uncensored Ultra Auto-Swap)
public struct MediaStatusDTO: Codable, Equatable, Sendable {
    public var available: Bool
    public var backend: String
    public var detail: String
    public var ultraAvailable: Bool
    public var ultraModel: String
    public var editAvailable: Bool
    public var glimmerPaused: Bool
    public var graceSecondsRemaining: Int

    public init(
        available: Bool = false,
        backend: String = "none",
        detail: String = "",
        ultraAvailable: Bool = false,
        ultraModel: String = "",
        editAvailable: Bool = false,
        glimmerPaused: Bool = false,
        graceSecondsRemaining: Int = 0
    ) {
        self.available = available
        self.backend = backend
        self.detail = detail
        self.ultraAvailable = ultraAvailable
        self.ultraModel = ultraModel
        self.editAvailable = editAvailable
        self.glimmerPaused = glimmerPaused
        self.graceSecondsRemaining = graceSecondsRemaining
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        available = try c.decodeIfPresent(Bool.self, forKey: .available) ?? false
        backend = try c.decodeIfPresent(String.self, forKey: .backend) ?? "none"
        detail = try c.decodeIfPresent(String.self, forKey: .detail) ?? ""
        ultraAvailable = try c.decodeIfPresent(Bool.self, forKey: .ultraAvailable) ?? false
        ultraModel = try c.decodeIfPresent(String.self, forKey: .ultraModel) ?? ""
        editAvailable = try c.decodeIfPresent(Bool.self, forKey: .editAvailable) ?? false
        glimmerPaused = try c.decodeIfPresent(Bool.self, forKey: .glimmerPaused) ?? false
        graceSecondsRemaining = try c.decodeIfPresent(Int.self, forKey: .graceSecondsRemaining) ?? 0
    }
}

public struct MediaGenerateRequest: Codable, Equatable, Sendable {
    public var prompt: String
    public var width: Int
    public var height: Int
    public var steps: Int
    public var mode: String // "generate" | "edit"
    public var tier: String // "fast" | "ultra"
    public var inputImageBase64: String?
    public var imageStrength: Double?

    public init(
        prompt: String,
        width: Int = 768,
        height: Int = 768,
        steps: Int = 6,
        mode: String = "generate",
        tier: String = "fast",
        inputImageBase64: String? = nil,
        imageStrength: Double? = nil
    ) {
        self.prompt = prompt
        self.width = width
        self.height = height
        self.steps = steps
        self.mode = mode
        self.tier = tier
        self.inputImageBase64 = inputImageBase64
        self.imageStrength = imageStrength
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        prompt = try c.decode(String.self, forKey: .prompt)
        width = try c.decodeIfPresent(Int.self, forKey: .width) ?? 768
        height = try c.decodeIfPresent(Int.self, forKey: .height) ?? 768
        steps = try c.decodeIfPresent(Int.self, forKey: .steps) ?? 6
        mode = try c.decodeIfPresent(String.self, forKey: .mode) ?? "generate"
        tier = try c.decodeIfPresent(String.self, forKey: .tier) ?? "fast"
        inputImageBase64 = try c.decodeIfPresent(String.self, forKey: .inputImageBase64)
        imageStrength = try c.decodeIfPresent(Double.self, forKey: .imageStrength)
    }
}

public struct MediaGenerateResponse: Codable, Equatable, Sendable {
    public var ok: Bool
    public var artifact: ArtifactDTO?
    public var message: String
    public var imageBase64: String?

    public init(ok: Bool, artifact: ArtifactDTO? = nil, message: String, imageBase64: String? = nil) {
        self.ok = ok
        self.artifact = artifact
        self.message = message
        self.imageBase64 = imageBase64
    }
}

// 9. Plan Checklist DTO
public struct AgentPlanStepDTO: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var status: String // pending, running, done, failed

    public init(id: String, title: String, status: String) {
        self.id = id
        self.title = title
        self.status = status
    }
}

// MARK: - Rich Markdown Block Parser (Pure Foundation)

public struct ImmichMediaCardDTO: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var type: String
    public var date: String
    public var city: String
    public var caption: String
    public var timecode: Double?
    public var snippet: String
    public var immichUrl: String

    public var isVideo: Bool { type.uppercased() == "VIDEO" }

    enum CodingKeys: String, CodingKey {
        case id, type, date, city, caption, timecode, snippet
        case immichUrl = "immich_url"
        case immichUrlCamel = "immichUrl"
    }

    public init(
        id: String,
        type: String = "IMAGE",
        date: String = "",
        city: String = "",
        caption: String = "",
        timecode: Double? = nil,
        snippet: String = "",
        immichUrl: String = ""
    ) {
        self.id = id
        self.type = type
        self.date = date
        self.city = city
        self.caption = caption
        self.timecode = timecode
        self.snippet = snippet
        self.immichUrl = immichUrl
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "IMAGE"
        date = try c.decodeIfPresent(String.self, forKey: .date) ?? ""
        city = try c.decodeIfPresent(String.self, forKey: .city) ?? ""
        caption = try c.decodeIfPresent(String.self, forKey: .caption) ?? ""
        timecode = try c.decodeIfPresent(Double.self, forKey: .timecode)
        snippet = try c.decodeIfPresent(String.self, forKey: .snippet) ?? ""
        immichUrl = try c.decodeIfPresent(String.self, forKey: .immichUrl)
            ?? c.decodeIfPresent(String.self, forKey: .immichUrlCamel)
            ?? ""
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(type, forKey: .type)
        try c.encode(date, forKey: .date)
        try c.encode(city, forKey: .city)
        try c.encode(caption, forKey: .caption)
        try c.encodeIfPresent(timecode, forKey: .timecode)
        try c.encode(snippet, forKey: .snippet)
        try c.encode(immichUrl, forKey: .immichUrl)
    }
}

public enum MarkdownBlock: Equatable, Sendable {
    case prose(String)
    case code(language: String, code: String)
    case table(headers: [String], rows: [[String]])
    case immichGallery([ImmichMediaCardDTO])
}

public enum MarkdownBlockParser {
    public static func parse(_ text: String) -> [MarkdownBlock] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var proseLines: [String] = []
        var i = 0

        func flushProse() {
            let joined = proseLines.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !joined.isEmpty {
                blocks.append(.prose(joined))
            }
            proseLines.removeAll(keepingCapacity: true)
        }

        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)

            // Fenced code block ```lang
            if trimmed.hasPrefix("```") {
                flushProse()
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    if lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                let rawCode = codeLines.joined(separator: "\n")
                if lang.lowercased() == "mox-immich",
                   let data = rawCode.data(using: .utf8),
                   let cards = try? JSONDecoder().decode([ImmichMediaCardDTO].self, from: data),
                   !cards.isEmpty {
                    blocks.append(.immichGallery(cards))
                } else {
                    blocks.append(.code(language: lang, code: rawCode))
                }
                continue
            }

            // Markdown table: header row + separator row containing --- and |
            if trimmed.contains("|"), i + 1 < lines.count {
                let sep = lines[i + 1].trimmingCharacters(in: .whitespaces)
                if isTableSeparator(sep) {
                    flushProse()
                    let headers = splitTableRow(trimmed)
                    var rows: [[String]] = []
                    i += 2
                    while i < lines.count {
                        let rowLine = lines[i].trimmingCharacters(in: .whitespaces)
                        if rowLine.isEmpty || !rowLine.contains("|") { break }
                        rows.append(splitTableRow(rowLine))
                        i += 1
                    }
                    blocks.append(.table(headers: headers, rows: rows))
                    continue
                }
            }

            proseLines.append(lines[i])
            i += 1
        }
        flushProse()
        return blocks
    }

    public static func extractArtifactNames(from text: String) -> [String] {
        let pattern = #"([A-Za-z0-9._-]+\.(?:pdf|png|jpg|jpeg|webp|csv|md|txt|json|swift|py|mp3|m4a|wav|zip))"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var seen = Set<String>()
        var found: [String] = []
        for match in regex.matches(in: text, range: range) {
            if let r = Range(match.range(at: 1), in: text) {
                let name = String(text[r])
                let lower = name.lowercased()
                if !seen.contains(lower) {
                    seen.insert(lower)
                    found.append(name)
                }
            }
        }
        return found
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        guard line.contains("-") else { return false }
        let stripped = line.replacingOccurrences(of: "|", with: "")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
        return stripped.isEmpty && line.contains("|")
    }

    private static func splitTableRow(_ line: String) -> [String] {
        var s = line
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

// MARK: - Coaching & Wishlist Cleaner (Pure Foundation)

public enum CoachingParser {
    public static func stripMarkdownNoise(_ raw: String) -> String {
        var s = raw
        // Strip markdown links [label](url) -> label
        if let linkRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^\)]+\)"#) {
            let r = NSRange(s.startIndex..<s.endIndex, in: s)
            s = linkRegex.stringByReplacingMatches(in: s, range: r, withTemplate: "$1")
        }
        // Strip bare URLs
        if let urlRegex = try? NSRegularExpression(pattern: #"https?://\S+"#) {
            let r = NSRange(s.startIndex..<s.endIndex, in: s)
            s = urlRegex.stringByReplacingMatches(in: s, range: r, withTemplate: "")
        }
        s = s.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
        while s.contains("  ") {
            s = s.replacingOccurrences(of: "  ", with: " ")
        }
        return s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "—–·:;,-")))
    }

    public static func parseWishlistItems(from markdown: String, limit: Int = 10) -> [String] {
        var text = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        // Strip HTML comments (<!-- ... -->)
        if let commentRegex = try? NSRegularExpression(pattern: #"<!--[\s\S]*?-->"#) {
            let r = NSRange(text.startIndex..<text.endIndex, in: text)
            text = commentRegex.stringByReplacingMatches(in: text, range: r, withTemplate: "")
        }

        let lines = text.components(separatedBy: "\n")
        let headerRegex = try? NSRegularExpression(pattern: #"^\s*\d+\.\s+(.+)$"#)
        var items: [String] = []
        var i = 0

        while i < lines.count {
            let line = lines[i]
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            if let regex = headerRegex,
               let match = regex.firstMatch(in: line, range: range),
               let titleRange = Range(match.range(at: 1), in: line) {
                let title = stripMarkdownNoise(String(line[titleRange]))
                var statusHint = ""
                var j = i + 1
                while j < lines.count {
                    let sub = lines[j].trimmingCharacters(in: .whitespaces)
                    let subRange = NSRange(sub.startIndex..<sub.endIndex, in: sub)
                    if sub.hasPrefix("#") || regex.firstMatch(in: sub, range: subRange) != nil {
                        break
                    }
                    let low = sub.lowercased()
                    if low.contains("statut") && statusHint.isEmpty {
                        var cleaned = stripMarkdownNoise(sub)
                        if let colon = cleaned.firstIndex(of: ":") {
                            cleaned = String(cleaned[cleaned.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                        }
                        for sep in [" — ", " · ", " - ", ". "] {
                            if let sepRange = cleaned.range(of: sep) {
                                cleaned = String(cleaned[..<sepRange.lowerBound])
                                break
                            }
                        }
                        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !cleaned.isEmpty {
                            statusHint = String(cleaned.prefix(42))
                        }
                    }
                    j += 1
                }
                if !title.isEmpty {
                    let entry = statusHint.isEmpty ? title : "\(title) · \(statusHint)"
                    items.append(String(entry.prefix(110)))
                }
                i = j
                continue
            }
            i += 1
        }

        if items.isEmpty {
            for rawLine in lines {
                let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") else { continue }
                let low = trimmed.lowercased()
                if low.contains("critères") || low.contains("criteres") || low.contains("à rejeter") || low.contains("statut") {
                    continue
                }
                let cleaned = stripMarkdownNoise(String(trimmed.dropFirst(2)))
                if !cleaned.isEmpty {
                    items.append(String(cleaned.prefix(100)))
                }
            }
        }
        return Array(items.prefix(max(1, limit)))
    }

    public static func isGenuineHealthMemory(subject: String, tags: String, source: String) -> Bool {
        let src = source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if src == "iphone_health" { return true }
        let sub = subject.lowercased()
        if src == "iphone_context" && (sub.contains("activité") || sub.contains("activite") || sub.contains("santé") || sub.contains("sante")) {
            return true
        }
        let tokens = tags.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let allowed: Set<String> = ["healthkit", "health", "sante", "santé", "activity", "activite", "activité", "sommeil", "sport"]
        return tokens.contains { allowed.contains($0) }
    }

    public static func isGenuineBudgetMemory(subject: String, tags: String) -> Bool {
        let sub = subject.lowercased()
        let blocked = ["file-habits", "cornelius", "proxmox", "homelab", "cluster", "pve", "eve-ng", "docker"]
        if blocked.contains(where: { sub.contains($0) }) { return false }

        let tokens = tags.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let budgetTags: Set<String> = [
            "budget", "finance", "finances", "facture", "factures",
            "depense", "dépense", "depenses", "dépenses",
            "abonnement", "abonnements", "salaire", "paie", "banque",
        ]
        if tokens.contains(where: { budgetTags.contains($0) }) { return true }

        let subjectHints = ["budget", "facture", "abonnement", "dépense", "depense", "salaire", "paie", "loyer", "impot", "impôt"]
        return subjectHints.contains(where: { sub.contains($0) })
    }
}

// MARK: - Voice Text Cleaner & Streaming Sentence Splitter (Pure Foundation)

public enum VoiceTextCleaner {
    public static func cleanForSpeech(_ raw: String) -> String {
        var s = raw.replacingOccurrences(of: "\r\n", with: "\n")

        // Strip <think>...</think> blocks (including unclosed trailing block)
        if let thinkRegex = try? NSRegularExpression(pattern: #"<think>[\s\S]*?(?:</think>|$)"#, options: [.caseInsensitive]) {
            s = thinkRegex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s), withTemplate: " ")
        }
        // Strip fenced code blocks
        if let codeRegex = try? NSRegularExpression(pattern: #"```[\s\S]*?```"#) {
            s = codeRegex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s), withTemplate: " ")
        }
        // Markdown links [label](url) -> label
        if let linkRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^\)]+\)"#) {
            s = linkRegex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s), withTemplate: "$1")
        }
        // Bare URLs
        if let urlRegex = try? NSRegularExpression(pattern: #"https?://\S+"#) {
            s = urlRegex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s), withTemplate: "")
        }
        // Markdown table separator lines
        let lines = s.components(separatedBy: "\n").filter { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.contains("|") && t.contains("-") {
                let stripped = t.replacingOccurrences(of: "|", with: "").replacingOccurrences(of: "-", with: "").replacingOccurrences(of: ":", with: "").replacingOccurrences(of: " ", with: "")
                if stripped.isEmpty { return false }
            }
            return true
        }
        s = lines.joined(separator: " ")

        // Inline markdown formatting
        for token in ["**", "__", "`", "~~", "### ", "## ", "# ", "> "] {
            s = s.replacingOccurrences(of: token, with: " ")
        }
        s = s.replacingOccurrences(of: "|", with: ", ")
            .replacingOccurrences(of: "*", with: "")
            .replacingOccurrences(of: "☤", with: "")

        // Collapse whitespace
        if let wsRegex = try? NSRegularExpression(pattern: #"\s+"#) {
            s = wsRegex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..<s.endIndex, in: s), withTemplate: " ")
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func popCompleteSentences(from buffer: inout String, minLength: Int = 18) -> [String] {
        var emitted: [String] = []
        let terminators: Set<Character> = [".", "!", "?", "…", "\n"]

        while true {
            var splitIndex: String.Index?
            var idx = buffer.startIndex
            var count = 0
            while idx < buffer.endIndex {
                let ch = buffer[idx]
                count += 1
                if terminators.contains(ch) {
                    let isNewline = (ch == "\n")
                    let next = buffer.index(after: idx)
                    let atBoundary = isNewline || next == buffer.endIndex || buffer[next].isWhitespace
                    if atBoundary && (isNewline || count >= minLength) {
                        // Avoid splitting on digits like "3.14" or common short abbreviations
                        let isDecimal = (ch == "." && next < buffer.endIndex && buffer[next].isNumber)
                        if !isDecimal {
                            splitIndex = next
                            break
                        }
                    }
                }
                idx = buffer.index(after: idx)
            }
            guard let cut = splitIndex else { break }
            let rawChunk = String(buffer[..<cut])
            buffer = String(buffer[cut...])
            let cleaned = cleanForSpeech(rawChunk)
            if cleaned.count >= 2 {
                emitted.append(cleaned)
            }
        }
        return emitted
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

    public static let defaultRelayURLs: [String] = [
        "http://192.168.20.149:8742",
        "http://10.0.0.1:8742",
    ]

    /// Deduplicates `[baseURL] + discoveredURLs + fallbackURLs + relayURLs + [derived Bonjour URL]`, preserving priority order.
    public static func candidateURLs(
        baseURL: String,
        fallbackURLs: [String],
        hostName: String,
        discoveredURLs: [String] = [],
        relayURLs: [String] = defaultRelayURLs
    ) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        func append(_ raw: String) {
            let norm = normalizedBaseURL(raw)
            guard !norm.isEmpty, !seen.contains(norm) else { return }
            seen.insert(norm)
            result.append(norm)
        }
        append(baseURL)
        for d in discoveredURLs {
            append(d)
        }
        for fb in fallbackURLs {
            append(fb)
        }
        for r in relayURLs {
            append(r)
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

public struct CompanionEndpointsDTO: Codable, Equatable, Sendable {
    public var urls: [String]
    public var hostName: String?

    public init(urls: [String] = [], hostName: String? = nil) {
        self.urls = urls
        self.hostName = hostName
    }
}
