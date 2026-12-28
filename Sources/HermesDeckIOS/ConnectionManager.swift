import Foundation
import HermesDeckCore
import UIKit

@MainActor
final class ConnectionManager: ObservableObject {
    @Published var baseURL: String = ""
    @Published var fallbackURLs: [String] = []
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

    /// Tries `payload.baseURL` and every URL in `payload.fallbackURLs` with a fast 5 s timeout.
    /// Automatically picks whichever route (LAN Wi-Fi or WireGuard VPN) responds first.
    func pair(with payload: PairingPayload) async throws {
        var candidates: [String] = []
        for raw in [payload.baseURL] + payload.fallbackURLs {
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
                // Invalid/expired code won't succeed on another interface — stop immediately!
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
            applyCredentials(url: normalized, fallbackURLs: [], token: trimmed, hostName: snap.hostName)
            isOnline = true
            lastError = nil
            IOSHaptics.success()
        }
    }

    func disconnect() {
        healthTask?.cancel()
        healthTask = nil
        KeychainStore.delete(key: Keys.baseURL)
        KeychainStore.delete(key: Keys.fallbackURLs)
        KeychainStore.delete(key: Keys.token)
        KeychainStore.delete(key: Keys.hostName)
        baseURL = ""
        fallbackURLs = []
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
            return
        } catch {
            lastError = error.localizedDescription
        }

        // 2. Parallel auto-failover across VPN, LAN, and DHCP-proof Bonjour `.local` URL
        let candidates = Self.candidateURLs(baseURL: baseURL, fallbackURLs: fallbackURLs, hostName: hostName)
            .filter { $0 != baseURL }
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
            return
        }

        isOnline = false
        latencyMs = nil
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

    nonisolated static func candidateURLs(baseURL: String, fallbackURLs: [String], hostName: String) -> [String] {
        CompanionNetworkHelpers.candidateURLs(baseURL: baseURL, fallbackURLs: fallbackURLs, hostName: hostName)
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
