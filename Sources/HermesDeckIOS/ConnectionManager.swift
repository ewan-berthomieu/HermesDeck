import Foundation
import HermesDeckCore
import UIKit

@MainActor
final class ConnectionManager: ObservableObject {
    @Published var baseURL: String = ""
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

    private enum Keys {
        static let baseURL = "companion_base_url"
        static let token = "companion_token"
        static let hostName = "companion_host_name"
        static let profile = "active_hermes_profile"
    }

    init() {
        let savedURL = KeychainStore.load(key: Keys.baseURL) ?? ""
        let savedToken = KeychainStore.load(key: Keys.token) ?? ""
        let savedHost = KeychainStore.load(key: Keys.hostName) ?? ""
        let savedProfile = UserDefaults.standard.string(forKey: Keys.profile) ?? "default"
        self.activeProfile = savedProfile
        if !savedURL.isEmpty && !savedToken.isEmpty {
            self.baseURL = savedURL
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

    func pair(with payload: PairingPayload) async throws {
        let normalized = CompanionNetworkHelpers.normalizedBaseURL(payload.baseURL)
        let tempClient = RemoteClient(baseURL: normalized, token: "")
        let resp = try await tempClient.exchangePairCode(
            payload.pairCode,
            deviceName: UIDevice.current.name
        )
        applyCredentials(url: normalized, token: resp.token, hostName: resp.hostName)
        await checkHealth()
        IOSHaptics.success()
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
            let testClient = RemoteClient(baseURL: normalized, token: trimmed)
            let snap = try await testClient.fetchSnapshot()
            applyCredentials(url: normalized, token: trimmed, hostName: snap.hostName)
            isOnline = true
            lastError = nil
            IOSHaptics.success()
        }
    }

    func disconnect() {
        healthTask?.cancel()
        healthTask = nil
        KeychainStore.delete(key: Keys.baseURL)
        KeychainStore.delete(key: Keys.token)
        KeychainStore.delete(key: Keys.hostName)
        baseURL = ""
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
        guard let client else {
            isOnline = false
            return
        }
        let t0 = Date()
        do {
            _ = try await client.ping()
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            isOnline = true
            latencyMs = ms
            lastError = nil
        } catch {
            isOnline = false
            latencyMs = nil
            lastError = error.localizedDescription
        }
    }

    private func applyCredentials(url: String, token: String, hostName: String) {
        self.baseURL = url
        self.token = token
        self.hostName = hostName
        self.isPaired = true
        self.showPairingSheet = false
        KeychainStore.save(key: Keys.baseURL, value: url)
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
}
