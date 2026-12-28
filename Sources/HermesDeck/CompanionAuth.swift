import Darwin
import Foundation
import HermesDeckCore
import Security

/// Manages Companion server authentication, one-time QR pairing codes,
/// Hermes api_server key lookup (in-memory only), and dynamic VPN IP detection.
final class CompanionAuth: @unchecked Sendable {
    private let lock = NSLock()
    private let tokenURL: URL
    private let envURL: URL
    private var cachedToken: String?
    private var activePairCode: String?
    private var activePairExpiresAt: Date?

    init(
        hermesHome: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".hermes")
    ) {
        self.tokenURL = hermesHome.appendingPathComponent("companion-token")
        self.envURL = hermesHome.appendingPathComponent(".env")
    }

    // MARK: - Persistent Bearer Token (chmod 600 file, avoids Keychain ad-hoc prompts)

    func loadOrCreateToken() -> String {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cachedToken, !cached.isEmpty {
            return cached
        }
        if let raw = try? String(contentsOf: tokenURL, encoding: .utf8) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 32 {
                cachedToken = trimmed
                enforceMode600(tokenURL)
                return trimmed
            }
        }
        let fresh = Self.randomHex(byteCount: 32)
        writeTokenFile(fresh)
        cachedToken = fresh
        return fresh
    }

    @discardableResult
    func revokeAndRegenerateToken() -> String {
        lock.lock()
        defer { lock.unlock() }
        let fresh = Self.randomHex(byteCount: 32)
        writeTokenFile(fresh)
        cachedToken = fresh
        activePairCode = nil
        activePairExpiresAt = nil
        return fresh
    }

    func validateBearer(_ authHeader: String?) -> Bool {
        guard let authHeader else { return false }
        let parts = authHeader.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2, parts[0].lowercased() == "bearer" else { return false }
        let presented = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
        let expected = loadOrCreateToken()
        return Self.constantTimeEqual(presented, expected)
    }

    // MARK: - One-Time Pairing Code (5-min TTL)

    func issuePairingCode(ttl: TimeInterval = 300) -> (code: String, expiresAt: Date) {
        lock.lock()
        defer { lock.unlock() }
        let code = Self.randomHex(byteCount: 16) // 32 hex chars
        let expires = Date().addingTimeInterval(ttl)
        activePairCode = code
        activePairExpiresAt = expires
        return (code, expires)
    }

    func consumePairingCode(_ candidate: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let expected = activePairCode, let expires = activePairExpiresAt else {
            return false
        }
        guard Date() <= expires else {
            activePairCode = nil
            activePairExpiresAt = nil
            return false
        }
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.constantTimeEqual(trimmed, expected) else {
            return false
        }
        activePairCode = nil
        activePairExpiresAt = nil
        return true
    }

    // MARK: - Hermes api_server credentials (read in memory, never logged)

    func readHermesAPIKey() -> String? {
        guard let text = try? String(contentsOf: envURL, encoding: .utf8) else { return nil }
        return Self.extractEnvValue("API_SERVER_KEY", from: text)
    }

    func readHermesAPIPort() -> Int {
        guard let text = try? String(contentsOf: envURL, encoding: .utf8),
              let raw = Self.extractEnvValue("API_SERVER_PORT", from: text),
              let port = Int(raw), (1...65535).contains(port) else {
            return 8642
        }
        return port
    }

    // MARK: - Dynamic VPN / LAN IPv4 Auto-Detection

    /// Returns all active private/tunnel IPv4 interfaces ordered with VPN (`utun*`/`wg*`/`tun*`) first,
    /// followed by `en0` LAN IPv4. Never returns `0.0.0.0` or `::`.
    static func detectAllReachableHosts(configuredBindHost: String = "auto") -> [(host: String, isVPN: Bool)] {
        let trimmed = configuredBindHost.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && trimmed != "auto" && trimmed != "0.0.0.0" && trimmed != "::" {
            return [(trimmed, true)]
        }
        let candidates = enumerateIPv4Interfaces()
        var ordered: [(host: String, isVPN: Bool)] = []
        var seen = Set<String>()

        func appendUnique(_ ip: String, isVPN: Bool) {
            guard ip != "127.0.0.1", ip != "0.0.0.0", ip != "::", !seen.contains(ip) else { return }
            seen.insert(ip)
            ordered.append((host: ip, isVPN: isVPN))
        }

        // 1. Active VPN tunnel interfaces first (WireGuard / Tailscale / utun*)
        for item in candidates where CompanionNetworkHelpers.isVPNInterfaceName(item.name)
            && CompanionNetworkHelpers.isPrivateOrTunnelIPv4(item.ip) {
            appendUnique(item.ip, isVPN: true)
        }
        // 2. Primary Wi-Fi / Ethernet LAN interface (en0)
        for item in candidates where item.name == "en0"
            && CompanionNetworkHelpers.isPrivateOrTunnelIPv4(item.ip) {
            appendUnique(item.ip, isVPN: false)
        }
        // 3. Fallback to any other private non-bridge interface if neither VPN nor en0 matched
        if ordered.isEmpty {
            for item in candidates where !item.name.hasPrefix("bridge")
                && CompanionNetworkHelpers.isPrivateOrTunnelIPv4(item.ip) {
                appendUnique(item.ip, isVPN: false)
            }
        }
        return ordered
    }

    /// Returns the preferred reachable private/tunnel IPv4 address:
    /// prefers active `utun*`/`wg*`/`tun*` VPN tunnel IPv4, falls back to `en0` LAN IPv4.
    static func detectReachableHost(configuredBindHost: String = "auto") -> (host: String, isVPN: Bool) {
        detectAllReachableHosts(configuredBindHost: configuredBindHost).first ?? ("127.0.0.1", false)
    }

    static func hostDisplayName() -> String {
        Host.current().localizedName ?? ProcessInfo.processInfo.hostName
    }

    static func localBonjourHost(port: Int) -> String? {
        let raw = ProcessInfo.processInfo.hostName
        if let url = CompanionNetworkHelpers.bonjourURL(hostName: raw, port: port) {
            return url
        }
        return CompanionNetworkHelpers.bonjourURL(hostName: hostDisplayName(), port: port)
    }

    private static func enumerateIPv4Interfaces() -> [(name: String, ip: String)] {
        var results: [(name: String, ip: String)] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return results }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && !isLoopback,
               let addr = current.pointee.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: current.pointee.ifa_name)
                var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let rc = getnameinfo(
                    addr,
                    socklen_t(addr.pointee.sa_len),
                    &buf,
                    socklen_t(buf.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if rc == 0 {
                    let truncated = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                    let ip = String(decoding: truncated, as: UTF8.self)
                    results.append((name: name, ip: ip))
                }
            }
            ptr = current.pointee.ifa_next
        }
        return results
    }

    // MARK: - Helpers

    private func writeTokenFile(_ token: String) {
        let dir = tokenURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? (token + "\n").write(to: tokenURL, atomically: true, encoding: .utf8)
        enforceMode600(tokenURL)
    }

    private func enforceMode600(_ url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func randomHex(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let ab = Array(a.utf8)
        let bb = Array(b.utf8)
        guard ab.count == bb.count, !ab.isEmpty else { return false }
        var diff: UInt8 = 0
        for i in 0..<ab.count {
            diff |= ab[i] ^ bb[i]
        }
        return diff == 0
    }

    private static func extractEnvValue(_ key: String, from contents: String) -> String? {
        for rawLine in contents.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("export ") {
                line = String(line.dropFirst("export ".count)).trimmingCharacters(in: .whitespaces)
            }
            let prefix = key + "="
            guard line.hasPrefix(prefix) else { continue }
            var val = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            if (val.hasPrefix("\"") && val.hasSuffix("\"")) || (val.hasPrefix("'") && val.hasSuffix("'")) {
                if val.count >= 2 {
                    val = String(val.dropFirst().dropLast())
                }
            }
            return val.isEmpty ? nil : val
        }
        return nil
    }
}
