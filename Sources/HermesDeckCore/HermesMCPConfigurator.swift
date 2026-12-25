#if os(macOS)
import Foundation

public enum HermesMCPConfigurator {
    public static var defaultConfigPath: String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".hermes/config.yaml").path
    }

    public static func inspect(configPath: String) -> MCPIntegrationStatus {
        guard FileManager.default.fileExists(atPath: configPath),
              let content = try? String(contentsOfFile: configPath, encoding: .utf8) else {
            return .hermesConfigMissing
        }
        var inMCP = false
        for rawLine in content.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            let leadingSpaces = line.prefix(while: { $0 == " " }).count
            if leadingSpaces == 0 {
                inMCP = (trimmed == "mcp_servers:" || trimmed.hasPrefix("mcp_servers:"))
                continue
            }
            if inMCP && leadingSpaces == 2 {
                if trimmed.hasPrefix("brain-memory:") {
                    return .alreadyConfigured(serverName: "brain-memory")
                }
                if trimmed.hasPrefix("hermesdeck-memory:") {
                    return .alreadyConfigured(serverName: "hermesdeck-memory")
                }
            }
        }
        return .notConfigured
    }

    public static func yamlSnippet(executablePath: String) -> String {
        """
        mcp_servers:
          hermesdeck-memory:
            command: \(executablePath)
            args:
              - --mcp-memory
            enabled: true
        """
    }

    @discardableResult
    public static func installIntoHermesConfig(configPath: String, executablePath: String) throws -> String {
        let existingStatus = inspect(configPath: configPath)
        if case .alreadyConfigured(let name) = existingStatus {
            return "Déjà configuré (\(name))"
        }

        let fm = FileManager.default
        let url = URL(fileURLWithPath: configPath)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        let entryLines = [
            "  hermesdeck-memory:",
            "    command: \(executablePath)",
            "    args:",
            "      - --mcp-memory",
            "    enabled: true",
        ]

        if !fm.fileExists(atPath: configPath) {
            let full = (["mcp_servers:"] + entryLines).joined(separator: "\n") + "\n"
            try full.write(to: url, atomically: true, encoding: .utf8)
            return "Configuré dans config.yaml"
        }

        let original = try String(contentsOf: url, encoding: .utf8)
        let backupURL = URL(fileURLWithPath: "\(configPath).bak-hermesdeck")
        try? original.write(to: backupURL, atomically: true, encoding: .utf8)

        var lines = original.components(separatedBy: "\n")
        if let idx = lines.firstIndex(where: {
            let t = $0.trimmingCharacters(in: .whitespaces)
            return !$0.hasPrefix(" ") && !$0.hasPrefix("#") && t == "mcp_servers:"
        }) {
            lines.insert(contentsOf: entryLines, at: idx + 1)
        } else {
            if let last = lines.last, !last.isEmpty { lines.append("") }
            lines.append("mcp_servers:")
            lines.append(contentsOf: entryLines)
        }

        let updated = lines.joined(separator: "\n")
        try updated.write(to: url, atomically: true, encoding: .utf8)
        return "Connecté à Hermes (hermesdeck-memory)"
    }
}
#endif
