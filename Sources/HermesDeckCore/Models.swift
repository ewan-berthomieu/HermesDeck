import Foundation

public enum AppearanceMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .system: return "Système"
        case .light: return "Clair"
        case .dark: return "Sombre"
        }
    }
}

public enum GlassStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case regular
    case clear
    case subtle

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .system: return "Système (Auto)"
        case .regular: return "Dépoli (Regular)"
        case .clear: return "Clair (Clear)"
        case .subtle: return "Renforcé"
        }
    }
}

public enum AccentStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case sage
    case graphite

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .system: return "Système macOS"
        case .sage: return "Sauge discret"
        case .graphite: return "Graphite"
        }
    }
}

public enum InferenceEngineKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case splash
    case ollama
    case lmStudio
    case llamaCpp
    case openAICompatible

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "Auto"
        case .splash: return "Splash"
        case .ollama: return "Ollama"
        case .lmStudio: return "LM Studio"
        case .llamaCpp: return "llama.cpp"
        case .openAICompatible: return "OpenAI"
        }
    }

    public var shortName: String {
        switch self {
        case .auto: return "Auto"
        case .splash: return "Splash"
        case .ollama: return "Ollama"
        case .lmStudio: return "LM Studio"
        case .llamaCpp: return "llama.cpp"
        case .openAICompatible: return "OpenAI"
        }
    }

    public var defaultURL: String {
        switch self {
        case .auto, .splash, .openAICompatible: return "http://127.0.0.1:8000"
        case .ollama: return "http://127.0.0.1:11434"
        case .lmStudio: return "http://127.0.0.1:1234"
        case .llamaCpp: return "http://127.0.0.1:8080"
        }
    }
}

public struct EngineSnapshot: Equatable, Sendable {
    public let detectedEngine: InferenceEngineKind
    public let online: Bool
    public let modelName: String
    public let contextLabel: String
    public let memoryLabel: String
    public let supportsGpuShare: Bool
    public let supportsUnload: Bool
    public let metrics: SplashMetrics?

    public init(
        detectedEngine: InferenceEngineKind = .splash,
        online: Bool = false,
        modelName: String = "",
        contextLabel: String = "",
        memoryLabel: String = "Hors ligne",
        supportsGpuShare: Bool = false,
        supportsUnload: Bool = false,
        metrics: SplashMetrics? = nil
    ) {
        self.detectedEngine = detectedEngine
        self.online = online
        self.modelName = modelName
        self.contextLabel = contextLabel
        self.memoryLabel = memoryLabel
        self.supportsGpuShare = supportsGpuShare
        self.supportsUnload = supportsUnload
        self.metrics = metrics
    }
}

public enum MCPIntegrationStatus: Equatable, Sendable {
    case alreadyConfigured(serverName: String)
    case notConfigured
    case hermesConfigMissing
}

public struct AppConfig: Codable, Equatable, Sendable {
    public var splashURL: String
    public var splashLaunchAgent: String
    public var hermesAppPath: String
    public var webAppURL: String
    public var appearanceMode: AppearanceMode
    public var glassStyle: GlassStyle
    public var accentStyle: AccentStyle
    public var ambientBackdrop: Bool
    public var inferenceEngine: InferenceEngineKind
    public var companionEnabled: Bool
    public var companionBindHost: String
    public var companionPort: Int

    public init(
        splashURL: String = "http://127.0.0.1:8000",
        splashLaunchAgent: String = "",
        hermesAppPath: String = "/Applications/Hermes.app",
        webAppURL: String = "",
        appearanceMode: AppearanceMode = .system,
        glassStyle: GlassStyle = .system,
        accentStyle: AccentStyle = .system,
        ambientBackdrop: Bool = true,
        inferenceEngine: InferenceEngineKind = .auto,
        companionEnabled: Bool = true,
        companionBindHost: String = "auto",
        companionPort: Int = 8742
    ) {
        self.splashURL = splashURL
        self.splashLaunchAgent = splashLaunchAgent
        self.hermesAppPath = hermesAppPath
        self.webAppURL = webAppURL
        self.appearanceMode = appearanceMode
        self.glassStyle = glassStyle
        self.accentStyle = accentStyle
        self.ambientBackdrop = ambientBackdrop
        self.inferenceEngine = inferenceEngine
        self.companionEnabled = companionEnabled
        self.companionBindHost = companionBindHost
        self.companionPort = companionPort
    }

    enum CodingKeys: String, CodingKey {
        case splashURL, splashLaunchAgent, hermesAppPath, webAppURL
        case appearanceMode, glassStyle, accentStyle, ambientBackdrop, inferenceEngine
        case companionEnabled, companionBindHost, companionPort
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        splashURL = try c.decodeIfPresent(String.self, forKey: .splashURL) ?? "http://127.0.0.1:8000"
        splashLaunchAgent = try c.decodeIfPresent(String.self, forKey: .splashLaunchAgent) ?? ""
        hermesAppPath = try c.decodeIfPresent(String.self, forKey: .hermesAppPath) ?? "/Applications/Hermes.app"
        webAppURL = try c.decodeIfPresent(String.self, forKey: .webAppURL) ?? ""
        appearanceMode = try c.decodeIfPresent(AppearanceMode.self, forKey: .appearanceMode) ?? .system
        glassStyle = try c.decodeIfPresent(GlassStyle.self, forKey: .glassStyle) ?? .system
        accentStyle = try c.decodeIfPresent(AccentStyle.self, forKey: .accentStyle) ?? .system
        ambientBackdrop = try c.decodeIfPresent(Bool.self, forKey: .ambientBackdrop) ?? true
        inferenceEngine = try c.decodeIfPresent(InferenceEngineKind.self, forKey: .inferenceEngine) ?? .auto
        companionEnabled = try c.decodeIfPresent(Bool.self, forKey: .companionEnabled) ?? true
        companionBindHost = try c.decodeIfPresent(String.self, forKey: .companionBindHost) ?? "auto"
        companionPort = try c.decodeIfPresent(Int.self, forKey: .companionPort) ?? 8742
    }

    public var resolvedSplashURL: String {
        splashURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }
}

public struct PowerInfo: Equatable, Sendable {
    public var onAC: Bool
    public var percent: Int
    public var isCharging: Bool
    public var bypassActive: Bool
    public var cycleCount: Int
    public var adapterWatts: Int
    /// Live real system draw from PowerTelemetryData.SystemLoad (Watts)
    public var systemLoadWatts: Double
    /// Live real wall power in from PowerTelemetryData.SystemPowerIn (Watts)
    public var systemPowerInWatts: Double
    /// Live battery flow from PowerTelemetryData.BatteryPower (Watts, signed; 0 = pure bypass)
    public var batteryPowerWatts: Double
    /// Live adapter voltage (V) and current (A)
    public var voltageInV: Double
    public var currentInA: Double
    /// Real battery wear metrics (mAh)
    public var maxCapacityMah: Int
    public var designCapacityMah: Int
    public var valid: Bool

    public var healthPercent: Int {
        guard designCapacityMah > 0, maxCapacityMah > 0 else { return 0 }
        return Int((Double(maxCapacityMah) / Double(designCapacityMah) * 100.0).rounded())
    }

    public init(
        onAC: Bool = true,
        percent: Int = 100,
        isCharging: Bool = false,
        bypassActive: Bool = false,
        cycleCount: Int = 0,
        adapterWatts: Int = 0,
        systemLoadWatts: Double = 0,
        systemPowerInWatts: Double = 0,
        batteryPowerWatts: Double = 0,
        voltageInV: Double = 0,
        currentInA: Double = 0,
        maxCapacityMah: Int = 0,
        designCapacityMah: Int = 0,
        valid: Bool = false
    ) {
        self.onAC = onAC
        self.percent = percent
        self.isCharging = isCharging
        self.bypassActive = bypassActive
        self.cycleCount = cycleCount
        self.adapterWatts = adapterWatts
        self.systemLoadWatts = systemLoadWatts
        self.systemPowerInWatts = systemPowerInWatts
        self.batteryPowerWatts = batteryPowerWatts
        self.voltageInV = voltageInV
        self.currentInA = currentInA
        self.maxCapacityMah = maxCapacityMah
        self.designCapacityMah = designCapacityMah
        self.valid = valid
    }

    public static let empty = PowerInfo()
}

public struct PowerPolicy: Codable, Equatable, Sendable {
    /// "auto" | "eco" | "perf"
    public var mode: String
    public var acGpuShare: Int
    public var highBattThreshold: Int
    public var highBattGpuShare: Int
    public var midBattThreshold: Int
    public var midBattGpuShare: Int
    public var lowBattGpuShare: Int
    public var autoUnloadEnabled: Bool
    public var autoUnloadThreshold: Int
    public var interactiveBoostEnabled: Bool
    public var hysteresis: Int

    public init(
        mode: String = "auto",
        acGpuShare: Int = 100,
        highBattThreshold: Int = 50,
        highBattGpuShare: Int = 85,
        midBattThreshold: Int = 25,
        midBattGpuShare: Int = 55,
        lowBattGpuShare: Int = 50,
        autoUnloadEnabled: Bool = true,
        autoUnloadThreshold: Int = 15,
        interactiveBoostEnabled: Bool = true,
        hysteresis: Int = 5
    ) {
        self.mode = mode
        self.acGpuShare = acGpuShare
        self.highBattThreshold = highBattThreshold
        self.highBattGpuShare = highBattGpuShare
        self.midBattThreshold = midBattThreshold
        self.midBattGpuShare = midBattGpuShare
        self.lowBattGpuShare = lowBattGpuShare
        self.autoUnloadEnabled = autoUnloadEnabled
        self.autoUnloadThreshold = autoUnloadThreshold
        self.interactiveBoostEnabled = interactiveBoostEnabled
        self.hysteresis = hysteresis
    }
}

public struct SystemStats: Equatable, Sendable {
    public var cpuPercent: Double
    public var gpuPercent: Double
    public var ramUsedGB: Double
    public var ramTotalGB: Double
    public var gpuMemGB: Double

    public var ramPercent: Double {
        ramTotalGB > 0 ? (ramUsedGB / ramTotalGB) * 100.0 : 0
    }

    public init(
        cpuPercent: Double = 0,
        gpuPercent: Double = 0,
        ramUsedGB: Double = 0,
        ramTotalGB: Double = 0,
        gpuMemGB: Double = 0
    ) {
        self.cpuPercent = cpuPercent
        self.gpuPercent = gpuPercent
        self.ramUsedGB = ramUsedGB
        self.ramTotalGB = ramTotalGB
        self.gpuMemGB = gpuMemGB
    }
}

public struct SplashMetrics: Equatable, Sendable {
    public let decodeTokens: Double
    public let decodeWallMs: Double
    public let prefillTokens: Double
    public let prefillWallMs: Double
    public let ttftP50Ms: Double
    public let itlP50Ms: Double
    public let decodeAvgTokS: Double
    public let prefillAvgTokS: Double
    public let gpuSharePercent: Int

    public init(
        decodeTokens: Double,
        decodeWallMs: Double,
        prefillTokens: Double,
        prefillWallMs: Double,
        ttftP50Ms: Double,
        itlP50Ms: Double,
        decodeAvgTokS: Double,
        prefillAvgTokS: Double,
        gpuSharePercent: Int
    ) {
        self.decodeTokens = decodeTokens
        self.decodeWallMs = decodeWallMs
        self.prefillTokens = prefillTokens
        self.prefillWallMs = prefillWallMs
        self.ttftP50Ms = ttftP50Ms
        self.itlP50Ms = itlP50Ms
        self.decodeAvgTokS = decodeAvgTokS
        self.prefillAvgTokS = prefillAvgTokS
        self.gpuSharePercent = gpuSharePercent
    }
}

public struct BrainStats: Codable, Equatable, Sendable {
    public var active: Int
    public var archived: Int
    public var edges: Int
    public var byKind: [String: Int]

    enum CodingKeys: String, CodingKey {
        case active, archived, edges
        case byKind = "by_kind"
    }

    public init(active: Int = 0, archived: Int = 0, edges: Int = 0, byKind: [String: Int] = [:]) {
        self.active = active
        self.archived = archived
        self.edges = edges
        self.byKind = byKind
    }

    public static let empty = BrainStats()
}

public struct MemoryItem: Identifiable, Equatable, Sendable {
    public let id: Int
    public let kind: String
    public let subject: String
    public let content: String
    public let importance: Int
    public let source: String
    public let tags: String
    public let updatedAt: Double

    public init(
        id: Int,
        kind: String,
        subject: String,
        content: String,
        importance: Int,
        source: String,
        tags: String = "",
        updatedAt: Double = 0
    ) {
        self.id = id
        self.kind = kind
        self.subject = subject
        self.content = content
        self.importance = importance
        self.source = source
        self.tags = tags
        self.updatedAt = updatedAt
    }
}

public struct CronJobItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let scheduleDisplay: String
    public var enabled: Bool
    public let failureStreak: Int
    public let lastStatus: String
    public let lastRunAt: String
    public let nextRunAt: String

    public init(
        id: String,
        name: String,
        scheduleDisplay: String,
        enabled: Bool,
        failureStreak: Int,
        lastStatus: String,
        lastRunAt: String,
        nextRunAt: String
    ) {
        self.id = id
        self.name = name
        self.scheduleDisplay = scheduleDisplay
        self.enabled = enabled
        self.failureStreak = failureStreak
        self.lastStatus = lastStatus
        self.lastRunAt = lastRunAt
        self.nextRunAt = nextRunAt
    }
}

public struct ActionItem: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let time: String
    public let title: String
    public let detail: String

    public init(time: String, title: String, detail: String) {
        self.time = time
        self.title = title
        self.detail = detail
    }
}

public struct MoveItem: Identifiable, Equatable, Sendable {
    public let id = UUID()
    public let fileName: String
    public let folderName: String
    public let folderPath: String

    public init(fileName: String, folderName: String, folderPath: String) {
        self.fileName = fileName
        self.folderName = folderName
        self.folderPath = folderPath
    }
}

public enum DeckTab: String, CaseIterable, Identifiable, Sendable {
    case overview = "Vue d’ensemble"
    case energy = "Énergie & Capteurs"
    case brain = "Cerveau"
    case crons = "Automatisations"
    case settings = "Activité & Réglages"

    public var id: String { rawValue }
    public var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.bottom.50percent"
        case .energy: return "bolt.shield"
        case .brain: return "brain.head.profile"
        case .crons: return "clock.arrow.2.circlepath"
        case .settings: return "slider.horizontal.3"
        }
    }
}
