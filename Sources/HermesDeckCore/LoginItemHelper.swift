#if os(macOS)
import Foundation

public enum LoginItemMethod: String, Equatable, Sendable {
    case loginItem
    case launchAgent
}

public enum LoginItemStatus: Equatable, Sendable {
    case enabled(method: LoginItemMethod, detail: String)
    case requiresApproval
    case disabled
}

public enum LaunchAgentLoginHelper {
    public static let defaultLabel = "ai.hermes.deck"
    public static let legacyLabel = "ai.hermes.menubar"

    public static var candidateLabels: [String] {
        [defaultLabel, legacyLabel]
    }

    public static func plistXML(
        label: String = defaultLabel,
        executablePath: String,
        runAtLoad: Bool = true
    ) -> String {
        let escapedLabel = xmlEscape(label)
        let escapedPath = xmlEscape(executablePath)
        let runAtLoadTag = runAtLoad ? "<true/>" : "<false/>"
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        	<key>KeepAlive</key>
        	<false/>
        	<key>Label</key>
        	<string>\(escapedLabel)</string>
        	<key>ProgramArguments</key>
        	<array>
        		<string>\(escapedPath)</string>
        	</array>
        	<key>RunAtLoad</key>
        	\(runAtLoadTag)
        </dict>
        </plist>
        """
    }

    public static func referencesHermesDeck(plistURL: URL) -> Bool {
        guard let dict = readPlistDict(at: plistURL) else { return false }
        return referencesHermesDeck(dict: dict)
    }

    public static func detectActiveLaunchAgent(launchAgentsDir: URL) -> (label: String, path: URL)? {
        for label in candidateLabels {
            let url = launchAgentsDir.appendingPathComponent("\(label).plist")
            guard let dict = readPlistDict(at: url) else { continue }
            guard referencesHermesDeck(dict: dict) else { continue }
            let runAtLoad = (dict["RunAtLoad"] as? Bool) ?? false
            if runAtLoad {
                return (label, url)
            }
        }
        return nil
    }

    public static func findExistingLaunchAgent(launchAgentsDir: URL) -> (label: String, path: URL)? {
        for label in [legacyLabel, defaultLabel] {
            let url = launchAgentsDir.appendingPathComponent("\(label).plist")
            guard let dict = readPlistDict(at: url) else { continue }
            if referencesHermesDeck(dict: dict) {
                return (label, url)
            }
        }
        return nil
    }

    public static func setLaunchAgentRunAtLoad(plistURL: URL, enabled: Bool) throws {
        var dict = readPlistDict(at: plistURL) ?? [:]
        dict["RunAtLoad"] = enabled
        if !enabled {
            dict["KeepAlive"] = false
        }
        let data = try PropertyListSerialization.data(
            fromPropertyList: dict,
            format: .xml,
            options: 0
        )
        try data.write(to: plistURL, options: .atomic)
    }

    private static func readPlistDict(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url),
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = obj as? [String: Any] else {
            return nil
        }
        return dict
    }

    private static func referencesHermesDeck(dict: [String: Any]) -> Bool {
        if let args = dict["ProgramArguments"] as? [String],
           args.contains(where: { $0.contains("HermesDeck") }) {
            return true
        }
        if let program = dict["Program"] as? String,
           program.contains("HermesDeck") {
            return true
        }
        return false
    }

    private static func xmlEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}
#endif
