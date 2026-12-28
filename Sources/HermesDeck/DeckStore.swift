import Cocoa
import CoreImage
import Foundation
import HermesDeckCore

/// Store dédié aux métriques rapides (2 s) : évite d'invalider les 379 souvenirs ou les réglages à chaque tick !
@MainActor
final class TelemetryStore: ObservableObject {
    @Published var systemStats = SystemStats()
    @Published var cpuHistory: [Double] = []
    @Published var gpuHistory: [Double] = []
    @Published var ramHistory: [Double] = []

    @Published var powerInfo = PowerInfo.empty
    @Published var powerWattsHistory: [Double] = []

    @Published var splashInfOnline = false
    @Published var splashDecodeTokS: Double?
    @Published var splashPrefillTokS: Double?
    @Published var splashTTFTMs: Double?
    @Published var splashITLMS: Double?
    @Published var splashDecodeAvgTokS: Double?
    @Published var splashPrefillAvgTokS: Double?
    @Published var lastInferenceActivity: Date?
    @Published var decodeHistory: [Double] = []

    var onACPower: Bool { powerInfo.valid ? powerInfo.onAC : true }

    func appendHistory(_ arr: inout [Double], _ value: Double, limit: Int = 36) {
        arr.append(value)
        if arr.count > limit { arr.removeFirst(arr.count - limit) }
    }
}

@MainActor
final class DeckStore: ObservableObject {
    // Sous-store indépendant pour la télémétrie haute fréquence (non-@Published !)
    let telemetry = TelemetryStore()

    // Services & Multi-engine
    @Published var gatewayRunning = false
    @Published var splashHealthy = false
    @Published var splashUnloaded = false
    @Published var splashMemLabel = "Hors ligne"
    @Published var activeModelName = "Modèle local"
    @Published var maxContextLabel = "—"
    @Published var detectedEngine: InferenceEngineKind = .splash
    @Published var engineSupportsGpuShare = true
    @Published var engineSupportsUnload = true

    // Power Policy & Thermal
    @Published var powerPolicy = PowerPolicy()
    @Published var currentGpuShare = 100
    @Published var ecoForced = false
    @Published var discordAllowedOnBattery = false
    @Published var thermalLabel = "Nominal"
    @Published var thermalWarning = false

    // Channels
    @Published var imsgState = "—"
    @Published var waState = "—"

    // Brain (native SQLite + FTS5 — ZERO truncation!)
    @Published var brainStats = BrainStats.empty
    @Published var brainKindFilter: String = "all"
    @Published var brainMemories: [MemoryItem] = []
    @Published var brainQuery = ""
    @Published var brainSearchResults: [MemoryItem] = []
    @Published var brainSearching = false
    @Published var ingestRunning = false
    @Published var ingestOutput = ""
    @Published var hasIngestScript = false
    @Published var mcpStatus: MCPIntegrationStatus = .notConfigured

    // Crons
    @Published var cronJobs: [CronJobItem] = []
    @Published var cronFilter: String = "all"

    // Companion Server (iPhone VPN remote + Phone Node WebSocket)
    @Published var companionRunning = false
    @Published var companionURL = "http://127.0.0.1:8742"
    @Published var companionAllURLs: [String] = []
    @Published var companionIsVPN = false
    @Published var companionClientsCount = 0
    @Published var companionBoundHosts: [String] = []
    @Published var activePairingPayload: PairingPayload?
    @Published var cachedPairingQRImage: NSImage?
    @Published var pairingExpiresAt: Date?
    @Published var phoneNodeStatus = PhoneNodeStatusDTO()

    private lazy var companionAuth = CompanionAuth(hermesHome: hermesHome)
    private lazy var phoneNodeHub = PhoneNodeHub()
    private lazy var companionServer = CompanionServer(auth: companionAuth, phoneNodeHub: phoneNodeHub, store: self)
    private var lastTelemetryRefreshAt: Date?
    private var pairingClearTask: DispatchWorkItem?

    // Activity & Config
    @Published var recentActions: [ActionItem] = []
    @Published var config = AppConfig()
    @Published var loginItemStatus: LoginItemStatus = .disabled
    @Published var selectedTab: DeckTab = .overview
    @Published var toastMessage: String?
    @Published var systemReduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency

    var launchAtLoginEnabled: Bool {
        switch loginItemStatus {
        case .enabled, .requiresApproval: return true
        case .disabled: return false
        }
    }

    var onStatusChange: (() -> Void)?
    var onOpenDashboard: ((DeckTab) -> Void)?
    var onAppearanceChange: (() -> Void)?

    nonisolated(unsafe) private var accessibilityObserver: NSObjectProtocol?
    private var prevMetrics: SplashMetrics?
    private var prevCpuTicks: CpuTicks?
    private var lastAppliedGpuShare: Int?
    private var lastBatteryBand: BatteryBand = .ac
    private var autoUnloadedByPolicy = false

    // Anti-réentrance + caches mtime (zéro lecture disque inutile !)
    private var isRefreshingAll = false
    private var isRefreshingTelemetry = false
    private var lastBrainMtime: Date?
    private var lastBrainWalMtime: Date?
    private var lastJobsMtime: Date?
    private var lastAutopilotMtime: Date?
    private var lastConfigMtime: Date?

    let home = FileManager.default.homeDirectoryForCurrentUser
    var hermesHome: URL { home.appendingPathComponent(".hermes") }
    var hermesConfigURL: URL { hermesHome.appendingPathComponent("config.yaml") }
    var stateDir: URL { hermesHome.appendingPathComponent("state") }
    var cacheDir: URL { hermesHome.appendingPathComponent("cache") }
    var configURL: URL { stateDir.appendingPathComponent("hermesbar_config.json") }
    var powerPolicyURL: URL { stateDir.appendingPathComponent("power_policy.json") }
    var ecoForceURL: URL { cacheDir.appendingPathComponent("eco_mode.force") }
    var splashUnloadedURL: URL { cacheDir.appendingPathComponent("splash_unloaded") }
    var discordAllowURL: URL { cacheDir.appendingPathComponent("discord_battery_allow") }
    var autopilotLogURL: URL { hermesHome.appendingPathComponent("logs/autopilot.log") }
    var jobsJsonURL: URL { hermesHome.appendingPathComponent("cron/jobs.json") }
    var hermesBin: String { home.appendingPathComponent(".local/bin/hermes").path }
    var brainDbPath: String { BrainDatabase.defaultPath }
    var brainDbURL: URL { URL(fileURLWithPath: brainDbPath) }
    var brainWalURL: URL { URL(fileURLWithPath: "\(brainDbPath)-wal") }
    var ingestScriptPath: String { hermesHome.appendingPathComponent("scripts/brain-ingest-all.sh").path }
    var doctorBin: String { home.appendingPathComponent(".local/bin/ia-doctor").path }
    var reviewDirURL: URL { home.appendingPathComponent("Downloads/A_Verifier_Supprimer") }

    lazy var brainDB = BrainDatabase(dbPath: brainDbPath)

    var onACPower: Bool { telemetry.onACPower }
    var engineDisplayName: String { detectedEngine.shortName }

    init() {
        loadConfig()
        loadPowerPolicy()
        refreshLoginItemStatus()
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.systemReduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
                self?.onAppearanceChange?()
            }
        }
    }

    deinit {
        if let obs = accessibilityObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
        }
    }

    func updateAppearancePreferences() {
        saveConfig()
        onAppearanceChange?()
    }

    func loadConfig() {
        if let data = try? Data(contentsOf: configURL),
           let decoded = try? JSONDecoder().decode(AppConfig.self, from: data) {
            config = decoded
        }
        if config.splashLaunchAgent.isEmpty {
            config.splashLaunchAgent = DeckTelemetry.detectSplashLaunchAgent(home: home) ?? ""
        }
    }

    func saveConfig() {
        try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(config) {
            try? data.write(to: configURL, options: .atomic)
        }
        showToast("Configuration enregistrée")
    }

    func selectInferenceEngine(_ engine: InferenceEngineKind) {
        let oldDefault = config.inferenceEngine.defaultURL
        config.inferenceEngine = engine
        if config.splashURL.isEmpty || config.splashURL == oldDefault {
            config.splashURL = engine.defaultURL
        }
        saveConfig()
        refreshAll(force: true)
    }

    func loadPowerPolicy() {
        if let data = try? Data(contentsOf: powerPolicyURL),
           let decoded = try? JSONDecoder().decode(PowerPolicy.self, from: data) {
            powerPolicy = decoded
        }
    }

    func savePowerPolicy() {
        try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(powerPolicy) {
            try? data.write(to: powerPolicyURL, options: .atomic)
        }
    }

    func resetPowerPolicy() {
        powerPolicy = PowerPolicy()
        savePowerPolicy()
        applyPowerPolicyIfNeeded(force: true)
        showToast("Règles réinitialisées")
    }

    var splashLaunchLabel: String {
        config.splashLaunchAgent.isEmpty ? (DeckTelemetry.detectSplashLaunchAgent(home: home) ?? "") : config.splashLaunchAgent
    }

    var splashPlistPath: String {
        let label = splashLaunchLabel
        guard !label.isEmpty else { return "" }
        return home.appendingPathComponent("Library/LaunchAgents/\(label).plist").path
    }

    var currentExecutablePath: String {
        Bundle.main.executableURL?.path ?? CommandLine.arguments[0]
    }

    // MARK: - Refresh (avec anti-réentrance + cache mtime)

    /// Version ultra-légère exécutée toutes les 20 s quand aucune fenêtre n'est visible.
    func refreshBackgroundPolicyOnly() {
        let ecoForcePath = ecoForceURL.path
        let splashUnloadedPath = splashUnloadedURL.path
        let baseURL = config.resolvedSplashURL
        let preferredEngine = config.inferenceEngine

        DispatchQueue.global(qos: .background).async { [weak self] in
            let pInfo = DeckTelemetry.readPowerInfo()
            let eco = FileManager.default.fileExists(atPath: ecoForcePath)
            let spUnloaded = FileManager.default.fileExists(atPath: splashUnloadedPath)
            let (_, gpuMem) = DeckTelemetry.readGpuStats()
            let snap = InferenceEngineClient.probe(baseURL: baseURL, preferred: preferredEngine, fallbackGpuMemGB: gpuMem)

            DispatchQueue.main.async {
                guard let self else { return }
                let prevStatus = (self.splashHealthy, self.ecoForced, self.telemetry.onACPower)
                if pInfo.valid && self.telemetry.powerInfo != pInfo {
                    self.telemetry.powerInfo = pInfo
                }
                if self.ecoForced != eco { self.ecoForced = eco }
                if self.splashUnloaded != spUnloaded { self.splashUnloaded = spUnloaded }
                if self.splashHealthy != snap.online { self.splashHealthy = snap.online }
                if self.detectedEngine != snap.detectedEngine { self.detectedEngine = snap.detectedEngine }
                if self.engineSupportsGpuShare != snap.supportsGpuShare { self.engineSupportsGpuShare = snap.supportsGpuShare }
                if self.engineSupportsUnload != snap.supportsUnload { self.engineSupportsUnload = snap.supportsUnload }
                self.applyPowerPolicyIfNeeded()
                let newStatus = (self.splashHealthy, self.ecoForced, self.telemetry.onACPower)
                if prevStatus != newStatus { self.onStatusChange?() }
            }
        }
    }

    func refreshAll(force: Bool = false) {
        guard !isRefreshingAll else { return }
        isRefreshingAll = true

        let baseURL = config.resolvedSplashURL
        let preferredEngine = config.inferenceEngine
        let ecoForcePath = ecoForceURL.path
        let splashUnloadedPath = splashUnloadedURL.path
        let discordAllowPath = discordAllowURL.path
        let autoPath = autopilotLogURL
        let jobsPath = jobsJsonURL
        let db = brainDB
        let dbURL = brainDbURL
        let walURL = brainWalURL
        let cfgURL = hermesConfigURL
        let ingestPath = ingestScriptPath
        let imsgPath = cacheDir.appendingPathComponent("mon_imsg.state")
        let waPath = cacheDir.appendingPathComponent("mon_wa.state")
        let (tLabel, tWarn) = DeckTelemetry.thermalInfo()

        let prevBrainMtime = lastBrainMtime
        let prevWalMtime = lastBrainWalMtime
        let prevJobsMtime = lastJobsMtime
        let prevAutoMtime = lastAutopilotMtime
        let prevCfgMtime = lastConfigMtime

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let gw = DeckTelemetry.checkProcess("gateway run")
            let (_, gpuMem) = DeckTelemetry.readGpuStats()
            let snap = InferenceEngineClient.probe(baseURL: baseURL, preferred: preferredEngine, fallbackGpuMemGB: gpuMem)
            let pInfo = DeckTelemetry.readPowerInfo()
            let eco = FileManager.default.fileExists(atPath: ecoForcePath)
            let spUnloaded = FileManager.default.fileExists(atPath: splashUnloadedPath)
            let disc = FileManager.default.fileExists(atPath: discordAllowPath)

            // Cache mtime : ne relit les fichiers/DB que si modifiés !
            let autoMtime = DeckTelemetry.fileModDate(autoPath)
            let actions: [ActionItem]? = (force || autoMtime != prevAutoMtime || prevAutoMtime == nil)
                ? (try? String(contentsOf: autoPath, encoding: .utf8)).map { DeckParsers.parseActions(text: $0, limit: 25) }
                : nil

            let jobsMtime = DeckTelemetry.fileModDate(jobsPath)
            let crons: [CronJobItem]? = (force || jobsMtime != prevJobsMtime || prevJobsMtime == nil)
                ? (try? Data(contentsOf: jobsPath)).map { DeckParsers.parseCronJobs($0) }
                : nil

            let brainMtime = DeckTelemetry.fileModDate(dbURL)
            let walMtime = DeckTelemetry.fileModDate(walURL)
            let needBrainReload = force || brainMtime != prevBrainMtime || walMtime != prevWalMtime || prevBrainMtime == nil
            let bStats: BrainStats? = needBrainReload ? db.stats() : nil
            let mems: [MemoryItem]? = needBrainReload ? db.listMemories(kind: nil, limit: 500) : nil

            let cfgMtime = DeckTelemetry.fileModDate(cfgURL)
            let mcp: MCPIntegrationStatus? = (force || cfgMtime != prevCfgMtime || prevCfgMtime == nil)
                ? HermesMCPConfigurator.inspect(configPath: cfgURL.path)
                : nil

            let hasIngest = FileManager.default.isExecutableFile(atPath: ingestPath)
            let loginStatus = LoginItemManager.currentStatus()
            let imsg = (try? String(contentsOf: imsgPath, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "—"
            let wa = (try? String(contentsOf: waPath, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "—"

            DispatchQueue.main.async {
                guard let self else { return }
                defer { self.isRefreshingAll = false }

                let oldIconKey = (self.gatewayRunning, self.splashHealthy, self.ecoForced, self.telemetry.onACPower)

                if self.gatewayRunning != gw { self.gatewayRunning = gw }
                if self.detectedEngine != snap.detectedEngine { self.detectedEngine = snap.detectedEngine }
                if self.engineSupportsGpuShare != snap.supportsGpuShare { self.engineSupportsGpuShare = snap.supportsGpuShare }
                if self.engineSupportsUnload != snap.supportsUnload { self.engineSupportsUnload = snap.supportsUnload }
                if self.splashHealthy != snap.online { self.splashHealthy = snap.online }
                if self.splashUnloaded != spUnloaded { self.splashUnloaded = spUnloaded }
                let newMemLabel = snap.online ? "En ligne · \(snap.memoryLabel)" : (spUnloaded ? "Déchargé" : "Hors ligne")
                if self.splashMemLabel != newMemLabel { self.splashMemLabel = newMemLabel }
                if !snap.modelName.isEmpty && self.activeModelName != snap.modelName { self.activeModelName = snap.modelName }
                if !snap.contextLabel.isEmpty && self.maxContextLabel != snap.contextLabel { self.maxContextLabel = snap.contextLabel }

                if let m = snap.metrics {
                    self.telemetry.splashInfOnline = true
                    if self.lastAppliedGpuShare == nil && self.currentGpuShare != m.gpuSharePercent {
                        self.currentGpuShare = m.gpuSharePercent
                    }
                    if m.ttftP50Ms > 0 { self.telemetry.splashTTFTMs = m.ttftP50Ms }
                    if m.itlP50Ms > 0 { self.telemetry.splashITLMS = m.itlP50Ms }
                    if m.decodeAvgTokS > 0 {
                        self.telemetry.splashDecodeAvgTokS = m.decodeAvgTokS
                        if self.telemetry.decodeHistory.isEmpty {
                            self.telemetry.appendHistory(&self.telemetry.decodeHistory, m.decodeAvgTokS)
                        }
                    }
                    if m.prefillAvgTokS > 0 { self.telemetry.splashPrefillAvgTokS = m.prefillAvgTokS }
                }

                if pInfo.valid {
                    self.telemetry.powerInfo = pInfo
                    self.telemetry.appendHistory(&self.telemetry.powerWattsHistory, pInfo.systemLoadWatts)
                }
                if self.ecoForced != eco { self.ecoForced = eco }
                if self.discordAllowedOnBattery != disc { self.discordAllowedOnBattery = disc }
                if self.thermalLabel != tLabel { self.thermalLabel = tLabel }
                if self.thermalWarning != tWarn { self.thermalWarning = tWarn }

                if let bStats, self.brainStats != bStats { self.brainStats = bStats }
                if let mems, self.brainMemories != mems { self.brainMemories = mems }
                if needBrainReload {
                    self.lastBrainMtime = brainMtime
                    self.lastBrainWalMtime = walMtime
                }
                if let mcp, self.mcpStatus != mcp { self.mcpStatus = mcp }
                if cfgMtime != prevCfgMtime || prevCfgMtime == nil { self.lastConfigMtime = cfgMtime }
                if self.hasIngestScript != hasIngest { self.hasIngestScript = hasIngest }
                if self.loginItemStatus != loginStatus { self.loginItemStatus = loginStatus }
                if let crons, self.cronJobs != crons { self.cronJobs = crons }
                if jobsMtime != prevJobsMtime || prevJobsMtime == nil { self.lastJobsMtime = jobsMtime }
                if let actions, self.recentActions != actions { self.recentActions = actions }
                if autoMtime != prevAutoMtime || prevAutoMtime == nil { self.lastAutopilotMtime = autoMtime }
                if self.imsgState != imsg { self.imsgState = imsg }
                if self.waState != wa { self.waState = wa }

                self.applyPowerPolicyIfNeeded()

                let newIconKey = (self.gatewayRunning, self.splashHealthy, self.ecoForced, self.telemetry.onACPower)
                if oldIconKey != newIconKey {
                    self.onStatusChange?()
                }
            }
        }
    }

    func refreshTelemetry() {
        guard !isRefreshingTelemetry else { return }
        isRefreshingTelemetry = true

        let baseURL = config.resolvedSplashURL
        let engine = detectedEngine
        let prevTicks = prevCpuTicks
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let ticks = DeckTelemetry.readCpuTicks()
            let cpuPct = DeckTelemetry.computeCpuPercent(prev: prevTicks, current: ticks)
            let (ramUsed, ramTotal) = DeckTelemetry.readMemoryGB()
            let (gpuPct, gpuMem) = DeckTelemetry.readGpuStats()
            let pInfo = DeckTelemetry.readPowerInfo()
            let m = InferenceEngineClient.fetchMetrics(baseURL: baseURL, engine: engine)

            DispatchQueue.main.async {
                guard let self else { return }
                defer { self.isRefreshingTelemetry = false }

                self.prevCpuTicks = ticks
                self.lastTelemetryRefreshAt = Date()
                let t = self.telemetry
                t.systemStats = SystemStats(cpuPercent: cpuPct, gpuPercent: gpuPct, ramUsedGB: ramUsed, ramTotalGB: ramTotal, gpuMemGB: gpuMem)
                t.appendHistory(&t.cpuHistory, cpuPct)
                t.appendHistory(&t.gpuHistory, gpuPct)
                t.appendHistory(&t.ramHistory, t.systemStats.ramPercent)
                if pInfo.valid {
                    t.powerInfo = pInfo
                    t.appendHistory(&t.powerWattsHistory, pInfo.systemLoadWatts)
                }

                guard let m else {
                    if engine == .splash || engine == .llamaCpp {
                        if t.splashInfOnline { t.splashInfOnline = false }
                    } else if t.splashInfOnline != self.splashHealthy {
                        t.splashInfOnline = self.splashHealthy
                    }
                    return
                }
                if !t.splashInfOnline { t.splashInfOnline = true }
                if self.engineSupportsGpuShare && self.lastAppliedGpuShare == nil && self.currentGpuShare != m.gpuSharePercent {
                    self.currentGpuShare = m.gpuSharePercent
                }
                if let prev = self.prevMetrics {
                    let dTok = m.decodeTokens - prev.decodeTokens
                    let dMs = m.decodeWallMs - prev.decodeWallMs
                    if dMs > 0 && dTok > 0 {
                        let rate = dTok / (dMs / 1000.0)
                        t.splashDecodeTokS = rate
                        t.lastInferenceActivity = Date()
                        t.appendHistory(&t.decodeHistory, rate)
                    }
                    let pTok = m.prefillTokens - prev.prefillTokens
                    let pMs = m.prefillWallMs - prev.prefillWallMs
                    if pMs > 0 && pTok > 0 {
                        t.splashPrefillTokS = pTok / (pMs / 1000.0)
                        t.lastInferenceActivity = Date()
                    }
                }
                if m.ttftP50Ms > 0 { t.splashTTFTMs = m.ttftP50Ms }
                if m.itlP50Ms > 0 { t.splashITLMS = m.itlP50Ms }
                if m.decodeAvgTokS > 0 {
                    t.splashDecodeAvgTokS = m.decodeAvgTokS
                    if t.decodeHistory.isEmpty { t.appendHistory(&t.decodeHistory, m.decodeAvgTokS) }
                }
                if m.prefillAvgTokS > 0 { t.splashPrefillAvgTokS = m.prefillAvgTokS }
                self.prevMetrics = m
            }
        }
    }

    func showToast(_ msg: String) {
        toastMessage = msg
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) { [weak self] in
            if self?.toastMessage == msg { self?.toastMessage = nil }
        }
    }

    // MARK: - Power Policy

    func setPowerMode(_ mode: String) {
        powerPolicy.mode = mode
        savePowerPolicy()
        applyPowerPolicyIfNeeded(force: true)
        showToast(mode == "auto" ? "Mode Auto" : (mode == "eco" ? "Mode Éco (50%)" : "Mode Perf (\(powerPolicy.acGpuShare)%)"))
    }

    func setManualGpuShare(_ percent: Int) {
        guard engineSupportsGpuShare else { return }
        let clamped = PowerPolicyEngine.clamp(percent)
        currentGpuShare = clamped
        if powerPolicy.mode == "auto" { powerPolicy.mode = "perf" }
        if powerPolicy.mode == "perf" { powerPolicy.acGpuShare = clamped }
        else { powerPolicy.lowBattGpuShare = clamped }
        savePowerPolicy()
        lastAppliedGpuShare = clamped
        let baseURL = config.resolvedSplashURL
        DispatchQueue.global(qos: .userInitiated).async {
            InferenceEngineClient.postSplashGpuShare(baseURL: baseURL, percent: clamped)
        }
    }

    func applyPowerPolicyIfNeeded(force: Bool = false) {
        let interactive = telemetry.lastInferenceActivity.map { Date().timeIntervalSince($0) < 12 } ?? false
        let decision = PowerPolicyEngine.evaluate(
            policy: powerPolicy,
            power: telemetry.powerInfo,
            previousBand: lastBatteryBand,
            isInteractiveActive: interactive,
            splashHealthy: splashHealthy,
            splashUnloaded: splashUnloaded,
            autoUnloadedByPolicy: autoUnloadedByPolicy
        )
        lastBatteryBand = decision.band

        if decision.shouldUnload && engineSupportsUnload {
            autoUnloadedByPolicy = true
            toggleUnloadModel()
            return
        }
        if decision.shouldReload && detectedEngine == .splash {
            autoUnloadedByPolicy = false
            toggleUnloadModel()
            return
        }
        guard engineSupportsGpuShare, splashHealthy, !splashUnloaded else { return }
        if force || lastAppliedGpuShare != decision.gpuShare {
            lastAppliedGpuShare = decision.gpuShare
            currentGpuShare = decision.gpuShare
            let baseURL = config.resolvedSplashURL
            DispatchQueue.global(qos: .utility).async {
                InferenceEngineClient.postSplashGpuShare(baseURL: baseURL, percent: decision.gpuShare)
            }
        }
    }

    // MARK: - Actions

    func toggleEcoMode(_ enabled: Bool) {
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        if enabled { try? "1\n".write(to: ecoForceURL, atomically: true, encoding: .utf8) }
        else { try? FileManager.default.removeItem(at: ecoForceURL) }
        ecoForced = enabled
        onStatusChange?()
    }

    func toggleDiscordBattery(_ allowed: Bool) {
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        if allowed { try? "1\n".write(to: discordAllowURL, atomically: true, encoding: .utf8) }
        else { try? FileManager.default.removeItem(at: discordAllowURL) }
        discordAllowedOnBattery = allowed
        onStatusChange?()
    }

    func togglePauseGateway() {
        let bin = hermesBin
        let wasRunning = gatewayRunning
        showToast(wasRunning ? "Mise en pause gateway…" : "Démarrage gateway…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = DeckTelemetry.runSync(bin, args: ["gateway", wasRunning ? "stop" : "start"])
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.refreshAll(force: true) }
        }
    }

    func restartGateway() {
        let bin = hermesBin
        showToast("Redémarrage gateway…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = DeckTelemetry.runSync(bin, args: ["gateway", "restart"])
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { self?.refreshAll(force: true) }
        }
    }

    func restartSplash() {
        guard detectedEngine == .splash else {
            refreshAll(force: true)
            showToast("Reconnexion à \(engineDisplayName)…")
            return
        }
        let label = splashLaunchLabel
        guard !label.isEmpty else { showToast("LaunchAgent Splash introuvable"); return }
        let uid = getuid()
        showToast("Redémarrage Splash…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = DeckTelemetry.runSync("/bin/launchctl", args: ["kickstart", "-k", "gui/\(uid)/\(label)"])
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { self?.refreshAll(force: true) }
        }
    }

    func toggleUnloadSplash() { toggleUnloadModel() }

    func toggleUnloadModel() {
        if detectedEngine == .ollama {
            let baseURL = config.resolvedSplashURL
            let model = activeModelName
            showToast("Déchargement \(model)…")
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let ok = InferenceEngineClient.unloadOllama(baseURL: baseURL, model: model)
                DispatchQueue.main.async {
                    self?.showToast(ok ? "Modèle déchargé (Ollama)" : "Échec du déchargement")
                    self?.refreshAll(force: true)
                }
            }
            return
        }

        let label = splashLaunchLabel
        let plist = splashPlistPath
        guard !label.isEmpty, !plist.isEmpty else { showToast("LaunchAgent Splash introuvable"); return }
        let uid = getuid()
        if splashUnloaded || !splashHealthy {
            try? FileManager.default.removeItem(at: splashUnloadedURL)
            splashUnloaded = false
            showToast("Chargement du modèle…")
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let (code, _) = DeckTelemetry.runSync("/bin/launchctl", args: ["bootstrap", "gui/\(uid)", plist])
                if code != 0 { _ = DeckTelemetry.runSync("/bin/launchctl", args: ["kickstart", "-k", "gui/\(uid)/\(label)"]) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { self?.refreshAll(force: true) }
            }
        } else {
            try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
            try? "1\n".write(to: splashUnloadedURL, atomically: true, encoding: .utf8)
            splashUnloaded = true
            splashHealthy = false
            splashMemLabel = "Déchargé"
            showToast("Déchargement du modèle…")
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                _ = DeckTelemetry.runSync("/bin/launchctl", args: ["bootout", "gui/\(uid)/\(label)"])
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { self?.refreshAll(force: true) }
            }
        }
    }

    // MARK: - Brain (native SQLite + FTS5 + MCP)

    func searchBrain() {
        let q = brainQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            brainSearchResults = []
            return
        }
        brainSearching = true
        let db = brainDB
        let kindFilter = brainKindFilter
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let hits = db.search(query: q, kind: kindFilter == "all" ? nil : kindFilter, limit: 80)
            DispatchQueue.main.async {
                self?.brainSearchResults = hits
                self?.brainSearching = false
            }
        }
    }

    func addMemory(kind: String, subject: String, content: String, tags: String, importance: Int) {
        let db = brainDB
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let id = db.remember(content: content, kind: kind, subject: subject, tags: tags, importance: importance, source: "hermesdeck")
            let stats = db.stats()
            let mems = db.listMemories(kind: nil, limit: 500)
            DispatchQueue.main.async {
                self?.brainStats = stats
                self?.brainMemories = mems
                self?.lastBrainMtime = DeckTelemetry.fileModDate(self?.brainDbURL ?? URL(fileURLWithPath: "/"))
                self?.showToast(id != nil ? "Souvenir enregistré (#\(id!))" : "Erreur lors de l'ajout")
                if let q = self?.brainQuery, !q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self?.searchBrain()
                }
            }
        }
    }

    func forgetMemory(_ id: Int) {
        let db = brainDB
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = db.forget(id: id)
            let stats = db.stats()
            let mems = db.listMemories(kind: nil, limit: 500)
            DispatchQueue.main.async {
                self?.brainStats = stats
                self?.brainMemories = mems
                self?.brainSearchResults.removeAll { $0.id == id }
                self?.lastBrainMtime = DeckTelemetry.fileModDate(self?.brainDbURL ?? URL(fileURLWithPath: "/"))
                self?.showToast("Souvenir archivé")
            }
        }
    }

    func connectMCPToHermes() {
        let cfgPath = hermesConfigURL.path
        let exePath = currentExecutablePath
        do {
            let msg = try HermesMCPConfigurator.installIntoHermesConfig(configPath: cfgPath, executablePath: exePath)
            mcpStatus = HermesMCPConfigurator.inspect(configPath: cfgPath)
            lastConfigMtime = DeckTelemetry.fileModDate(hermesConfigURL)
            showToast(msg)
        } catch {
            showToast("Erreur MCP : \(error.localizedDescription)")
        }
    }

    func copyMCPSnippet() {
        let snippet = HermesMCPConfigurator.yamlSnippet(executablePath: currentExecutablePath)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(snippet, forType: .string)
        showToast("Config YAML MCP copiée")
    }

    func runConversationIngest() {
        guard hasIngestScript, !ingestRunning else { return }
        ingestRunning = true
        ingestOutput = "Ingestion en cours…"
        let script = ingestScriptPath
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let (code, out) = DeckTelemetry.runSync("/bin/bash", args: [script])
            DispatchQueue.main.async {
                self?.ingestRunning = false
                self?.ingestOutput = code == 0 ? (out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Terminé." : String(out.prefix(240))) : "Erreur (\(code))"
                self?.refreshAll(force: true)
            }
        }
    }

    func runCronNow(_ job: CronJobItem) {
        let bin = hermesBin
        showToast("Exécution de \(job.name)…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = DeckTelemetry.runSync(bin, args: ["cron", "run", job.id])
            DispatchQueue.main.async { self?.refreshAll(force: true) }
        }
    }

    func toggleCronEnabled(_ job: CronJobItem, enabled: Bool) {
        let bin = hermesBin
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = DeckTelemetry.runSync(bin, args: ["cron", enabled ? "resume" : "pause", job.id])
            DispatchQueue.main.async { self?.refreshAll(force: true) }
        }
    }

    func refreshLoginItemStatus() {
        let status = LoginItemManager.currentStatus()
        if loginItemStatus != status { loginItemStatus = status }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        let result = LoginItemManager.setEnabled(enabled, executablePath: currentExecutablePath)
        loginItemStatus = result.status
        showToast(result.message)
    }

    func openLoginItemsSettings() {
        LoginItemManager.openSystemSettings()
    }

    func openHermesApp() {
        let url = URL(fileURLWithPath: config.hermesAppPath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            showToast("Hermes.app introuvable")
            return
        }
        NSWorkspace.shared.open(url)
    }

    func openReviewDir() {
        try? FileManager.default.createDirectory(at: reviewDirURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(reviewDirURL)
    }

    func openLogs() {
        NSWorkspace.shared.open(hermesHome.appendingPathComponent("logs"))
    }

    func runDoctorInTerminal() {
        guard FileManager.default.isExecutableFile(atPath: doctorBin) else {
            showToast("Outil de diagnostic introuvable")
            return
        }
        let escaped = doctorBin
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = "tell application \"Terminal\" to do script \"\(escaped)\"\ntell application \"Terminal\" to activate"
        if let apple = NSAppleScript(source: script) {
            var err: NSDictionary?
            apple.executeAndReturnError(&err)
        }
    }

    // MARK: - Companion Server (iPhone VPN Remote)

    func startCompanionIfEnabled() {
        phoneNodeHub.onStatusChange = { [weak self] st in
            DispatchQueue.main.async {
                self?.phoneNodeStatus = st
            }
        }
        companionServer.onStatusUpdate = { [weak self] status in
            DispatchQueue.main.async {
                guard let self else { return }
                self.companionRunning = status.running
                self.companionURL = status.primaryURL
                self.companionAllURLs = status.allReachableURLs
                self.companionIsVPN = status.isVPN
                self.companionClientsCount = status.activeClients
                self.companionBoundHosts = status.boundHosts
            }
        }
        if config.companionEnabled {
            companionServer.start(bindHost: config.companionBindHost, port: config.companionPort)
        } else {
            companionServer.stop()
        }
    }

    func stopCompanion() {
        companionServer.stop()
    }

    func setCompanionEnabled(_ enabled: Bool) {
        config.companionEnabled = enabled
        saveConfig()
        if enabled {
            companionServer.start(bindHost: config.companionBindHost, port: config.companionPort)
            showToast("Compagnon iPhone activé")
        } else {
            companionServer.stop()
            activePairingPayload = nil
            cachedPairingQRImage = nil
            pairingExpiresAt = nil
            showToast("Compagnon iPhone désactivé")
        }
    }

    func restartCompanion() {
        guard config.companionEnabled else { return }
        companionServer.start(bindHost: config.companionBindHost, port: config.companionPort)
        showToast("Serveur compagnon redémarré")
    }

    func generatePairingQR() {
        if !companionRunning {
            setCompanionEnabled(true)
        }
        let detectedList = CompanionAuth.detectAllReachableHosts(configuredBindHost: config.companionBindHost)
        var urls = detectedList.map { "http://\($0.host):\(config.companionPort)" }
        if let bonjourURL = CompanionAuth.localBonjourHost(port: config.companionPort), !urls.contains(bonjourURL) {
            urls.append(bonjourURL)
        }
        let primaryURL = urls.first ?? "http://127.0.0.1:\(config.companionPort)"
        let fallbackURLs = Array(urls.dropFirst())
        let (code, expires) = companionAuth.issuePairingCode(ttl: 300)
        let payload = PairingPayload(
            version: 1,
            baseURL: primaryURL,
            pairCode: code,
            hostName: CompanionAuth.hostDisplayName(),
            fallbackURLs: fallbackURLs
        )
        // Generate QR NSImage ONCE so the 1s countdown never regenerates/flickers the QR bitmap!
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        if let data = try? enc.encode(payload),
           let filter = CIFilter(name: "CIQRCodeGenerator") {
            filter.setValue(data, forKey: "inputMessage")
            filter.setValue("M", forKey: "inputCorrectionLevel")
            if let output = filter.outputImage {
                let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
                let ctx = CIContext()
                if let cgImage = ctx.createCGImage(scaled, from: scaled.extent) {
                    cachedPairingQRImage = NSImage(cgImage: cgImage, size: NSSize(width: 176, height: 176))
                }
            }
        }
        activePairingPayload = payload
        pairingExpiresAt = expires
        companionURL = primaryURL
        companionAllURLs = urls
        companionIsVPN = detectedList.first?.isVPN ?? false

        pairingClearTask?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if let exp = self.pairingExpiresAt, Date() >= exp {
                    self.activePairingPayload = nil
                    self.cachedPairingQRImage = nil
                    self.pairingExpiresAt = nil
                }
            }
        }
        pairingClearTask = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 301, execute: work)
    }

    func copyCompanionURL() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(companionURL, forType: .string)
        showToast("URL Compagnon copiée")
    }

    func copyPairingCode() {
        guard let code = activePairingPayload?.pairCode else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(code, forType: .string)
        showToast("Code d'appairage copié")
    }

    func revokeCompanionToken() {
        companionAuth.revokeAndRegenerateToken()
        activePairingPayload = nil
        cachedPairingQRImage = nil
        pairingExpiresAt = nil
        pairingClearTask?.cancel()
        showToast("Jeton révoqué — ré-appairez l'iPhone")
    }

    func refreshTelemetryIfStale(maxAge: TimeInterval) {
        let stale = lastTelemetryRefreshAt.map { Date().timeIntervalSince($0) > maxAge } ?? true
        if stale {
            refreshTelemetry()
        }
    }

    func buildDeckSnapshot(clientsCount: Int) -> DeckSnapshotDTO {
        let t = telemetry
        return DeckSnapshotDTO(
            timestamp: Date(),
            hostName: CompanionAuth.hostDisplayName(),
            cpuPercent: t.systemStats.cpuPercent,
            gpuPercent: t.systemStats.gpuPercent,
            gpuMemGB: t.systemStats.gpuMemGB,
            ramUsedGB: t.systemStats.ramUsedGB,
            ramTotalGB: t.systemStats.ramTotalGB,
            powerWatts: t.powerInfo.systemLoadWatts,
            batteryPercent: t.powerInfo.percent,
            onAC: t.powerInfo.onAC,
            bypassActive: t.powerInfo.bypassActive,
            thermalLabel: thermalLabel,
            thermalWarning: thermalWarning,
            gatewayRunning: gatewayRunning,
            splashHealthy: splashHealthy,
            splashUnloaded: splashUnloaded,
            activeEngine: engineDisplayName,
            activeModel: activeModelName,
            maxContextLabel: maxContextLabel,
            gpuShare: currentGpuShare,
            decodeTokS: t.splashDecodeTokS,
            prefillTokS: t.splashPrefillTokS,
            ttftMs: t.splashTTFTMs,
            itlMs: t.splashITLMS,
            decodeAvgTokS: t.splashDecodeAvgTokS,
            prefillAvgTokS: t.splashPrefillAvgTokS,
            brainTotal: brainStats.active,
            brainArchived: brainStats.archived,
            brainKindCounts: brainStats.byKind,
            cronCount: cronJobs.count,
            companionClientsCount: clientsCount
        )
    }
}
