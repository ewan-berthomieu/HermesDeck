import AppIntents
import Foundation
import HermesDeckCore

/// Configurable directly on the iPhone 17 Pro Action Button, Siri, and Apple Shortcuts.
struct AskHermesIntent: AppIntent {
    static let title: LocalizedStringResource = "Demander à Hermes"
    static let description = IntentDescription("Envoie une question à votre agent Hermes local sur le Mac et retourne sa réponse.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Question")
    var prompt: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let (client, _) = await HermesIntentHelper.makeReachableClient() else {
            return .result(dialog: "HermesDeck n'est pas joignable. Ouvrez l'app ou activez WireGuard.")
        }
        let session = try await client.createSession(title: "Action Button")
        let runId = try await client.startRun(sessionId: session.id, input: prompt, reasoningEffort: "low")

        var reply = ""
        let deadline = Date().addingTimeInterval(45)
        for try await event in await client.streamRunEvents(runId: runId) {
            if Date() > deadline { break }
            switch event {
            case .messageDelta(let delta):
                reply += delta
            case .runCompleted(let finalResp, _):
                if let finalResp, !finalResp.isEmpty, reply.isEmpty {
                    reply = finalResp
                }
                let trimmed = reply.trimmingCharacters(in: .whitespacesAndNewlines)
                return .result(dialog: IntentDialog(stringLiteral: trimmed.isEmpty ? "Tâche terminée." : String(trimmed.prefix(500))))
            case .runFailed(let msg):
                return .result(dialog: IntentDialog(stringLiteral: "Erreur : \(msg)"))
            default:
                break
            }
        }
        let trimmed = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        return .result(dialog: IntentDialog(stringLiteral: trimmed.isEmpty ? "Hermes continue en arrière-plan." : String(trimmed.prefix(500))))
    }
}

struct SaveMemoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Mémoriser dans Hermes"
    static let description = IntentDescription("Enregistre une note directement dans le Cerveau FTS5 de votre Mac.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Contenu")
    var content: String

    @Parameter(title: "Sujet", default: "Note iPhone")
    var subject: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let (client, _) = await HermesIntentHelper.makeReachableClient() else {
            return .result(dialog: "HermesDeck n'est pas joignable.")
        }
        let res = try await client.addBrainMemory(BrainMemoryCreateRequest(
            kind: "fact",
            subject: subject,
            content: content,
            tags: "iphone,shortcut",
            importance: 6
        ))
        return .result(dialog: IntentDialog(stringLiteral: res.message))
    }
}

struct HermesAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskHermesIntent(),
            phrases: [
                "Demande à \(.applicationName)",
                "Parle à Hermes sur \(.applicationName)",
            ],
            shortTitle: "Demander à Hermes",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: SaveMemoryIntent(),
            phrases: [
                "Mémorise dans \(.applicationName)",
                "Note pour Hermes dans \(.applicationName)",
            ],
            shortTitle: "Mémoriser",
            systemImageName: "brain.head.profile"
        )
    }
}

private enum HermesIntentHelper {
    static func makeReachableClient() async -> (RemoteClient, String)? {
        guard let token = KeychainStore.load(key: ConnectionManager.Keys.token), !token.isEmpty else {
            return nil
        }
        let primary = KeychainStore.load(key: ConnectionManager.Keys.baseURL) ?? ""
        let fallbacks = ConnectionManager.decodeURLList(KeychainStore.load(key: ConnectionManager.Keys.fallbackURLs))
        for url in [primary] + fallbacks where !url.isEmpty {
            let client = RemoteClient(baseURL: url, token: token, timeout: 6)
            if (try? await client.ping()) == true {
                return (client, url)
            }
        }
        return nil
    }
}
