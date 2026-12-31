import Foundation

// MARK: - Pure-Foundation SSE Parser

public struct SSEFrame: Equatable, Sendable {
    public var event: String?
    public var id: String?
    public var data: String

    public init(event: String? = nil, id: String? = nil, data: String) {
        self.event = event
        self.id = id
        self.data = data
    }
}

public struct SSEParser: Sendable {
    private var currentEvent: String?
    private var currentId: String?
    private var dataLines: [String] = []

    public init() {}

    public mutating func feed(line rawLine: String) -> SSEFrame? {
        let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
        if line.isEmpty {
            return flush()
        }
        if line.hasPrefix(":") {
            return nil // keep-alive comment
        }
        let field: String
        let value: String
        if let colon = line.firstIndex(of: ":") {
            field = String(line[..<colon])
            let after = line.index(after: colon)
            if after < line.endIndex && line[after] == " " {
                value = String(line[line.index(after: after)...])
            } else {
                value = String(line[after...])
            }
        } else {
            field = line
            value = ""
        }

        switch field {
        case "event":
            currentEvent = value
        case "data":
            dataLines.append(value)
        case "id":
            currentId = value
        default:
            break
        }
        return nil
    }

    public mutating func flush() -> SSEFrame? {
        guard !dataLines.isEmpty else {
            currentEvent = nil
            currentId = nil
            return nil
        }
        let frame = SSEFrame(
            event: currentEvent,
            id: currentId,
            data: dataLines.joined(separator: "\n")
        )
        currentEvent = nil
        currentId = nil
        dataLines.removeAll(keepingCapacity: true)
        return frame
    }
}

// MARK: - Hermes SSE Event Decoder

public extension HermesRunEventDTO {
    static func parse(frame: SSEFrame) -> HermesRunEventDTO {
        let raw = frame.data
        guard let data = raw.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            if let evt = frame.event, !evt.isEmpty {
                return .unknown(type: evt, raw: raw)
            }
            return .unknown(type: "raw", raw: raw)
        }

        // `/api/sessions/{id}/chat/stream` wraps fields inside `payload`
        let payload = (json["payload"] as? [String: Any]) ?? json
        let type = (json["event"] as? String)
            ?? (json["type"] as? String)
            ?? frame.event
            ?? ""
        let runId = (json["run_id"] as? String) ?? (payload["run_id"] as? String)
        let sessionId = (json["session_id"] as? String) ?? (payload["session_id"] as? String)

        func str(_ keys: String...) -> String {
            for k in keys {
                if let v = payload[k] as? String, !v.isEmpty { return v }
                if let v = json[k] as? String, !v.isEmpty { return v }
            }
            return ""
        }

        func argsString(_ obj: Any?) -> String {
            guard let obj else { return "" }
            if let s = obj as? String { return s }
            if JSONSerialization.isValidJSONObject(obj),
               let d = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
               let s = String(data: d, encoding: .utf8) {
                return s
            }
            return String(describing: obj)
        }

        switch type {
        case "run.started", "message.started":
            return .runStarted(runId: runId, sessionId: sessionId)

        case "message.delta", "assistant.delta":
            let delta = str("delta", "text", "content")
            return .messageDelta(delta)

        case "assistant.commentary":
            return .commentary(str("text", "delta"))

        case "reasoning.available":
            return .thinkingDelta(str("delta", "preview", "text"))

        case "tool.progress":
            let id = str("tool_call_id", "call_id", "id")
            let name = str("tool_name", "name")
            let delta = str("delta", "preview", "text")
            if name == "_thinking" || name == "thinking" {
                return .thinkingDelta(delta)
            }
            if name.isEmpty && id.isEmpty {
                return .unknown(type: "tool.progress", raw: String(raw.prefix(200)))
            }
            return .toolStarted(id: id, name: name.isEmpty ? "tool" : name, argsPreview: "", preview: delta)

        case "tool.started":
            let id = str("tool_call_id", "call_id", "id")
            let name = str("tool_name", "name")
            let args = argsString(payload["args"] ?? json["args"])
            return .toolStarted(
                id: id,
                name: name.isEmpty ? "tool" : name,
                argsPreview: String(args.prefix(400)),
                preview: str("preview")
            )

        case "tool.completed":
            let id = str("tool_call_id", "call_id", "id")
            let name = str("tool_name", "name")
            return .toolCompleted(
                id: id,
                name: name.isEmpty ? "tool" : name,
                preview: String(str("preview", "result", "output").prefix(600))
            )

        case "tool.failed":
            let id = str("tool_call_id", "call_id", "id")
            let name = str("tool_name", "name")
            return .toolFailed(
                id: id,
                name: name.isEmpty ? "tool" : name,
                preview: String(str("preview", "error", "message").prefix(600))
            )

        case "subagent.start":
            return .subagentStart(name: str("name", "role", "agent", "task"))

        case "subagent.complete":
            return .subagentComplete(name: str("name", "role", "agent", "task"))

        case "approval.request":
            let reqId = str("request_id", "approval_id", "id")
            let choices = (payload["choices"] as? [String])
                ?? (json["choices"] as? [String])
                ?? ["once", "session", "deny"]
            return .approvalRequest(HermesApprovalDTO(
                runId: runId ?? "",
                requestId: reqId.isEmpty ? UUID().uuidString : reqId,
                command: str("command"),
                description: str("description", "message", "reason"),
                choices: choices
            ))

        case "approval.responded":
            return .approvalResponded(choice: str("choice"))

        case "run.steered":
            let accepted = (payload["accepted"] as? Bool) ?? (json["accepted"] as? Bool) ?? true
            return .runSteered(accepted: accepted)

        case "run.completed", "assistant.completed":
            var finalResp: String? = str("final_response", "output", "response", "text")
            if let f = finalResp, f.isEmpty { finalResp = nil }
            if finalResp == nil, let msg = payload["message"] as? [String: Any], let c = msg["content"] as? String {
                finalResp = c
            }
            return .runCompleted(finalResponse: finalResp, sessionId: sessionId)

        case "run.failed", "error":
            return .runFailed(message: str("error", "message", "detail"))

        case "run.cancelled", "run.interrupted", "run.stopped":
            return .runCancelled

        default:
            return .unknown(type: type.isEmpty ? "unknown" : type, raw: String(raw.prefix(400)))
        }
    }
}

// MARK: - Remote HTTP / SSE Client (shared by iOS & tests)

public enum RemoteClientError: Error, LocalizedError, Sendable {
    case invalidURL
    case unauthorized
    case httpStatus(Int, String)
    case decodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "URL invalide"
        case .unauthorized: return "Authentification refusée (401) — ré-appairez l'iPhone"
        case .httpStatus(let code, let body): return "HTTP \(code): \(body.prefix(180))"
        case .decodingFailed(let msg): return "Réponse invalide: \(msg)"
        }
    }
}

public actor RemoteClient {
    public var baseURL: String
    public var token: String
    private let session: URLSession
    private let streamSession: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    public init(baseURL: String, token: String, timeout: TimeInterval = 20) {
        self.baseURL = CompanionNetworkHelpers.normalizedBaseURL(baseURL)
        self.token = token
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = 3600
        cfg.waitsForConnectivity = false
        self.session = URLSession(configuration: cfg)
        let sCfg = URLSessionConfiguration.default
        sCfg.timeoutIntervalForRequest = 300
        sCfg.timeoutIntervalForResource = 7200
        sCfg.waitsForConnectivity = true
        self.streamSession = URLSession(configuration: sCfg)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc
    }

    public func updateCredentials(baseURL: String, token: String) {
        self.baseURL = CompanionNetworkHelpers.normalizedBaseURL(baseURL)
        self.token = token
    }

    private func makeRequest(path: String, method: String = "GET", body: Data? = nil, auth: Bool = true) throws -> URLRequest {
        guard let url = URL(string: baseURL + path) else { throw RemoteClientError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = method
        if auth && !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    private func performRaw(_ req: URLRequest) async throws -> Data {
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw RemoteClientError.httpStatus(0, "No HTTP response")
        }
        if http.statusCode == 401 { throw RemoteClientError.unauthorized }
        guard (200..<300).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw RemoteClientError.httpStatus(http.statusCode, text)
        }
        return data
    }

    // MARK: Pairing & Health

    public func ping() async throws -> Bool {
        let req = try makeRequest(path: "/api/ping", auth: false)
        _ = try await performRaw(req)
        return true
    }

    public func exchangePairCode(_ pairCode: String, deviceName: String) async throws -> PairExchangeResponse {
        let body = try encoder.encode(PairExchangeRequest(pairCode: pairCode, deviceName: deviceName))
        let req = try makeRequest(path: "/api/pair/exchange", method: "POST", body: body, auth: false)
        let data = try await performRaw(req)
        return try decoder.decode(PairExchangeResponse.self, from: data)
    }

    // MARK: Deck Telemetry & Controls

    public func fetchSnapshot() async throws -> DeckSnapshotDTO {
        let req = try makeRequest(path: "/api/deck/snapshot")
        let data = try await performRaw(req)
        return try decoder.decode(DeckSnapshotDTO.self, from: data)
    }

    public func setGpuShare(percent: Int) async throws -> RemoteActionResponse {
        let body = try encoder.encode(GpuShareRequest(percent: percent))
        let req = try makeRequest(path: "/api/deck/gpu-share", method: "POST", body: body)
        let data = try await performRaw(req)
        return try decoder.decode(RemoteActionResponse.self, from: data)
    }

    public func deckAction(_ path: String) async throws -> RemoteActionResponse {
        let req = try makeRequest(path: path, method: "POST", body: Data("{}".utf8))
        let data = try await performRaw(req)
        return try decoder.decode(RemoteActionResponse.self, from: data)
    }

    // MARK: Brain & Crons

    public func fetchBrainStats() async throws -> BrainStatsDTO {
        let req = try makeRequest(path: "/api/brain/stats")
        let data = try await performRaw(req)
        return try decoder.decode(BrainStatsDTO.self, from: data)
    }

    public func fetchEndpoints() async throws -> CompanionEndpointsDTO {
        let req = try makeRequest(path: "/api/endpoints")
        let data = try await performRaw(req)
        return try decoder.decode(CompanionEndpointsDTO.self, from: data)
    }

    public func fetchBrainGraph(query: String? = nil, limit: Int = 80) async throws -> BrainGraphDTO {
        var comps = URLComponents(string: baseURL + "/api/brain/graph")
        var items: [URLQueryItem] = [URLQueryItem(name: "limit", value: String(limit))]
        if let query, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "q", value: query))
        }
        comps?.queryItems = items
        guard let url = comps?.url else { throw RemoteClientError.invalidURL }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let data = try await performRaw(req)
        return try decoder.decode(BrainGraphDTO.self, from: data)
    }

    public func fetchBrainQuestions(status: String = "open") async throws -> [BrainQuestionDTO] {
        var comps = URLComponents(string: baseURL + "/api/brain/questions")
        comps?.queryItems = [URLQueryItem(name: "status", value: status)]
        guard let url = comps?.url else { throw RemoteClientError.invalidURL }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let data = try await performRaw(req)
        return try decoder.decode([BrainQuestionDTO].self, from: data)
    }

    public func answerBrainQuestion(id: Int, answer: String) async throws -> RemoteActionResponse {
        let body = try JSONSerialization.data(withJSONObject: ["answer": answer])
        let req = try makeRequest(path: "/api/brain/questions/\(id)/answer", method: "POST", body: body)
        let data = try await performRaw(req)
        return try decoder.decode(RemoteActionResponse.self, from: data)
    }

    public func dismissBrainQuestion(id: Int) async throws -> RemoteActionResponse {
        let req = try makeRequest(path: "/api/brain/questions/\(id)/dismiss", method: "POST", body: Data("{}".utf8))
        let data = try await performRaw(req)
        return try decoder.decode(RemoteActionResponse.self, from: data)
    }

    public func fetchBrainProposals(status: String = "open") async throws -> [ProactiveProposalDTO] {
        var comps = URLComponents(string: baseURL + "/api/brain/proposals")
        comps?.queryItems = [URLQueryItem(name: "status", value: status)]
        guard let url = comps?.url else { throw RemoteClientError.invalidURL }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let data = try await performRaw(req)
        return try decoder.decode([ProactiveProposalDTO].self, from: data)
    }

    public func updateBrainProposalStatus(id: Int, status: String) async throws -> RemoteActionResponse {
        let body = try JSONSerialization.data(withJSONObject: ["status": status])
        let req = try makeRequest(path: "/api/brain/proposals/\(id)/status", method: "POST", body: body)
        let data = try await performRaw(req)
        return try decoder.decode(RemoteActionResponse.self, from: data)
    }

    public func triggerBrainDeepLink() async throws -> RemoteActionResponse {
        let req = try makeRequest(path: "/api/brain/deep-link", method: "POST", body: Data("{}".utf8))
        let data = try await performRaw(req)
        return try decoder.decode(RemoteActionResponse.self, from: data)
    }

    public func triggerBrainProactiveRun() async throws -> RemoteActionResponse {
        let req = try makeRequest(path: "/api/brain/proactive/run", method: "POST", body: Data("{}".utf8))
        let data = try await performRaw(req)
        return try decoder.decode(RemoteActionResponse.self, from: data)
    }

    public func fetchBrainMemories(kind: String? = nil, query: String? = nil, limit: Int = 200) async throws -> [BrainMemoryDTO] {
        var comps = URLComponents(string: baseURL + "/api/brain/memories")
        var items: [URLQueryItem] = [URLQueryItem(name: "limit", value: String(limit))]
        if let kind, !kind.isEmpty, kind != "all" {
            items.append(URLQueryItem(name: "kind", value: kind))
        }
        if let query, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "q", value: query))
        }
        comps?.queryItems = items
        guard let url = comps?.url else { throw RemoteClientError.invalidURL }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let data = try await performRaw(req)
        return try decoder.decode([BrainMemoryDTO].self, from: data)
    }

    public func addBrainMemory(_ request: BrainMemoryCreateRequest) async throws -> RemoteActionResponse {
        let body = try encoder.encode(request)
        let req = try makeRequest(path: "/api/brain/memories", method: "POST", body: body)
        let data = try await performRaw(req)
        return try decoder.decode(RemoteActionResponse.self, from: data)
    }

    public func deleteBrainMemory(id: Int) async throws -> RemoteActionResponse {
        let req = try makeRequest(path: "/api/brain/memories/\(id)", method: "DELETE")
        let data = try await performRaw(req)
        return try decoder.decode(RemoteActionResponse.self, from: data)
    }

    public func triggerBrainIngest() async throws -> RemoteActionResponse {
        let req = try makeRequest(path: "/api/brain/ingest", method: "POST", body: Data("{}".utf8))
        let data = try await performRaw(req)
        return try decoder.decode(RemoteActionResponse.self, from: data)
    }

    public func syncIPhoneContext(_ request: IPhoneContextSyncRequest) async throws -> IPhoneContextSyncResponse {
        let body = try encoder.encode(request)
        let req = try makeRequest(path: "/api/brain/sync-iphone", method: "POST", body: body)
        let data = try await performRaw(req)
        return try decoder.decode(IPhoneContextSyncResponse.self, from: data)
    }

    public func fetchCrons() async throws -> [CronJobDTO] {
        let req = try makeRequest(path: "/api/crons")
        let data = try await performRaw(req)
        return try decoder.decode([CronJobDTO].self, from: data)
    }

    public func runCron(id: String) async throws -> RemoteActionResponse {
        let req = try makeRequest(path: "/api/crons/\(id)/run", method: "POST", body: Data("{}".utf8))
        let data = try await performRaw(req)
        return try decoder.decode(RemoteActionResponse.self, from: data)
    }

    public func toggleCron(id: String, enabled: Bool) async throws -> RemoteActionResponse {
        let body = try encoder.encode(CronToggleRequest(enabled: enabled))
        let req = try makeRequest(path: "/api/crons/\(id)/toggle", method: "POST", body: body)
        let data = try await performRaw(req)
        return try decoder.decode(RemoteActionResponse.self, from: data)
    }

    // MARK: Proactive Agent Notifications

    public func fetchNotifications(includeArchived: Bool = false, limit: Int = 60, afterId: Int? = nil) async throws -> [AgentNotificationDTO] {
        var comps = URLComponents(string: baseURL + "/api/notifications")
        var items: [URLQueryItem] = [URLQueryItem(name: "limit", value: String(limit))]
        if includeArchived {
            items.append(URLQueryItem(name: "include_archived", value: "1"))
        }
        if let afterId {
            items.append(URLQueryItem(name: "after_id", value: String(afterId)))
        }
        comps?.queryItems = items
        guard let url = comps?.url else { throw RemoteClientError.invalidURL }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let data = try await performRaw(req)
        return try decoder.decode([AgentNotificationDTO].self, from: data)
    }

    public func updateNotification(id: Int, status: String? = nil, sessionId: String? = nil) async throws -> AgentNotificationDTO {
        let body = try encoder.encode(AgentNotificationUpdateRequest(status: status, sessionId: sessionId))
        let req = try makeRequest(path: "/api/notifications/\(id)", method: "PATCH", body: body)
        let data = try await performRaw(req)
        return try decoder.decode(AgentNotificationDTO.self, from: data)
    }

    public func markAllNotificationsRead() async throws -> RemoteActionResponse {
        let req = try makeRequest(path: "/api/notifications/read-all", method: "POST", body: Data("{}".utf8))
        let data = try await performRaw(req)
        return try decoder.decode(RemoteActionResponse.self, from: data)
    }

    // MARK: Meta Muse Local Suite (v3.0 Mac / v2.0 iOS)

    public func fetchSentinelRules() async throws -> [SentinelRuleDTO] {
        let req = try makeRequest(path: "/api/sentinel/rules")
        let data = try await performRaw(req)
        return try decoder.decode([SentinelRuleDTO].self, from: data)
    }

    public func upsertSentinelRule(_ rule: SentinelRuleUpsertRequest) async throws -> SentinelRuleDTO {
        let body = try encoder.encode(rule)
        let req = try makeRequest(path: "/api/sentinel/rules", method: "POST", body: body)
        let data = try await performRaw(req)
        return try decoder.decode(SentinelRuleDTO.self, from: data)
    }

    public func deleteSentinelRule(pattern: String) async throws -> RemoteActionResponse {
        let encoded = pattern.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? pattern
        let req = try makeRequest(path: "/api/sentinel/rules/\(encoded)", method: "DELETE")
        let data = try await performRaw(req)
        return try decoder.decode(RemoteActionResponse.self, from: data)
    }

    public func fetchSentinelAudit(limit: Int = 80) async throws -> [SentinelAuditEntryDTO] {
        let req = try makeRequest(path: "/api/sentinel/audit?limit=\(limit)")
        let data = try await performRaw(req)
        return try decoder.decode([SentinelAuditEntryDTO].self, from: data)
    }

    public func updateBrainMemory(id: Int, request: BrainMemoryUpdateRequest) async throws -> RemoteActionResponse {
        let body = try encoder.encode(request)
        let req = try makeRequest(path: "/api/brain/memories/\(id)", method: "PATCH", body: body)
        let data = try await performRaw(req)
        return try decoder.decode(RemoteActionResponse.self, from: data)
    }

    public func forgetBrainTopic(_ query: String) async throws -> BrainForgetTopicResponse {
        let body = try encoder.encode(BrainForgetTopicRequest(query: query))
        let req = try makeRequest(path: "/api/brain/forget-topic", method: "POST", body: body)
        let data = try await performRaw(req)
        return try decoder.decode(BrainForgetTopicResponse.self, from: data)
    }

    public func exportBrainMarkdown() async throws -> String {
        let req = try makeRequest(path: "/api/brain/export")
        let data = try await performRaw(req)
        return String(decoding: data, as: UTF8.self)
    }

    public func fetchArtifacts() async throws -> [ArtifactDTO] {
        let req = try makeRequest(path: "/api/artifacts")
        let data = try await performRaw(req)
        return try decoder.decode([ArtifactDTO].self, from: data)
    }

    public func uploadArtifact(filename: String, data: Data) async throws -> ArtifactDTO {
        let body = try encoder.encode(ArtifactUploadRequest(filename: filename, base64Data: data.base64EncodedString()))
        let req = try makeRequest(path: "/api/artifacts/upload", method: "POST", body: body)
        let respData = try await performRaw(req)
        return try decoder.decode(ArtifactDTO.self, from: respData)
    }

    public func downloadArtifactData(name: String) async throws -> Data {
        let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
        let req = try makeRequest(path: "/api/artifacts/file/\(encoded)")
        return try await performRaw(req)
    }

    public func createCronRoutine(_ request: RoutineCreateRequest) async throws -> RemoteActionResponse {
        let body = try encoder.encode(request)
        let req = try makeRequest(path: "/api/crons/create", method: "POST", body: body)
        let data = try await performRaw(req)
        return try decoder.decode(RemoteActionResponse.self, from: data)
    }

    public func deleteCronRoutine(id: String) async throws -> RemoteActionResponse {
        let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id
        let req = try makeRequest(path: "/api/crons/\(encoded)", method: "DELETE")
        let data = try await performRaw(req)
        return try decoder.decode(RemoteActionResponse.self, from: data)
    }

    public func fetchBrowserStatus() async throws -> LiveBrowserStatusDTO {
        let req = try makeRequest(path: "/api/browser/status")
        let data = try await performRaw(req)
        return try decoder.decode(LiveBrowserStatusDTO.self, from: data)
    }

    public func navigateBrowser(url: String) async throws -> LiveBrowserStatusDTO {
        let body = try encoder.encode(LiveBrowserNavigateRequest(url: url))
        let req = try makeRequest(path: "/api/browser/navigate", method: "POST", body: body)
        let data = try await performRaw(req)
        return try decoder.decode(LiveBrowserStatusDTO.self, from: data)
    }

    public func browserAction(_ action: LiveBrowserActionRequest) async throws -> LiveBrowserStatusDTO {
        let body = try encoder.encode(action)
        let req = try makeRequest(path: "/api/browser/action", method: "POST", body: body)
        let data = try await performRaw(req)
        return try decoder.decode(LiveBrowserStatusDTO.self, from: data)
    }

    public func fetchBrowserScreenshot() async throws -> Data {
        let req = try makeRequest(path: "/api/browser/screenshot")
        return try await performRaw(req)
    }

    public func synthesizeSpeech(
        text: String,
        voice: String? = nil,
        engine: String? = nil,
        speed: Double? = nil
    ) async throws -> Data {
        let body = try encoder.encode(VoiceTTSRequest(text: text, voice: voice, engine: engine, speed: speed))
        var req = try makeRequest(path: "/api/voice/tts", method: "POST", body: body)
        req.timeoutInterval = 30
        return try await performRaw(req)
    }

    public func streamVoiceChat(_ request: VoiceChatRequest) -> AsyncThrowingStream<String, Error> {
        let currentBase = self.baseURL
        let currentToken = self.token
        let currentSession = self.session
        let currentEncoder = self.encoder

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let url = URL(string: "\(currentBase)/api/voice/chat") else {
                        throw RemoteClientError.invalidURL
                    }
                    var req = URLRequest(url: url)
                    req.httpMethod = "POST"
                    req.timeoutInterval = 60
                    req.setValue("Bearer \(currentToken)", forHTTPHeaderField: "Authorization")
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    req.httpBody = try currentEncoder.encode(request)

                    let (bytes, response) = try await currentSession.bytes(for: req)
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        if http.statusCode == 401 { throw RemoteClientError.unauthorized }
                        throw RemoteClientError.httpStatus(http.statusCode, "Voice chat error")
                    }

                    var parser = SSEParser()
                    for try await line in bytes.lines {
                        if Task.isCancelled { break }
                        if let frame = parser.feed(line: line),
                           let data = frame.data.data(using: .utf8),
                           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                            if let err = obj["error"] as? String, !err.isEmpty {
                                throw RemoteClientError.httpStatus(500, err)
                            }
                            if let delta = obj["delta"] as? String, !delta.isEmpty {
                                continuation.yield(delta)
                            }
                            if (obj["done"] as? Bool) == true {
                                break
                            }
                        }
                    }
                    continuation.finish()
                } catch {
                    if !Task.isCancelled {
                        continuation.finish(throwing: error)
                    } else {
                        continuation.finish()
                    }
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    public func fetchCoachingSummary() async throws -> CoachingSummaryDTO {
        let req = try makeRequest(path: "/api/coaching/summary")
        let data = try await performRaw(req)
        return try decoder.decode(CoachingSummaryDTO.self, from: data)
    }

    public func fetchMediaStatus() async throws -> MediaStatusDTO {
        let req = try makeRequest(path: "/api/media/status")
        let data = try await performRaw(req)
        return try decoder.decode(MediaStatusDTO.self, from: data)
    }

    public func generateMedia(_ request: MediaGenerateRequest) async throws -> MediaGenerateResponse {
        let body = try encoder.encode(request)
        var req = try makeRequest(path: "/api/media/generate", method: "POST", body: body)
        req.timeoutInterval = 240
        let data = try await performRaw(req)
        return try decoder.decode(MediaGenerateResponse.self, from: data)
    }

    public func restoreMediaLLM() async throws -> RemoteActionResponse {
        let req = try makeRequest(path: "/api/media/restore-llm", method: "POST", body: Data("{}".utf8))
        let data = try await performRaw(req)
        return try decoder.decode(RemoteActionResponse.self, from: data)
    }

    // MARK: Hermes Sessions & Agentic Runs

    public func listSessions(profile: String = "default", limit: Int = 50) async throws -> [HermesSessionDTO] {
        let prefix = CompanionNetworkHelpers.profilePrefix(profile)
        let req = try makeRequest(path: "/api/hermes\(prefix)/api/sessions?limit=\(limit)")
        let data = try await performRaw(req)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        let rows = (obj["sessions"] as? [[String: Any]]) ?? (obj["data"] as? [[String: Any]]) ?? []
        return rows.compactMap { row in
            guard let id = row["id"] as? String ?? row["session_id"] as? String else { return nil }
            let rawTitle = (row["title"] as? String) ?? ""
            return HermesSessionDTO(
                id: id,
                title: rawTitle.isEmpty ? "Session \(id.prefix(8))" : rawTitle,
                source: (row["source"] as? String) ?? "api_server",
                profile: profile,
                model: (row["model"] as? String) ?? "",
                createdAt: String(describing: row["created_at"] ?? ""),
                updatedAt: String(describing: row["last_active"] ?? row["updated_at"] ?? ""),
                messageCount: (row["message_count"] as? Int) ?? (row["turn_count"] as? Int) ?? 0,
                pinned: (row["pinned"] as? Bool) ?? false
            )
        }
    }

    public func createSession(title: String? = nil, profile: String = "default") async throws -> HermesSessionDTO {
        let prefix = CompanionNetworkHelpers.profilePrefix(profile)
        var payload: [String: Any] = [:]
        if let title, !title.isEmpty { payload["title"] = title }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let req = try makeRequest(path: "/api/hermes\(prefix)/api/sessions", method: "POST", body: body)
        let data: Data
        do {
            data = try await performRaw(req)
        } catch let RemoteClientError.httpStatus(400, msg) where msg.contains("invalid_title") || msg.contains("already in use") {
            let suffix = String(UUID().uuidString.prefix(4)).lowercased()
            var retryPayload: [String: Any] = [:]
            if let title, !title.isEmpty {
                retryPayload["title"] = "\(title.prefix(60)) · \(suffix)"
            }
            let retryBody = try JSONSerialization.data(withJSONObject: retryPayload)
            let retryReq = try makeRequest(path: "/api/hermes\(prefix)/api/sessions", method: "POST", body: retryBody)
            data = try await performRaw(retryReq)
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw RemoteClientError.decodingFailed("session create")
        }
        let row = (obj["session"] as? [String: Any]) ?? obj
        guard let id = (row["id"] as? String) ?? (row["session_id"] as? String) else {
            throw RemoteClientError.decodingFailed("missing session id")
        }
        return HermesSessionDTO(
            id: id,
            title: (row["title"] as? String) ?? title ?? "Nouvelle session",
            source: (row["source"] as? String) ?? "api_server",
            profile: profile,
            model: (row["model"] as? String) ?? ""
        )
    }

    public func fetchSessionMessages(sessionId: String, profile: String = "default") async throws -> [HermesMessageDTO] {
        let prefix = CompanionNetworkHelpers.profilePrefix(profile)
        let req = try makeRequest(path: "/api/hermes\(prefix)/api/sessions/\(sessionId)/messages")
        let data = try await performRaw(req)
        return Self.decodeSessionMessages(from: data)
    }

    public static func decodeSessionMessages(from data: Data) -> [HermesMessageDTO] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        let rows = (obj["messages"] as? [[String: Any]]) ?? (obj["data"] as? [[String: Any]]) ?? []

        // First collect tool outputs keyed by tool_call_id
        var toolOutputs: [String: String] = [:]
        for row in rows where ((row["role"] as? String) ?? "") == "tool" {
            let callId = (row["tool_call_id"] as? String) ?? (row["call_id"] as? String) ?? ""
            guard !callId.isEmpty else { continue }
            let outText: String
            if let s = row["content"] as? String {
                outText = s
            } else if let parts = row["content"] as? [[String: Any]] {
                outText = parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
            } else {
                outText = ""
            }
            toolOutputs[callId] = String(outText.prefix(600))
        }

        var result: [HermesMessageDTO] = []
        for (idx, row) in rows.enumerated() {
            let role = (row["role"] as? String) ?? "assistant"
            if role == "tool" { continue }

            let id: String
            if let s = row["id"] as? String, !s.isEmpty {
                id = s
            } else if let n = row["id"] as? NSNumber {
                id = n.stringValue
            } else {
                id = "msg_\(idx)"
            }

            let content: String
            var hasImage = false
            if let s = row["content"] as? String {
                content = s
            } else if let parts = row["content"] as? [[String: Any]] {
                content = parts.compactMap { part in
                    let type = (part["type"] as? String) ?? ""
                    if type == "image_url" || type == "input_image" {
                        hasImage = true
                        return nil
                    }
                    return part["text"] as? String
                }.joined(separator: "\n")
            } else {
                content = ""
            }

            let reasoning = (row["reasoning"] as? String) ?? (row["reasoning_content"] as? String) ?? ""
            var tools: [HermesToolCallDTO] = []
            if let tc = row["tool_calls"] as? [[String: Any]] {
                for call in tc {
                    let fn = call["function"] as? [String: Any]
                    let name = (fn?["name"] as? String) ?? (call["name"] as? String) ?? "tool"
                    let args: String
                    if let s = fn?["arguments"] as? String {
                        args = s
                    } else if let rawArgs = call["arguments"] as? String {
                        args = rawArgs
                    } else {
                        args = ""
                    }
                    let callId = (call["id"] as? String) ?? (call["call_id"] as? String) ?? UUID().uuidString
                    let preview = toolOutputs[callId] ?? ""
                    tools.append(HermesToolCallDTO(
                        id: callId,
                        name: name,
                        argsPreview: String(args.prefix(400)),
                        resultPreview: preview,
                        status: .completed
                    ))
                }
            }

            if content.isEmpty && reasoning.isEmpty && tools.isEmpty && !hasImage { continue }

            // Coalesce consecutive assistant turns containing tool calls into one clean bubble
            if role == "assistant",
               var last = result.last,
               last.role == "assistant",
               !last.toolCalls.isEmpty || !tools.isEmpty {
                if !reasoning.isEmpty {
                    last.reasoning = last.reasoning.isEmpty ? reasoning : (last.reasoning + "\n\n" + reasoning)
                }
                if !tools.isEmpty {
                    last.toolCalls.append(contentsOf: tools)
                }
                if !content.isEmpty {
                    last.content = last.content.isEmpty ? content : (last.content + "\n\n" + content)
                }
                result[result.count - 1] = last
            } else {
                result.append(HermesMessageDTO(id: id, role: role, content: content, reasoning: reasoning, toolCalls: tools, hasImage: hasImage))
            }
        }
        return result
    }

    public func deleteSession(sessionId: String, profile: String = "default") async throws {
        let prefix = CompanionNetworkHelpers.profilePrefix(profile)
        let req = try makeRequest(path: "/api/hermes\(prefix)/api/sessions/\(sessionId)", method: "DELETE")
        _ = try await performRaw(req)
    }

    public func startRun(
        sessionId: String,
        input: String,
        imageDataURL: String? = nil,
        reasoningEffort: String = "low",
        profile: String = "default"
    ) async throws -> String {
        let prefix = CompanionNetworkHelpers.profilePrefix(profile)
        var bodyObj: [String: Any] = [
            "session_id": sessionId,
            "reasoning_effort": reasoningEffort,
        ]
        if let imageDataURL, !imageDataURL.isEmpty {
            bodyObj["input"] = [
                [
                    "role": "user",
                    "content": [
                        ["type": "text", "text": input.isEmpty ? "Analyse cette image." : input],
                        ["type": "image_url", "image_url": ["url": imageDataURL]],
                    ],
                ]
            ]
        } else {
            bodyObj["input"] = input
        }
        let body = try JSONSerialization.data(withJSONObject: bodyObj)
        let req = try makeRequest(path: "/api/hermes\(prefix)/v1/runs", method: "POST", body: body)
        let data = try await performRaw(req)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let runId = obj["run_id"] as? String ?? obj["id"] as? String else {
            throw RemoteClientError.decodingFailed("missing run_id")
        }
        return runId
    }

    public func fetchRunStatus(runId: String, profile: String = "default") async throws -> HermesRunStatusDTO {
        let prefix = CompanionNetworkHelpers.profilePrefix(profile)
        let req = try makeRequest(path: "/api/hermes\(prefix)/v1/runs/\(runId)", method: "GET")
        let data = try await performRaw(req)
        return try decoder.decode(HermesRunStatusDTO.self, from: data)
    }

    public func streamRunEvents(runId: String, profile: String = "default") -> AsyncThrowingStream<HermesRunEventDTO, Error> {
        let raw = streamRunEventsWithIDs(runId: runId, profile: profile, lastEventId: nil)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await item in raw {
                        continuation.yield(item.event)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func streamRunEventsWithIDs(
        runId: String,
        profile: String = "default",
        lastEventId: String? = nil
    ) -> AsyncThrowingStream<(event: HermesRunEventDTO, eventId: String?), Error> {
        let prefix = CompanionNetworkHelpers.profilePrefix(profile)
        let path = "/api/hermes\(prefix)/v1/runs/\(runId)/events"
        return streamSSEWithIDs(path: path, method: "GET", body: nil, lastEventId: lastEventId)
    }

    public func streamSessionChat(
        sessionId: String,
        message: String,
        imageDataURL: String? = nil,
        reasoningEffort: String = "low",
        profile: String = "default"
    ) -> AsyncThrowingStream<HermesRunEventDTO, Error> {
        let prefix = CompanionNetworkHelpers.profilePrefix(profile)
        var bodyObj: [String: Any] = [
            "message": message,
            "reasoning_effort": reasoningEffort,
        ]
        if let imageDataURL, !imageDataURL.isEmpty {
            bodyObj["content"] = [
                ["type": "text", "text": message.isEmpty ? "Analyse cette image." : message],
                ["type": "image_url", "image_url": ["url": imageDataURL]],
            ]
        }
        let body = try? JSONSerialization.data(withJSONObject: bodyObj)
        return streamSSE(path: "/api/hermes\(prefix)/api/sessions/\(sessionId)/chat/stream", method: "POST", body: body)
    }

    public func steerRun(runId: String, message: String, profile: String = "default") async throws {
        let prefix = CompanionNetworkHelpers.profilePrefix(profile)
        let body = try JSONSerialization.data(withJSONObject: ["message": message, "input": message])
        let req = try makeRequest(path: "/api/hermes\(prefix)/v1/runs/\(runId)/steer", method: "POST", body: body)
        _ = try await performRaw(req)
    }

    public func respondApproval(runId: String, requestId: String?, choice: String, profile: String = "default") async throws {
        let prefix = CompanionNetworkHelpers.profilePrefix(profile)
        var payload: [String: Any] = ["choice": choice]
        if let requestId, !requestId.isEmpty { payload["request_id"] = requestId }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let req = try makeRequest(path: "/api/hermes\(prefix)/v1/runs/\(runId)/approval", method: "POST", body: body)
        _ = try await performRaw(req)
    }

    public func stopRun(runId: String, profile: String = "default") async throws {
        let prefix = CompanionNetworkHelpers.profilePrefix(profile)
        let req = try makeRequest(path: "/api/hermes\(prefix)/v1/runs/\(runId)/stop", method: "POST", body: Data("{}".utf8))
        _ = try await performRaw(req)
    }

    private func streamSSE(path: String, method: String, body: Data?) -> AsyncThrowingStream<HermesRunEventDTO, Error> {
        let raw = streamSSEWithIDs(path: path, method: method, body: body, lastEventId: nil)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await item in raw {
                        continuation.yield(item.event)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func streamSSEWithIDs(
        path: String,
        method: String,
        body: Data?,
        lastEventId: String?
    ) -> AsyncThrowingStream<(event: HermesRunEventDTO, eventId: String?), Error> {
        let currentBase = baseURL
        let currentToken = token
        let urlSession = streamSession
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let url = URL(string: currentBase + path) else {
                        throw RemoteClientError.invalidURL
                    }
                    var req = URLRequest(url: url)
                    req.httpMethod = method
                    req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    req.setValue("Bearer \(currentToken)", forHTTPHeaderField: "Authorization")
                    if let lastEventId, !lastEventId.isEmpty {
                        req.setValue(lastEventId, forHTTPHeaderField: "Last-Event-ID")
                    }
                    if let body {
                        req.httpBody = body
                        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    }
                    let (bytes, resp) = try await urlSession.bytes(for: req)
                    guard let http = resp as? HTTPURLResponse else {
                        throw RemoteClientError.httpStatus(0, "No HTTP response")
                    }
                    if http.statusCode == 401 { throw RemoteClientError.unauthorized }
                    guard (200..<300).contains(http.statusCode) else {
                        throw RemoteClientError.httpStatus(http.statusCode, "SSE stream refused")
                    }

                    var parser = SSEParser()
                    var lineBytes: [UInt8] = []
                    lineBytes.reserveCapacity(512)
                    for try await byte in bytes {
                        if Task.isCancelled { break }
                        if byte == 0x0A {
                            let line = String(decoding: lineBytes, as: UTF8.self)
                            lineBytes.removeAll(keepingCapacity: true)
                            if let frame = parser.feed(line: line) {
                                continuation.yield((event: HermesRunEventDTO.parse(frame: frame), eventId: frame.id))
                            }
                        } else {
                            lineBytes.append(byte)
                        }
                    }
                    if !lineBytes.isEmpty {
                        let line = String(decoding: lineBytes, as: UTF8.self)
                        if let frame = parser.feed(line: line) {
                            continuation.yield((event: HermesRunEventDTO.parse(frame: frame), eventId: frame.id))
                        }
                    }
                    if let trailing = parser.flush() {
                        continuation.yield((event: HermesRunEventDTO.parse(frame: trailing), eventId: trailing.id))
                    }
                    continuation.finish()
                } catch {
                    if !Task.isCancelled {
                        continuation.finish(throwing: error)
                    } else {
                        continuation.finish()
                    }
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}
