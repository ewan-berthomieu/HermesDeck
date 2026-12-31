import Foundation
import HermesDeckCore
import Network
import UIKit

@MainActor
final class ConnectionManager: ObservableObject {
    @Published var baseURL: String = ""
    @Published var fallbackURLs: [String] = []
    @Published var discoveredURLs: [String] = []
    @Published var token: String = ""
    @Published var hostName: String = ""
    @Published var isPaired: Bool = false
    @Published var isOnline: Bool = false
    @Published var latencyMs: Int?
    @Published var lastError: String?
    @Published var activeProfile: String = "default"
    @Published var availableProfiles: [String] = ["default", "discord-projet"]
    @Published var showPairingSheet: Bool = false

    private(set) var client: RemoteClient?
    private var healthTask: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    private var pathDebounceTask: Task<Void, Never>?
    private var bonjourBrowser: NWBrowser?
    private var bonjourResolvers: [String: NWConnection] = [:]
    private var lastEndpointsSync: Date = .distantPast
    private let netQueue = DispatchQueue(label: "ai.mox.ios.network", qos: .utility)

    enum Keys {
        static let baseURL = "companion_base_url"
        static let fallbackURLs = "companion_fallback_urls"
        static let token = "companion_token"
        static let hostName = "companion_host_name"
        static let profile = "active_hermes_profile"
    }

    init() {
        let savedURL = KeychainStore.load(key: Keys.baseURL) ?? ""
        let savedToken = KeychainStore.load(key: Keys.token) ?? ""
        let savedHost = KeychainStore.load(key: Keys.hostName) ?? ""
        let savedFallbacks = Self.decodeURLList(KeychainStore.load(key: Keys.fallbackURLs))
        let savedProfile = UserDefaults.standard.string(forKey: Keys.profile) ?? "default"
        self.activeProfile = savedProfile
        if !savedURL.isEmpty && !savedToken.isEmpty {
            self.baseURL = savedURL
            self.fallbackURLs = savedFallbacks
            self.token = savedToken
            self.hostName = savedHost
            self.isPaired = true
            self.client = RemoteClient(baseURL: savedURL, token: savedToken)
            startNetworkObservers()
            startHealthLoop()
        } else {
            self.showPairingSheet = true
        }
    }

    func setProfile(_ profile: String) {
        let cleaned = profile.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        activeProfile = cleaned
        if !availableProfiles.contains(cleaned) {
            availableProfiles.append(cleaned)
        }
        UserDefaults.standard.set(cleaned, forKey: Keys.profile)
        IOSHaptics.light()
    }

    /// Tries `payload.baseURL`, every fallback, and permanent relay URLs with a fast 5 s timeout.
    /// Automatically picks whichever route (LAN Wi-Fi, Bonjour, Relay, or WireGuard VPN) responds first.
    func pair(with payload: PairingPayload) async throws {
        var candidates: [String] = []
        for raw in [payload.baseURL] + discoveredURLs + payload.fallbackURLs + CompanionNetworkHelpers.defaultRelayURLs {
            let norm = CompanionNetworkHelpers.normalizedBaseURL(raw)
            if !norm.isEmpty && !candidates.contains(norm) {
                candidates.append(norm)
            }
        }
        guard !candidates.isEmpty else {
            throw RemoteClientError.invalidURL
        }

        var lastErr: Error?
        for candidate in candidates {
            let tempClient = RemoteClient(baseURL: candidate, token: "", timeout: 5)
            do {
                let resp = try await tempClient.exchangePairCode(
                    payload.pairCode,
                    deviceName: UIDevice.current.name
                )
                let others = candidates.filter { $0 != candidate }
                applyCredentials(url: candidate, fallbackURLs: others, token: resp.token, hostName: resp.hostName)
                await checkHealth()
                IOSHaptics.success()
                return
            } catch let err as RemoteClientError {
                if case .unauthorized = err {
                    throw err
                }
                lastErr = err
            } catch {
                lastErr = error
            }
        }
        throw lastErr ?? RemoteClientError.httpStatus(0, "Aucune adresse du Mac n'a répondu (vérifiez Wi-Fi ou WireGuard).")
    }

    func pairManual(url: String, tokenOrCode: String, isPairCode: Bool) async throws {
        let normalized = CompanionNetworkHelpers.normalizedBaseURL(url)
        let trimmed = tokenOrCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, !trimmed.isEmpty else {
            throw RemoteClientError.invalidURL
        }
        if isPairCode {
            let payload = PairingPayload(baseURL: normalized, pairCode: trimmed, hostName: "")
            try await pair(with: payload)
        } else {
            let testClient = RemoteClient(baseURL: normalized, token: trimmed, timeout: 5)
            let snap = try await testClient.fetchSnapshot()
            applyCredentials(url: normalized, fallbackURLs: CompanionNetworkHelpers.defaultRelayURLs, token: trimmed, hostName: snap.hostName)
            isOnline = true
            lastError = nil
            IOSHaptics.success()
        }
    }

    func disconnect() {
        healthTask?.cancel()
        healthTask = nil
        stopNetworkObservers()
        KeychainStore.delete(key: Keys.baseURL)
        KeychainStore.delete(key: Keys.fallbackURLs)
        KeychainStore.delete(key: Keys.token)
        KeychainStore.delete(key: Keys.hostName)
        baseURL = ""
        fallbackURLs = []
        discoveredURLs = []
        token = ""
        hostName = ""
        isPaired = false
        isOnline = false
        latencyMs = nil
        client = nil
        lastError = nil
        showPairingSheet = true
    }

    func checkHealth() async {
        guard let client, !baseURL.isEmpty else {
            isOnline = false
            return
        }
        // 1. Fast probe on the current active URL (2.5 s timeout)
        let t0 = Date()
        do {
            let probe = RemoteClient(baseURL: baseURL, token: token, timeout: 2.5)
            _ = try await probe.ping()
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            isOnline = true
            latencyMs = ms
            lastError = nil
            await refreshEndpointsIfNeeded()
            return
        } catch {
            lastError = error.localizedDescription
        }

        // 2. Parallel auto-failover across Bonjour-discovered, fallbacks, permanent LXC102 relays & `.local`
        let candidates = Self.candidateURLs(
            baseURL: baseURL,
            fallbackURLs: fallbackURLs,
            hostName: hostName,
            discoveredURLs: discoveredURLs
        ).filter { $0 != baseURL }
        let currentToken = token

        let winner = await withTaskGroup(of: (url: String, latencyMs: Int)?.self) { group -> (url: String, latencyMs: Int)? in
            for candidate in candidates {
                group.addTask {
                    let probe = RemoteClient(baseURL: candidate, token: currentToken, timeout: 2.5)
                    let tc = Date()
                    if (try? await probe.ping()) == true {
                        return (url: candidate, latencyMs: Int(Date().timeIntervalSince(tc) * 1000))
                    }
                    return nil
                }
            }
            for await result in group {
                if let hit = result {
                    group.cancelAll()
                    return hit
                }
            }
            return nil
        }

        if let winner {
            let remaining = ([baseURL] + candidates).filter { $0 != winner.url }
            let dedup = Array(NSOrderedSet(array: remaining)) as? [String] ?? remaining
            baseURL = winner.url
            fallbackURLs = dedup
            KeychainStore.save(key: Keys.baseURL, value: winner.url)
            KeychainStore.save(key: Keys.fallbackURLs, value: Self.encodeURLList(dedup))
            await client.updateCredentials(baseURL: winner.url, token: token)
            isOnline = true
            latencyMs = winner.latencyMs
            lastError = nil
            await refreshEndpointsIfNeeded(force: true)
            return
        }

        isOnline = false
        latencyMs = nil
    }

    private func refreshEndpointsIfNeeded(force: Bool = false) async {
        guard let client, force || Date().timeIntervalSince(lastEndpointsSync) > 60 else { return }
        lastEndpointsSync = Date()
        guard let info = try? await client.fetchEndpoints() else { return }
        var merged: [String] = []
        var seen = Set<String>()
        for raw in fallbackURLs + info.urls + CompanionNetworkHelpers.defaultRelayURLs {
            let norm = CompanionNetworkHelpers.normalizedBaseURL(raw)
            if !norm.isEmpty && norm != CompanionNetworkHelpers.normalizedBaseURL(baseURL) && seen.insert(norm).inserted {
                merged.append(norm)
            }
        }
        if merged != fallbackURLs {
            fallbackURLs = merged
            KeychainStore.save(key: Keys.fallbackURLs, value: Self.encodeURLList(merged))
        }
        if let hn = info.hostName, !hn.isEmpty, hn != hostName {
            hostName = hn
            KeychainStore.save(key: Keys.hostName, value: hn)
        }
    }

    private func applyCredentials(url: String, fallbackURLs: [String], token: String, hostName: String) {
        self.baseURL = url
        self.fallbackURLs = fallbackURLs
        self.token = token
        self.hostName = hostName
        self.isPaired = true
        self.showPairingSheet = false
        KeychainStore.save(key: Keys.baseURL, value: url)
        KeychainStore.save(key: Keys.fallbackURLs, value: Self.encodeURLList(fallbackURLs))
        KeychainStore.save(key: Keys.token, value: token)
        KeychainStore.save(key: Keys.hostName, value: hostName)
        self.client = RemoteClient(baseURL: url, token: token)
        startNetworkObservers()
        startHealthLoop()
    }

    private func startHealthLoop() {
        healthTask?.cancel()
        healthTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkHealth()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    // MARK: - Live Network Monitoring (NWPathMonitor) & Bonjour Discovery (_mox._tcp)

    private func startNetworkObservers() {
        if pathMonitor == nil {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] _ in
                Task { @MainActor in
                    self?.scheduleNetworkReprobe()
                }
            }
            monitor.start(queue: netQueue)
            pathMonitor = monitor
        }

        if bonjourBrowser == nil {
            let params = NWParameters()
            params.includePeerToPeer = true
            let browser = NWBrowser(for: .bonjour(type: "_mox._tcp", domain: "local."), using: params)
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                Task { @MainActor in
                    self?.handleBonjourResults(results)
                }
            }
            browser.start(queue: netQueue)
            bonjourBrowser = browser
        }
    }

    private func stopNetworkObservers() {
        pathDebounceTask?.cancel()
        pathDebounceTask = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        bonjourBrowser?.cancel()
        bonjourBrowser = nil
        for (_, conn) in bonjourResolvers {
            conn.cancel()
        }
        bonjourResolvers.removeAll()
    }

    private func scheduleNetworkReprobe() {
        pathDebounceTask?.cancel()
        pathDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self?.checkHealth()
        }
    }

    private func handleBonjourResults(_ results: Set<NWBrowser.Result>) {
        for result in results {
            guard case .service(let name, let type, let domain, _) = result.endpoint else { continue }
            let key = "\(name).\(type).\(domain)"
            if bonjourResolvers[key] != nil { continue }
            let conn = NWConnection(to: result.endpoint, using: .tcp)
            bonjourResolvers[key] = conn
            conn.stateUpdateHandler = { [weak self, key] state in
                switch state {
                case .ready:
                    var resolvedURL: String?
                    if let remote = conn.currentPath?.remoteEndpoint,
                       case .hostPort(let host, let port) = remote {
                        let portNum = Int(port.rawValue)
                        switch host {
                        case .ipv4(let addr):
                            let ip = "\(addr)".split(separator: "%").first.map(String.init) ?? ""
                            if !ip.isEmpty && CompanionNetworkHelpers.isPrivateOrTunnelIPv4(ip) {
                                resolvedURL = "http://\(ip):\(portNum)"
                            }
                        case .name(let hostStr, _):
                            let cleaned = hostStr.trimmingCharacters(in: CharacterSet(charactersIn: "."))
                            if !cleaned.isEmpty {
                                resolvedURL = "http://\(cleaned):\(portNum)"
                            }
                        default:
                            break
                        }
                    }
                    conn.cancel()
                    Task { @MainActor in
                        self?.bonjourResolvers.removeValue(forKey: key)
                        if let u = resolvedURL {
                            self?.recordDiscoveredURL(u)
                        }
                    }
                case .failed, .cancelled:
                    Task { @MainActor in
                        self?.bonjourResolvers.removeValue(forKey: key)
                    }
                default:
                    break
                }
            }
            conn.start(queue: netQueue)
        }
    }

    private func recordDiscoveredURL(_ url: String) {
        let norm = CompanionNetworkHelpers.normalizedBaseURL(url)
        guard !norm.isEmpty else { return }
        if !discoveredURLs.contains(norm) {
            discoveredURLs.insert(norm, at: 0)
            if discoveredURLs.count > 6 {
                discoveredURLs.removeLast()
            }
        }
        if !isOnline {
            scheduleNetworkReprobe()
        }
    }

    nonisolated static func candidateURLs(
        baseURL: String,
        fallbackURLs: [String],
        hostName: String,
        discoveredURLs: [String] = []
    ) -> [String] {
        CompanionNetworkHelpers.candidateURLs(
            baseURL: baseURL,
            fallbackURLs: fallbackURLs,
            hostName: hostName,
            discoveredURLs: discoveredURLs
        )
    }

    nonisolated static func derivedBonjourURL(hostName: String, referenceURL: String) -> String? {
        let port = URLComponents(string: CompanionNetworkHelpers.normalizedBaseURL(referenceURL))?.port ?? 8742
        return CompanionNetworkHelpers.bonjourURL(hostName: hostName, port: port)
    }

    nonisolated static func loadStoredCredentials() -> (baseURL: String, fallbackURLs: [String], token: String)? {
        guard let url = KeychainStore.load(key: Keys.baseURL), !url.isEmpty,
              let token = KeychainStore.load(key: Keys.token), !token.isEmpty else {
            return nil
        }
        let savedFallbacks = decodeURLList(KeychainStore.load(key: Keys.fallbackURLs))
        let hostName = KeychainStore.load(key: Keys.hostName) ?? ""
        let allCandidates = candidateURLs(baseURL: url, fallbackURLs: savedFallbacks, hostName: hostName)
        let fallbacks = allCandidates.filter { $0 != CompanionNetworkHelpers.normalizedBaseURL(url) }
        return (baseURL: url, fallbackURLs: fallbacks, token: token)
    }

    nonisolated static func encodeURLList(_ urls: [String]) -> String {
        guard let data = try? JSONEncoder().encode(urls),
              let str = String(data: data, encoding: .utf8) else { return "[]" }
        return str
    }

    nonisolated static func decodeURLList(_ raw: String?) -> [String] {
        guard let raw, let data = raw.data(using: .utf8),
              let list = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return list
    }
}
