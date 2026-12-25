#if os(macOS)
import Foundation

/// Native JSON-RPC 2.0 MCP stdio server (`--mcp-iphone-bridge`).
/// Bridges Hermes Agent tool calls directly to the running HermesDeck Companion Server
/// on `127.0.0.1:<port>/api/phone/*` using `~/.hermes/companion-token`.
public final class MCPPhoneBridgeServer: @unchecked Sendable {
    private let hermesHome: URL

    public init(
        hermesHome: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".hermes")
    ) {
        self.hermesHome = hermesHome
    }

    public func runStdioLoop() {
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if let response = handleRequestLine(trimmed) {
                print(response)
                fflush(stdout)
            }
        }
    }

    public func handleRequestLine(_ line: String) -> String? {
        guard let data = line.data(using: .utf8),
              let req = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let method = req["method"] as? String else {
            return encodeJSON([
                "jsonrpc": "2.0",
                "id": NSNull(),
                "error": ["code": -32700, "message": "Parse error"],
            ])
        }

        let id = req["id"]
        if id == nil && method.hasPrefix("notifications/") {
            return nil
        }
        let params = req["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            return encodeResult(id: id, result: [
                "protocolVersion": "2024-11-05",
                "capabilities": ["tools": [:] as [String: Any]],
                "serverInfo": ["name": "hermesdeck-iphone-bridge", "version": "1.0.0"],
            ])

        case "notifications/initialized", "initialized":
            return nil

        case "ping":
            return encodeResult(id: id, result: [:] as [String: Any])

        case "tools/list":
            return encodeResult(id: id, result: ["tools": Self.toolDefinitions])

        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            return handleToolCall(id: id, name: name, args: args)

        default:
            return encodeJSON([
                "jsonrpc": "2.0",
                "id": id ?? NSNull(),
                "error": ["code": -32601, "message": "Method not found: \(method)"],
            ])
        }
    }

    private func handleToolCall(id: Any?, name: String, args: [String: Any]) -> String? {
        guard let token = loadToken() else {
            return toolText(id: id, text: "Erreur : ~/.hermes/companion-token introuvable. Lancez HermesDeck macOS.", isError: true)
        }
        let port = loadCompanionPort()

        if name == "iphone_status" {
            let (code, body) = syncHTTPRequest(
                url: "http://127.0.0.1:\(port)/api/phone/status",
                method: "GET",
                token: token,
                body: nil,
                timeout: 8
            )
            return toolText(id: id, text: body, isError: !(200..<300).contains(code))
        }

        let validTools = Set(Self.toolDefinitions.compactMap { $0["name"] as? String })
        guard validTools.contains(name) else {
            return toolText(id: id, text: "Outil iPhone inconnu : \(name)", isError: true)
        }

        let argsData = (try? JSONSerialization.data(withJSONObject: args)) ?? Data("{}".utf8)
        let argsJSON = String(data: argsData, encoding: .utf8) ?? "{}"
        let payloadObj: [String: Any] = ["tool": name, "argumentsJSON": argsJSON]
        let bodyData = try? JSONSerialization.data(withJSONObject: payloadObj)

        let (code, body) = syncHTTPRequest(
            url: "http://127.0.0.1:\(port)/api/phone/invoke",
            method: "POST",
            token: token,
            body: bodyData,
            timeout: 30
        )
        if !(200..<300).contains(code) {
            return toolText(id: id, text: "HTTP \(code): \(body)", isError: true)
        }
        if let raw = body.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] {
            let ok = (obj["ok"] as? Bool) ?? false
            if !ok {
                let err = (obj["error"] as? String) ?? "Action iPhone échouée"
                return toolText(id: id, text: err, isError: true)
            }
            let resultJSON = (obj["resultJSON"] as? String) ?? "{}"
            return toolText(id: id, text: resultJSON, isError: false)
        }
        return toolText(id: id, text: body, isError: false)
    }

    private func loadToken() -> String? {
        let url = hermesHome.appendingPathComponent("companion-token")
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func loadCompanionPort() -> Int {
        let cfgURL = hermesHome.appendingPathComponent("state/hermesbar_config.json")
        guard let data = try? Data(contentsOf: cfgURL),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let port = obj["companionPort"] as? Int,
              (1024...65535).contains(port) else {
            return 8742
        }
        return port
    }

    private func syncHTTPRequest(url urlStr: String, method: String, token: String, body: Data?, timeout: TimeInterval) -> (Int, String) {
        guard let url = URL(string: urlStr) else { return (0, "URL invalide") }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        final class Box: @unchecked Sendable {
            var status = 0
            var text = ""
        }
        let box = Box()
        let sem = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { data, resp, err in
            if let err {
                box.status = 0
                box.text = err.localizedDescription
            } else {
                box.status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                box.text = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            }
            sem.signal()
        }.resume()
        if sem.wait(timeout: .now() + timeout + 2) == .timedOut {
            return (0, "Timeout local vers Companion Server")
        }
        return (box.status, box.text)
    }

    private func toolText(id: Any?, text: String, isError: Bool) -> String? {
        encodeResult(id: id, result: [
            "content": [["type": "text", "text": text]],
            "isError": isError,
        ])
    }

    private func encodeResult(id: Any?, result: [String: Any]) -> String? {
        encodeJSON(["jsonrpc": "2.0", "id": id ?? NSNull(), "result": result])
    }

    private func encodeJSON(_ obj: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: obj) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static var toolDefinitions: [[String: Any]] { [
        [
            "name": "iphone_status",
            "description": "Retourne l'état du nœud iPhone (connecté, batterie, iOS, permissions, raccourcis autorisés).",
            "inputSchema": ["type": "object", "properties": [:] as [String: Any]],
        ],
        [
            "name": "iphone_calendar_list",
            "description": "Liste les événements du calendrier de l'iPhone pour les prochains jours.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "days_ahead": ["type": "integer", "description": "Nombre de jours à venir (défaut: 7)."],
                ],
            ],
        ],
        [
            "name": "iphone_calendar_create",
            "description": "Crée un événement dans le calendrier iOS (dates ISO-8601).",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "title": ["type": "string", "description": "Titre de l'événement."],
                    "start_iso": ["type": "string", "description": "Début au format ISO-8601."],
                    "end_iso": ["type": "string", "description": "Fin au format ISO-8601."],
                    "location": ["type": "string", "description": "Lieu (optionnel)."],
                    "notes": ["type": "string", "description": "Notes (optionnel)."],
                ],
                "required": ["title", "start_iso", "end_iso"],
            ],
        ],
        [
            "name": "iphone_reminders_list",
            "description": "Liste les rappels incomplets sur l'iPhone.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "list_name": ["type": "string", "description": "Nom de la liste (optionnel)."],
                ],
            ],
        ],
        [
            "name": "iphone_reminders_create",
            "description": "Crée un rappel dans l'app Rappels de l'iPhone.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "title": ["type": "string", "description": "Titre du rappel."],
                    "due_iso": ["type": "string", "description": "Échéance ISO-8601 (optionnel)."],
                    "notes": ["type": "string", "description": "Notes (optionnel)."],
                    "priority": ["type": "integer", "description": "Priorité 0 (aucune), 1 (haute), 5 (moyenne), 9 (basse)."],
                ],
                "required": ["title"],
            ],
        ],
        [
            "name": "iphone_reminders_complete",
            "description": "Marque un rappel iPhone comme terminé par identifiant ou titre.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "id": ["type": "string", "description": "Identifiant calendarItemIdentifier (optionnel)."],
                    "title": ["type": "string", "description": "Titre exact ou partiel (optionnel)."],
                ],
            ],
        ],
        [
            "name": "iphone_location_get",
            "description": "Récupère la position GPS actuelle de l'iPhone et son adresse approximative.",
            "inputSchema": ["type": "object", "properties": [:] as [String: Any]],
        ],
        [
            "name": "iphone_activity_get",
            "description": "Récupère l'activité physique du jour (pas, distance, étages montés) via le podomètre CoreMotion de l'iPhone.",
            "inputSchema": ["type": "object", "properties": [:] as [String: Any]],
        ],
        [
            "name": "iphone_contacts_search",
            "description": "Recherche un contact sur l'iPhone par nom, téléphone ou e-mail.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "query": ["type": "string", "description": "Nom ou texte à rechercher."],
                ],
                "required": ["query"],
            ],
        ],
        [
            "name": "iphone_clipboard_get",
            "description": "Lit le texte actuellement présent dans le presse-papiers de l'iPhone.",
            "inputSchema": ["type": "object", "properties": [:] as [String: Any]],
        ],
        [
            "name": "iphone_clipboard_set",
            "description": "Copie un texte dans le presse-papiers de l'iPhone.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "text": ["type": "string", "description": "Texte à copier."],
                ],
                "required": ["text"],
            ],
        ],
        [
            "name": "iphone_shortcut_run",
            "description": "Exécute un raccourci Apple autorisé dans la liste blanche de l'app HermesDeck iOS.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "name": ["type": "string", "description": "Nom exact du raccourci Apple."],
                    "input": ["type": "string", "description": "Texte d'entrée optionnel."],
                ],
                "required": ["name"],
            ],
        ],
    ] }
}
#endif
