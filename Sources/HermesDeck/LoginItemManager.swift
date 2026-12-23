import Cocoa
import HermesDeckCore
import ServiceManagement

enum LoginItemManager {
    static var launchAgentsDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents")
    }

    static func currentStatus() -> LoginItemStatus {
        let smStatus = SMAppService.mainApp.status
        switch smStatus {
        case .enabled:
            return .enabled(method: .loginItem, detail: "Ouverture de session macOS")
        case .requiresApproval:
            return .requiresApproval
        default:
            break
        }

        if let agent = LaunchAgentLoginHelper.detectActiveLaunchAgent(launchAgentsDir: launchAgentsDir) {
            return .enabled(method: .launchAgent, detail: agent.label)
        }

        return .disabled
    }

    static func setEnabled(_ enabled: Bool, executablePath: String) -> (status: LoginItemStatus, message: String) {
        let fm = FileManager.default
        let dir = launchAgentsDir

        if enabled {
            // If an existing LaunchAgent plist already launches HermesDeck, toggle it on
            // instead of also registering SMAppService (which would spawn duplicates).
            if let existing = LaunchAgentLoginHelper.findExistingLaunchAgent(launchAgentsDir: dir) {
                do {
                    try LaunchAgentLoginHelper.setLaunchAgentRunAtLoad(plistURL: existing.path, enabled: true)
                    let updated = currentStatus()
                    return (updated, "Ouverture à la session activée")
                } catch {
                    return (currentStatus(), "Échec mise à jour LaunchAgent")
                }
            }

            if Bundle.main.bundleURL.pathExtension == "app" {
                do {
                    try SMAppService.mainApp.register()
                    let smStatus = SMAppService.mainApp.status
                    if smStatus == .enabled {
                        return (
                            .enabled(method: .loginItem, detail: "Ouverture de session macOS"),
                            "Ouverture à la session activée"
                        )
                    }
                    if smStatus == .requiresApproval {
                        return (
                            .requiresApproval,
                            "Autorisez HermesDeck dans Réglages Système"
                        )
                    }
                } catch {
                    // Fall through to LaunchAgent fallback for ad-hoc signed / dev builds.
                }
            }

            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let plistURL = dir.appendingPathComponent("\(LaunchAgentLoginHelper.defaultLabel).plist")
                let xml = LaunchAgentLoginHelper.plistXML(
                    label: LaunchAgentLoginHelper.defaultLabel,
                    executablePath: executablePath,
                    runAtLoad: true
                )
                try xml.write(to: plistURL, atomically: true, encoding: .utf8)
                return (
                    .enabled(method: .launchAgent, detail: LaunchAgentLoginHelper.defaultLabel),
                    "Ouverture à la session activée (LaunchAgent)"
                )
            } catch {
                return (currentStatus(), "Impossible d'activer l'ouverture auto")
            }
        } else {
            let smStatus = SMAppService.mainApp.status
            if smStatus == .enabled || smStatus == .requiresApproval {
                try? SMAppService.mainApp.unregister()
            }

            for label in LaunchAgentLoginHelper.candidateLabels {
                let plistURL = dir.appendingPathComponent("\(label).plist")
                guard fm.fileExists(atPath: plistURL.path),
                      LaunchAgentLoginHelper.referencesHermesDeck(plistURL: plistURL) else {
                    continue
                }
                // Update plist flags without calling launchctl bootout on self so the
                // currently running UI process stays alive.
                try? LaunchAgentLoginHelper.setLaunchAgentRunAtLoad(plistURL: plistURL, enabled: false)
            }

            return (currentStatus(), "Ouverture à la session désactivée")
        }
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
