import Foundation
import HermesDeckCore
import Network

/// Lightweight native HTTP/1.1 + zero-buffering SSE Companion Server.
/// Binds strictly to 127.0.0.1 and the detected VPN/LAN IPv4 interface — NEVER 0.0.0.0.
final class CompanionServer: @unchecked Sendable {
    struct StatusSnapshot: Sendable {
        let running: Bool
        let boundHosts: [String]
        let port: Int
        let primaryURL: String
        let allReachableURLs: [String]
        let isVPN: Bool
        let activeClients: Int
    }

    private struct HTTPRequest: Sendable {
        let method: String
        let rawTarget: String
        let path: String
        let query: String
        let queryItems: [String: String]
        let headers: [String: String]
        let body: Data
        let trailingBytes: Data
    }

    private let auth: CompanionAuth
    private let phoneNodeHub: PhoneNodeHub
    private let liveBrowser = LiveBrowserController()
    private let ultraMedia = UltraMediaCoordinator()
    private weak var store: DeckStore?
    private let queue = DispatchQueue(label: "ai.hermes.deck.companion", qos: .userInitiated, attributes: .concurrent)
    private let monitorQueue = DispatchQueue(label: "ai.hermes.deck.companion.netmon", qos: .utility)
    private let stateLock = NSLock()
    private var listeners: [NWListener] = []
    private var boundHosts: [String] = []
    private var reachableURLs: [String] = []
    private var configuredBindHost: String = "auto"
    private var currentPort: Int = 8742
    private var primaryURL: String = "http://127.0.0.1:8742"
    private var isVPNPrimary: Bool = false
    private var activeConnections: Int = 0
    private var isRunning: Bool = false
    private var pathMonitor: NWPathMonitor?
    private var rebindWorkItem: DispatchWorkItem?

    private let proxySession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 3600 * 6
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    var onStatusUpdate: ((StatusSnapshot) -> Void)?

    init(auth: CompanionAuth, phoneNodeHub: PhoneNodeHub, store: DeckStore) {
        self.auth = auth
        self.phoneNodeHub = phoneNodeHub
        self.store = store
    }

    // MARK: - Lifecycle

    func start(bindHost: String, port: Int) {
        stop(stopMonitor: true)
        stateLock.lock()
        configuredBindHost = bindHost
        currentPort = (1024...65535).contains(port) ? port : 8742
        stateLock.unlock()

        bindListeners(bindHost: bindHost, port: currentPort)
        startPathMonitor()
    }

    private func bindListeners(bindHost: String, port: Int) {
        let safePort = (1024...65535).contains(port) ? port : 8742
        let detectedList = CompanionAuth.detectAllReachableHosts(configuredBindHost: bindHost)

        // Never bind 0.0.0.0 or :: — bind loopback + active VPN + active LAN simultaneously.
        var targets: [String] = ["127.0.0.1"]
        for entry in detectedList where !targets.contains(entry.host) {
            targets.append(entry.host)
        }

        _ = auth.loadOrCreateToken()

        // Cancel existing listeners first without tearing down the path monitor
        stateLock.lock()
        let oldListeners = listeners
        listeners.removeAll()
        stateLock.unlock()
        for l in oldListeners { l.cancel() }

        var startedListeners: [NWListener] = []
        var succeededHosts: [String] = []

        for host in targets {
            guard let nwPort = NWEndpoint.Port(rawValue: UInt16(safePort)) else { continue }
            let tcp = NWProtocolTCP.Options()
            tcp.noDelay = true
            let params = NWParameters(tls: nil, tcp: tcp)
            params.allowLocalEndpointReuse = true
            params.requiredLocalEndpoint = .hostPort(host: .init(host), port: nwPort)

            do {
                let listener = try NWListener(using: params)
                listener.newConnectionHandler = { [weak self] conn in
                    self?.handleConnection(conn)
                }
                listener.stateUpdateHandler = { [weak self] state in
                    if case .failed = state {
                        self?.emitStatus()
                    }
                }
                listener.start(queue: queue)
                startedListeners.append(listener)
                succeededHosts.append(host)
            } catch {
                // Skip host if interface is temporarily unavailable
            }
        }

        let nonLoopback = succeededHosts.filter { $0 != "127.0.0.1" }
        let displayHost = nonLoopback.first ?? "127.0.0.1"
        let displayIsVPN = detectedList.first(where: { $0.host == displayHost })?.isVPN ?? false
        let allURLs = nonLoopback.map { "http://\($0):\(safePort)" }

        stateLock.lock()
        listeners = startedListeners
        boundHosts = succeededHosts
        reachableURLs = allURLs.isEmpty ? ["http://127.0.0.1:\(safePort)"] : allURLs
        currentPort = safePort
        isVPNPrimary = displayIsVPN
        primaryURL = "http://\(displayHost):\(safePort)"
        isRunning = !startedListeners.isEmpty
        stateLock.unlock()

        emitStatus()
    }

    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            guard let self else { return }
            self.stateLock.lock()
            self.rebindWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                let (running, bindHost, port, currentHosts) = self.stateLock.withLock {
                    (self.isRunning, self.configuredBindHost, self.currentPort, Set(self.boundHosts))
                }
                guard running else { return }
                var expected = Set(["127.0.0.1"])
                for entry in CompanionAuth.detectAllReachableHosts(configuredBindHost: bindHost) {
                    expected.insert(entry.host)
                }
                if expected != currentHosts {
                    self.bindListeners(bindHost: bindHost, port: port)
                }
            }
            self.rebindWorkItem = work
            self.stateLock.unlock()
            self.monitorQueue.asyncAfter(deadline: .now() + 2.0, execute: work)
        }
        stateLock.lock()
        pathMonitor = monitor
        stateLock.unlock()
        monitor.start(queue: monitorQueue)
    }

    func stop(stopMonitor: Bool = true) {
        phoneNodeHub.disconnectAll()
        let capturedStore = self.store
        let coordinator = self.ultraMedia
        Task { await coordinator.restoreGlimmerIfPaused(store: capturedStore) }
        stateLock.lock()
        let toCancel = listeners
        let monitor = stopMonitor ? pathMonitor : nil
        let pendingWork = stopMonitor ? rebindWorkItem : nil
        listeners.removeAll()
        boundHosts.removeAll()
        reachableURLs.removeAll()
        isRunning = false
        if stopMonitor {
            pathMonitor = nil
            rebindWorkItem = nil
        }
        stateLock.unlock()

        pendingWork?.cancel()
        monitor?.cancel()
        for listener in toCancel {
            listener.cancel()
        }
        emitStatus()
    }

    func statusSnapshot() -> StatusSnapshot {
        stateLock.lock()
        defer { stateLock.unlock() }
        return StatusSnapshot(
            running: isRunning,
            boundHosts: boundHosts,
            port: currentPort,
            primaryURL: primaryURL,
            allReachableURLs: reachableURLs,
            isVPN: isVPNPrimary,
            activeClients: activeConnections
        )
    }

    private func emitStatus() {
        onStatusUpdate?(statusSnapshot())
    }

    private func incrementClients(_ delta: Int) {
        stateLock.lock()
        activeConnections = max(0, activeConnections + delta)
        stateLock.unlock()
        emitStatus()
    }

    // MARK: - Connection & HTTP/1.1 Parser

    private func handleConnection(_ conn: NWConnection) {
        incrementClients(1)
        let didDecrement = AtomicFlag()
        let release: @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            if didDecrement.setIfFalse() {
                self.incrementClients(-1)
            }
        }

        conn.stateUpdateHandler = { state in
            switch state {
            case .failed, .cancelled:
                release()
            default:
                break
            }
        }
        let headerReceived = AtomicFlag()
        let timeoutWork = DispatchWorkItem {
            if !headerReceived.get() {
                conn.cancel()
                release()
            }
        }
        let timeoutCanceller = WorkCanceller(timeoutWork)
        queue.asyncAfter(deadline: .now() + 15.0, execute: timeoutWork)
        conn.start(queue: queue)
        receiveHTTPRequest(conn: conn, buffer: Data(), expectedBodyLength: nil, headerEnd: nil, completed: headerReceived, timeoutCanceller: timeoutCanceller, release: release)
    }

    private final class WorkCanceller: @unchecked Sendable {
        private let item: DispatchWorkItem
        init(_ item: DispatchWorkItem) { self.item = item }
        func cancel() { item.cancel() }
    }

    private static let maxRequestBytes = 24 * 1024 * 1024 // 24 MB (allows base64 vision images)
    private static let headerSeparator = Data([0x0D, 0x0A, 0x0D, 0x0A])

    private func receiveHTTPRequest(
        conn: NWConnection,
        buffer existing: Data,
        expectedBodyLength: Int?,
        headerEnd: Int?,
        completed: AtomicFlag,
        timeoutCanceller: WorkCanceller,
        release: @escaping @Sendable () -> Void
    ) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] chunk, _, isComplete, error in
            guard let self else {
                timeoutCanceller.cancel()
                conn.cancel()
                release()
                return
            }
            if completed.get() { return }
            var buf = existing
            if let chunk, !chunk.isEmpty {
                buf.append(chunk)
            }
            if buf.count > Self.maxRequestBytes {
                completed.set()
                timeoutCanceller.cancel()
                self.sendJSON(conn: conn, status: 413, message: "Payload too large", release: release)
                return
            }

            var hEnd = headerEnd
            var contentLen = expectedBodyLength

            if hEnd == nil, let range = buf.range(of: Self.headerSeparator) {
                hEnd = range.upperBound
                let headerData = buf.subdata(in: 0..<range.lowerBound)
                if let headerStr = String(data: headerData, encoding: .utf8) {
                    let lines = headerStr.components(separatedBy: "\r\n")
                    var len = 0
                    for line in lines.dropFirst() {
                        if let colon = line.firstIndex(of: ":") {
                            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                            if key == "content-length" {
                                let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                                len = Int(val) ?? 0
                            }
                        }
                    }
                    contentLen = max(0, len)
                } else {
                    completed.set()
                    timeoutCanceller.cancel()
                    self.sendJSON(conn: conn, status: 400, message: "Invalid headers", release: release)
                    return
                }
            }

            if let hEnd, let contentLen {
                let totalNeeded = hEnd + contentLen
                if buf.count >= totalNeeded {
                    completed.set()
                    timeoutCanceller.cancel()
                    guard let req = Self.parseRequest(from: buf, headerEnd: hEnd, contentLength: contentLen) else {
                        self.sendJSON(conn: conn, status: 400, message: "Malformed HTTP request", release: release)
                        return
                    }
                    Task {
                        await self.route(req, conn: conn, release: release)
                    }
                    return
                }
            }

            if isComplete || error != nil {
                completed.set()
                timeoutCanceller.cancel()
                conn.cancel()
                release()
                return
            }

            self.receiveHTTPRequest(conn: conn, buffer: buf, expectedBodyLength: contentLen, headerEnd: hEnd, completed: completed, timeoutCanceller: timeoutCanceller, release: release)
        }
    }

    private static func parseRequest(from buf: Data, headerEnd: Int, contentLength: Int) -> HTTPRequest? {
        let headerData = buf.subdata(in: 0..<(headerEnd - 4))
        guard let headerStr = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = headerStr.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        let comps = URLComponents(string: "http://local" + rawTarget)
        let path = comps?.path ?? rawTarget
        let query = comps?.percentEncodedQuery ?? ""
        var queryItems: [String: String] = [:]
        for item in comps?.queryItems ?? [] {
            queryItems[item.name] = item.value ?? ""
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }
        }

        let bodyEnd = min(buf.count, headerEnd + contentLength)
        let body = contentLength > 0 ? buf.subdata(in: headerEnd..<bodyEnd) : Data()
        let trailing = buf.count > bodyEnd ? buf.subdata(in: bodyEnd..<buf.count) : Data()

        return HTTPRequest(
            method: method,
            rawTarget: rawTarget,
            path: path,
            query: query,
            queryItems: queryItems,
            headers: headers,
            body: body,
            trailingBytes: trailing
        )
    }

    // MARK: - Router

    private func route(_ req: HTTPRequest, conn: NWConnection, release: @escaping @Sendable () -> Void) async {
        // Public routes
        if req.method == "GET" && req.path == "/api/ping" {
            let payload: [String: Any] = [
                "ok": true,
                "hostName": CompanionAuth.hostDisplayName(),
                "version": "3.2.0",
            ]
            sendJSONObject(conn: conn, status: 200, object: payload, release: release)
            return
        }

        if req.method == "POST" && req.path == "/api/pair/exchange" {
            guard let pairReq = try? decoder.decode(PairExchangeRequest.self, from: req.body) else {
                sendJSON(conn: conn, status: 400, message: "Invalid pair payload", release: release)
                return
            }
            guard auth.consumePairingCode(pairReq.pairCode) else {
                sendJSON(conn: conn, status: 401, message: "Invalid or expired pairing code", release: release)
                return
            }
            let resp = PairExchangeResponse(
                token: auth.loadOrCreateToken(),
                hostName: CompanionAuth.hostDisplayName(),
                apiVersion: "1"
            )
            sendEncodable(conn: conn, status: 200, value: resp, release: release)
            return
        }

        // Auth gate for all remaining routes (supports Authorization header OR ?token= on /ws/phone-node)
        let queryTokenHeader = req.queryItems["token"].flatMap { $0.isEmpty ? nil : "Bearer \($0)" }
        let isWSRoute = req.method == "GET" && req.path == "/ws/phone-node"
        let authHeader = req.headers["authorization"] ?? (isWSRoute ? queryTokenHeader : nil)
        guard auth.validateBearer(authHeader) else {
            sendJSON(conn: conn, status: 401, message: "Unauthorized", release: release)
            return
        }

        // Bidirectional WebSocket upgrade for iPhone-as-MCP-Node (Jalon V2)
        if isWSRoute {
            guard req.headers["upgrade"]?.lowercased() == "websocket",
                  let clientKey = req.headers["sec-websocket-key"], !clientKey.isEmpty else {
                sendJSON(conn: conn, status: 400, message: "Expected WebSocket upgrade", release: release)
                return
            }
            let acceptKey = PhoneNodeHub.computeAcceptKey(clientKey: clientKey)
            let upgradeResp = "HTTP/1.1 101 Switching Protocols\r\n"
                + "Upgrade: websocket\r\n"
                + "Connection: Upgrade\r\n"
                + "Sec-WebSocket-Accept: \(acceptKey)\r\n\r\n"
            _ = await sendChunkAsync(conn: conn, data: Data(upgradeResp.utf8))
            phoneNodeHub.accept(conn: conn, initialTrailingBytes: req.trailingBytes, release: release)
            return
        }

        // Reverse proxy for Hermes api_server (/api/hermes/*)
        if req.path == "/api/hermes" || req.path.hasPrefix("/api/hermes/") {
            await proxyToHermes(req, conn: conn, release: release)
            return
        }

        guard let store else {
            sendJSON(conn: conn, status: 503, message: "DeckStore unavailable", release: release)
            return
        }

        switch (req.method, req.path) {
        case ("GET", "/api/deck/snapshot"):
            let snap = await MainActor.run { () -> DeckSnapshotDTO in
                store.refreshTelemetryIfStale(maxAge: 3.0)
                return store.buildDeckSnapshot(clientsCount: self.statusSnapshot().activeClients)
            }
            sendEncodable(conn: conn, status: 200, value: snap, release: release)

        case ("POST", "/api/deck/gpu-share"):
            guard let body = try? decoder.decode(GpuShareRequest.self, from: req.body) else {
                sendJSON(conn: conn, status: 400, message: "Invalid percent", release: release)
                return
            }
            let clamped = PowerPolicyEngine.clamp(body.percent)
            await MainActor.run { store.setManualGpuShare(clamped) }
            sendEncodable(conn: conn, status: 200, value: RemoteActionResponse(ok: true, message: "Plafond GPU : \(clamped)%"), release: release)

        case ("POST", "/api/deck/splash/unload"):
            let msg = await MainActor.run { () -> String in
                store.toggleUnloadModel()
                return store.splashUnloaded ? "Modèle déchargé" : "Chargement du modèle"
            }
            sendEncodable(conn: conn, status: 200, value: RemoteActionResponse(ok: true, message: msg), release: release)

        case ("POST", "/api/deck/splash/restart"):
            await MainActor.run { store.restartSplash() }
            sendEncodable(conn: conn, status: 200, value: RemoteActionResponse(ok: true, message: "Redémarrage du moteur lancé"), release: release)

        case ("POST", "/api/deck/gateway/toggle"):
            let msg = await MainActor.run { () -> String in
                let wasRunning = store.gatewayRunning
                store.togglePauseGateway()
                return wasRunning ? "Pause gateway demandée" : "Démarrage gateway demandé"
            }
            sendEncodable(conn: conn, status: 200, value: RemoteActionResponse(ok: true, message: msg), release: release)

        case ("POST", "/api/deck/gateway/restart"):
            await MainActor.run { store.restartGateway() }
            sendEncodable(conn: conn, status: 200, value: RemoteActionResponse(ok: true, message: "Redémarrage gateway demandé"), release: release)

        case ("GET", "/api/brain/stats"):
            let stats = await MainActor.run { BrainStatsDTO(from: store.brainDB.stats()) }
            sendEncodable(conn: conn, status: 200, value: stats, release: release)

        case ("GET", "/api/brain/memories"):
            let kindRaw = req.queryItems["kind"]
            let kind = (kindRaw?.isEmpty == false && kindRaw != "all") ? kindRaw : nil
            let query = req.queryItems["q"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let limit = min(500, max(1, Int(req.queryItems["limit"] ?? "") ?? 200))
            let items = await MainActor.run { () -> [BrainMemoryDTO] in
                let raw = query.isEmpty
                    ? store.brainDB.listMemories(kind: kind, limit: limit)
                    : store.brainDB.search(query: query, kind: kind, limit: limit)
                return raw.map { BrainMemoryDTO(from: $0) }
            }
            sendEncodable(conn: conn, status: 200, value: items, release: release)

        case ("POST", "/api/brain/memories"):
            guard let body = try? decoder.decode(BrainMemoryCreateRequest.self, from: req.body),
                  !body.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                sendJSON(conn: conn, status: 400, message: "Missing content", release: release)
                return
            }
            let createdId = await MainActor.run { () -> Int64? in
                let id = store.brainDB.remember(
                    content: body.content,
                    kind: body.kind,
                    subject: body.subject,
                    tags: body.tags,
                    importance: body.importance,
                    source: "iphone"
                )
                store.refreshAll(force: true)
                return id
            }
            if let createdId {
                sendEncodable(conn: conn, status: 201, value: RemoteActionResponse(ok: true, message: "Souvenir #\(createdId) enregistré"), release: release)
            } else {
                sendEncodable(conn: conn, status: 500, value: RemoteActionResponse(ok: false, message: "Erreur SQLite"), release: release)
            }

        case ("POST", "/api/brain/sync-iphone"):
            guard let body = try? decoder.decode(IPhoneContextSyncRequest.self, from: req.body) else {
                sendJSON(conn: conn, status: 400, message: "Invalid iphone sync payload", release: release)
                return
            }
            let counts = await MainActor.run { () -> (Int, Int, Int) in
                var ins = 0
                var upd = 0
                var unc = 0
                for entry in body.entries {
                    let s = entry.subject.trimmingCharacters(in: .whitespacesAndNewlines)
                    let c = entry.content.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !s.isEmpty, !c.isEmpty else { continue }
                    switch store.brainDB.upsertContextMemory(
                        subject: s,
                        kind: "fact",
                        content: c,
                        tags: entry.tags,
                        importance: entry.importance,
                        source: "iphone_context"
                    ) {
                    case .inserted: ins += 1
                    case .updated: upd += 1
                    case .unchanged: unc += 1
                    case .failed: break
                    }
                }
                if ins > 0 || upd > 0 {
                    store.refreshAll(force: true)
                }
                return (ins, upd, unc)
            }
            let msg = "Cerveau iPhone : \(counts.0) ajouté(s), \(counts.1) mis à jour, \(counts.2) inchangé(s)"
            sendEncodable(
                conn: conn,
                status: 200,
                value: IPhoneContextSyncResponse(ok: true, inserted: counts.0, updated: counts.1, unchanged: counts.2, message: msg),
                release: release
            )

        case ("POST", "/api/brain/ingest"):
            await MainActor.run { store.runConversationIngest() }
            sendEncodable(conn: conn, status: 200, value: RemoteActionResponse(ok: true, message: "Ingestion des conversations lancée"), release: release)

        case ("GET", "/api/crons"):
            let crons = await MainActor.run { store.cronJobs.map { CronJobDTO(from: $0) } }
            sendEncodable(conn: conn, status: 200, value: crons, release: release)

        case ("GET", "/api/notifications"):
            let params = req.queryItems
            let includeArchived = params["include_archived"] == "1" || params["include_archived"]?.lowercased() == "true"
            let limit = min(max(Int(params["limit"] ?? "60") ?? 60, 1), 200)
            let afterId = params["after_id"].flatMap { Int($0) }
            let rows = await MainActor.run {
                store.brainDB.listNotifications(includeArchived: includeArchived, limit: limit, afterId: afterId)
            }
            sendEncodable(conn: conn, status: 200, value: rows, release: release)

        case ("POST", "/api/notifications"):
            guard let body = try? decoder.decode(AgentNotificationCreateRequest.self, from: req.body) else {
                sendJSON(conn: conn, status: 400, message: "Invalid notification payload", release: release)
                return
            }
            let created = await MainActor.run {
                store.brainDB.createNotification(
                    title: body.title,
                    subtitle: body.subtitle,
                    message: body.message,
                    category: body.category,
                    source: body.source ?? "mac-notify",
                    sessionId: body.sessionId,
                    runId: body.runId
                )
            }
            guard let created else {
                sendJSON(conn: conn, status: 400, message: "Empty notification payload", release: release)
                return
            }
            let deliveredLive = phoneNodeHub.broadcastNotification(created)
            sendEncodable(
                conn: conn,
                status: 201,
                value: AgentNotificationCreateResponse(ok: true, notification: created, deliveredLive: deliveredLive),
                release: release
            )

        case ("POST", "/api/notifications/read-all"):
            let count = await MainActor.run { store.brainDB.markAllNotificationsRead() }
            sendEncodable(conn: conn, status: 200, value: RemoteActionResponse(ok: true, message: "\(count) notification(s) marquée(s) comme lue(s)"), release: release)

        case ("GET", "/api/phone/status"):
            sendEncodable(conn: conn, status: 200, value: phoneNodeHub.currentStatus(), release: release)

        case ("POST", "/api/phone/invoke"):
            guard let body = try? decoder.decode(PhoneNodeInvokeRequest.self, from: req.body),
                  !body.tool.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                sendJSON(conn: conn, status: 400, message: "Invalid invoke request", release: release)
                return
            }
            let verdict = await MainActor.run { store.brainDB.evaluateSentinel(tool: body.tool) }
            if verdict.policy == "deny" {
                await MainActor.run {
                    _ = store.brainDB.recordSentinelAudit(
                        tool: body.tool,
                        accessLevel: verdict.accessLevel,
                        decision: "denied",
                        summary: "Bloqué par règle Sentinel",
                        source: "iphone-bridge"
                    )
                }
                sendEncodable(
                    conn: conn,
                    status: 200,
                    value: PhoneNodeInvokeResponse(ok: false, resultJSON: "{}", error: "Bloqué par la politique Sentinel (\(body.tool))."),
                    release: release
                )
                return
            }
            let invokeResp = await phoneNodeHub.invoke(tool: body.tool, argumentsJSON: body.argumentsJSON)
            await MainActor.run {
                _ = store.brainDB.recordSentinelAudit(
                    tool: body.tool,
                    accessLevel: verdict.accessLevel,
                    decision: invokeResp.ok ? "allowed" : "error",
                    summary: invokeResp.ok ? String(invokeResp.resultJSON.prefix(120)) : (invokeResp.error ?? "Erreur"),
                    source: "iphone-bridge"
                )
            }
            sendEncodable(conn: conn, status: 200, value: invokeResp, release: release)

        // MARK: Sentinel Rules & Audit
        case ("GET", "/api/sentinel/rules"):
            let rules = await MainActor.run { store.brainDB.listSentinelRules() }
            sendEncodable(conn: conn, status: 200, value: rules, release: release)

        case ("POST", "/api/sentinel/rules"):
            guard let body = try? decoder.decode(SentinelRuleUpsertRequest.self, from: req.body),
                  let saved = await MainActor.run(body: {
                      store.brainDB.upsertSentinelRule(
                          toolPattern: body.toolPattern,
                          accessLevel: body.accessLevel,
                          policy: body.policy,
                          note: body.note
                      )
                  }) else {
                sendJSON(conn: conn, status: 400, message: "Invalid Sentinel rule", release: release)
                return
            }
            sendEncodable(conn: conn, status: 200, value: saved, release: release)

        case ("GET", "/api/sentinel/audit"):
            let limit = min(max(Int(req.queryItems["limit"] ?? "80") ?? 80, 1), 250)
            let rows = await MainActor.run { store.brainDB.listSentinelAudit(limit: limit) }
            sendEncodable(conn: conn, status: 200, value: rows, release: release)

        // MARK: Transparent Memory Forget-Topic & Export
        case ("POST", "/api/brain/forget-topic"):
            guard let body = try? decoder.decode(BrainForgetTopicRequest.self, from: req.body) else {
                sendJSON(conn: conn, status: 400, message: "Invalid forget-topic payload", release: release)
                return
            }
            let count = await MainActor.run { () -> Int in
                let c = store.brainDB.forgetTopic(query: body.query)
                if c > 0 { store.refreshAll(force: true) }
                return c
            }
            let msg = count > 0 ? "\(count) souvenir(s) oublié(s)" : "Aucun souvenir correspondant"
            sendEncodable(conn: conn, status: 200, value: BrainForgetTopicResponse(ok: true, archivedCount: count, message: msg), release: release)

        case ("GET", "/api/brain/export"):
            let md = await MainActor.run { store.brainDB.exportActiveMemoriesMarkdown() }
            sendRawResponse(conn: conn, status: 200, contentType: "text/markdown; charset=utf-8", body: Data(md.utf8), release: release)

        // MARK: Artifacts Vault
        case ("GET", "/api/artifacts"):
            let list = Self.listArtifacts()
            sendEncodable(conn: conn, status: 200, value: list, release: release)

        case ("POST", "/api/artifacts/upload"):
            guard let body = try? decoder.decode(ArtifactUploadRequest.self, from: req.body),
                  let data = Data(base64Encoded: body.base64Data),
                  !data.isEmpty,
                  data.count <= 20 * 1024 * 1024 else {
                sendJSON(conn: conn, status: 400, message: "Invalid artifact upload (max 20 MB)", release: release)
                return
            }
            let safeName = Self.sanitizeFilename(body.filename)
            let dir = Self.artifactsDirectory()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let target = dir.appendingPathComponent(safeName)
            do {
                try data.write(to: target, options: .atomic)
                let dto = ArtifactDTO(
                    name: safeName,
                    sizeBytes: data.count,
                    mimeType: Self.mimeType(for: safeName),
                    modifiedAt: Date(),
                    urlPath: "/api/artifacts/file/\(safeName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? safeName)"
                )
                sendEncodable(conn: conn, status: 201, value: dto, release: release)
            } catch {
                sendJSON(conn: conn, status: 500, message: "Write failed", release: release)
            }

        // MARK: Routines Create
        case ("POST", "/api/crons/create"):
            guard let body = try? decoder.decode(RoutineCreateRequest.self, from: req.body) else {
                sendJSON(conn: conn, status: 400, message: "Invalid routine payload", release: release)
                return
            }
            let res = Self.createCronJob(body)
            if res.ok {
                await MainActor.run { store.refreshAll(force: true) }
            }
            sendEncodable(conn: conn, status: res.ok ? 201 : 400, value: res, release: release)

        // MARK: Live Browser
        case ("GET", "/api/browser/status"):
            sendEncodable(conn: conn, status: 200, value: liveBrowser.status(), release: release)

        case ("GET", "/api/browser/screenshot"):
            guard let png = liveBrowser.screenshotData() else {
                sendJSON(conn: conn, status: 404, message: "No browser screenshot available", release: release)
                return
            }
            sendRawResponse(conn: conn, status: 200, contentType: "image/png", body: png, release: release)

        case ("POST", "/api/browser/navigate"):
            guard let body = try? decoder.decode(LiveBrowserNavigateRequest.self, from: req.body),
                  !body.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                sendJSON(conn: conn, status: 400, message: "Invalid URL", release: release)
                return
            }
            let status = await liveBrowser.navigate(url: body.url)
            await MainActor.run {
                _ = store.brainDB.recordSentinelAudit(
                    tool: "live_browser_navigate",
                    accessLevel: "read",
                    decision: "allowed",
                    summary: String(status.url.prefix(120)),
                    source: "live-browser"
                )
            }
            sendEncodable(conn: conn, status: 200, value: status, release: release)

        case ("POST", "/api/browser/action"):
            guard let body = try? decoder.decode(LiveBrowserActionRequest.self, from: req.body) else {
                sendJSON(conn: conn, status: 400, message: "Invalid browser action", release: release)
                return
            }
            let status = await liveBrowser.perform(action: body.action)
            sendEncodable(conn: conn, status: 200, value: status, release: release)

        // MARK: Voice TTS (Local Neural Kokoro / Qwen3-TTS warm daemon with offline macOS say fallback)
        case ("POST", "/api/voice/tts"):
            guard let body = try? decoder.decode(VoiceTTSRequest.self, from: req.body),
                  !body.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                sendJSON(conn: conn, status: 400, message: "Empty TTS text", release: release)
                return
            }
            guard let audio = await Self.synthesizeSpeechLocal(text: body.text, voice: body.voice, engine: body.engine, speed: body.speed) else {
                sendJSON(conn: conn, status: 500, message: "TTS generation failed", release: release)
                return
            }
            sendRawResponse(conn: conn, status: 200, contentType: audio.contentType, body: audio.data, release: release)

        // MARK: Fast Direct Voice Chat (zero-buffering SSE straight to splash-m5, no thinking overhead)
        case ("POST", "/api/voice/chat"):
            guard let body = try? decoder.decode(VoiceChatRequest.self, from: req.body),
                  !body.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                sendJSON(conn: conn, status: 400, message: "Empty voice message", release: release)
                return
            }
            await streamDirectVoiceChat(body, store: store, conn: conn, release: release)

        // MARK: Coaching (Santé / Budget / Wishlist)
        case ("GET", "/api/coaching/summary"):
            let summary = await MainActor.run { Self.buildCoachingSummary(brainDB: store.brainDB) }
            sendEncodable(conn: conn, status: 200, value: summary, release: release)

        // MARK: Local Media Studio (Fast + Edit + Uncensored Ultra Auto-Swap)
        case ("GET", "/api/media/status"):
            let (paused, graceRem) = await ultraMedia.statusSnapshot()
            sendEncodable(conn: conn, status: 200, value: Self.detectMediaStatus(glimmerPaused: paused, graceRemaining: graceRem), release: release)

        case ("POST", "/api/media/restore-llm"):
            let resp = await ultraMedia.restoreGlimmerNow(store: store)
            sendEncodable(conn: conn, status: resp.ok ? 200 : 500, value: resp, release: release)

        case ("POST", "/api/media/generate"):
            guard let body = try? decoder.decode(MediaGenerateRequest.self, from: req.body),
                  !body.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                sendJSON(conn: conn, status: 400, message: "Invalid media prompt", release: release)
                return
            }
            let resp: MediaGenerateResponse
            if body.tier == "ultra" {
                resp = await ultraMedia.runUltra(request: body, store: store)
            } else {
                resp = await Self.generateMediaLocal(body)
            }
            sendEncodable(conn: conn, status: resp.ok ? 201 : 500, value: resp, release: release)

        case ("POST", "/api/health/sync"):
            guard let body = try? decoder.decode(HealthSyncRequest.self, from: req.body) else {
                sendJSON(conn: conn, status: 400, message: "Invalid health payload", release: release)
                return
            }
            let dateLabel = body.dateISO?.isEmpty == false ? body.dateISO! : String(ISO8601DateFormatter().string(from: Date()).prefix(10))
            var lines: [String] = []
            if let s = body.steps { lines.append("Pas : \(s)") }
            if let k = body.activeEnergyKcal { lines.append(String(format: "Calories actives : %.0f kcal", k)) }
            if let sl = body.sleepHours { lines.append(String(format: "Sommeil : %.1f h", sl)) }
            if let hr = body.heartRateAvg { lines.append(String(format: "FC moyenne : %.0f bpm", hr)) }
            if let n = body.note, !n.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lines.append(n) }
            guard !lines.isEmpty else {
                sendJSON(conn: conn, status: 400, message: "Empty health payload", release: release)
                return
            }
            let summary = lines.joined(separator: " · ")
            let outcome = await MainActor.run { () -> BrainDatabase.UpsertOutcome in
                let r = store.brainDB.upsertContextMemory(
                    subject: "Santé iPhone \(dateLabel)",
                    kind: "fact",
                    content: summary,
                    tags: "iphone,healthkit",
                    importance: 5,
                    source: "iphone_health"
                )
                if case .unchanged = r {} else {
                    store.refreshAll(force: true)
                }
                return r
            }
            switch outcome {
            case .inserted(let id):
                sendEncodable(conn: conn, status: 201, value: RemoteActionResponse(ok: true, message: "Santé synchronisée (#\(id))"), release: release)
            case .updated(let id):
                sendEncodable(conn: conn, status: 200, value: RemoteActionResponse(ok: true, message: "Santé mise à jour (#\(id))"), release: release)
            case .unchanged:
                sendEncodable(conn: conn, status: 200, value: RemoteActionResponse(ok: true, message: "Santé inchangée"), release: release)
            case .failed:
                sendEncodable(conn: conn, status: 500, value: RemoteActionResponse(ok: false, message: "Erreur SQLite"), release: release)
            }

        case ("POST", "/api/share"):
            guard let body = try? decoder.decode(ShareInboxRequest.self, from: req.body) else {
                sendJSON(conn: conn, status: 400, message: "Invalid share payload", release: release)
                return
            }
            let parts = [body.title, body.text, body.url].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            let combined = parts.joined(separator: "\n")
            guard !combined.isEmpty else {
                sendJSON(conn: conn, status: 400, message: "Empty share payload", release: release)
                return
            }
            let id = await MainActor.run { () -> Int64? in
                let r = store.brainDB.remember(
                    content: combined,
                    kind: "fact",
                    subject: body.title?.isEmpty == false ? body.title! : "Partage iPhone",
                    tags: "iphone,share",
                    importance: 6,
                    source: "iphone_share"
                )
                store.refreshAll(force: true)
                return r
            }
            sendEncodable(conn: conn, status: 201, value: RemoteActionResponse(ok: id != nil, message: id != nil ? "Partagé (#\(id!))" : "Erreur"), release: release)

        default:
            if (req.method == "PATCH" || req.method == "POST"), req.path.hasPrefix("/api/notifications/") {
                let idStr = String(req.path.dropFirst("/api/notifications/".count))
                guard let id = Int(idStr),
                      let body = try? decoder.decode(AgentNotificationUpdateRequest.self, from: req.body) else {
                    sendJSON(conn: conn, status: 400, message: "Invalid notification update payload", release: release)
                    return
                }
                let updated = await MainActor.run {
                    store.brainDB.updateNotification(id: id, status: body.status, sessionId: body.sessionId)
                }
                guard let updated else {
                    sendJSON(conn: conn, status: 404, message: "Notification introuvable", release: release)
                    return
                }
                sendEncodable(conn: conn, status: 200, value: updated, release: release)
                return
            }
            if req.method == "DELETE", req.path.hasPrefix("/api/sentinel/rules/") {
                let raw = String(req.path.dropFirst("/api/sentinel/rules/".count))
                let pattern = raw.removingPercentEncoding ?? raw
                let ok = await MainActor.run { store.brainDB.deleteSentinelRule(pattern: pattern) }
                sendEncodable(conn: conn, status: ok ? 200 : 404, value: RemoteActionResponse(ok: ok, message: ok ? "Règle supprimée" : "Introuvable"), release: release)
                return
            }
            if req.method == "GET", req.path.hasPrefix("/api/artifacts/file/") {
                let raw = String(req.path.dropFirst("/api/artifacts/file/".count))
                let decoded = raw.removingPercentEncoding ?? raw
                let safeName = Self.sanitizeFilename(decoded)
                let fileURL = Self.artifactsDirectory().appendingPathComponent(safeName)
                guard let data = try? Data(contentsOf: fileURL) else {
                    sendJSON(conn: conn, status: 404, message: "Artifact introuvable", release: release)
                    return
                }
                sendRawResponse(conn: conn, status: 200, contentType: Self.mimeType(for: safeName), body: data, release: release)
                return
            }
            if (req.method == "PATCH" || req.method == "POST"), req.path.hasPrefix("/api/brain/memories/") {
                let idStr = String(req.path.dropFirst("/api/brain/memories/".count))
                guard let id = Int(idStr),
                      let body = try? decoder.decode(BrainMemoryUpdateRequest.self, from: req.body) else {
                    sendJSON(conn: conn, status: 400, message: "Invalid memory update payload", release: release)
                    return
                }
                let ok = await MainActor.run { () -> Bool in
                    let res = store.brainDB.updateMemory(
                        id: id,
                        kind: body.kind,
                        subject: body.subject,
                        content: body.content,
                        tags: body.tags,
                        importance: body.importance
                    )
                    if res { store.refreshAll(force: true) }
                    return res
                }
                sendEncodable(conn: conn, status: ok ? 200 : 404, value: RemoteActionResponse(ok: ok, message: ok ? "Souvenir mis à jour" : "Introuvable"), release: release)
                return
            }
            if req.method == "DELETE", req.path.hasPrefix("/api/crons/") {
                let rawId = String(req.path.dropFirst("/api/crons/".count))
                let id = rawId.removingPercentEncoding ?? rawId
                let res = Self.deleteCronJob(id: id)
                if res.ok {
                    await MainActor.run { store.refreshAll(force: true) }
                }
                sendEncodable(conn: conn, status: res.ok ? 200 : 404, value: res, release: release)
                return
            }
            if req.method == "DELETE", req.path.hasPrefix("/api/brain/memories/") {
                let idStr = String(req.path.dropFirst("/api/brain/memories/".count))
                guard let id = Int(idStr) else {
                    sendJSON(conn: conn, status: 400, message: "Invalid memory id", release: release)
                    return
                }
                let ok = await MainActor.run { () -> Bool in
                    let res = store.brainDB.forget(id: id)
                    store.refreshAll(force: true)
                    return res
                }
                sendEncodable(conn: conn, status: 200, value: RemoteActionResponse(ok: ok, message: ok ? "Archivé" : "Introuvable"), release: release)
                return
            }
            if req.method == "POST", req.path.hasPrefix("/api/crons/"), req.path.hasSuffix("/run") {
                let stripped = String(req.path.dropFirst("/api/crons/".count).dropLast("/run".count))
                let job = await MainActor.run { store.cronJobs.first(where: { $0.id == stripped }) }
                guard let job else {
                    sendJSON(conn: conn, status: 404, message: "Cron introuvable", release: release)
                    return
                }
                await MainActor.run { store.runCronNow(job) }
                sendEncodable(conn: conn, status: 200, value: RemoteActionResponse(ok: true, message: "Cron \(job.name) lancé"), release: release)
                return
            }
            if req.method == "POST", req.path.hasPrefix("/api/crons/"), req.path.hasSuffix("/toggle") {
                let stripped = String(req.path.dropFirst("/api/crons/".count).dropLast("/toggle".count))
                guard let body = try? decoder.decode(CronToggleRequest.self, from: req.body) else {
                    sendJSON(conn: conn, status: 400, message: "Invalid toggle payload", release: release)
                    return
                }
                let job = await MainActor.run { store.cronJobs.first(where: { $0.id == stripped }) }
                guard let job else {
                    sendJSON(conn: conn, status: 404, message: "Cron introuvable", release: release)
                    return
                }
                await MainActor.run { store.toggleCronEnabled(job, enabled: body.enabled) }
                let label = body.enabled ? "activé" : "en pause"
                sendEncodable(conn: conn, status: 200, value: RemoteActionResponse(ok: true, message: "Cron \(job.name) \(label)"), release: release)
                return
            }
            sendJSON(conn: conn, status: 404, message: "Route not found", release: release)
        }
    }

    // MARK: - Zero-Buffering Reverse Proxy to Hermes api_server

    private func proxyToHermes(_ req: HTTPRequest, conn: NWConnection, release: @escaping @Sendable () -> Void) async {
        guard let apiKey = auth.readHermesAPIKey() else {
            sendJSON(conn: conn, status: 502, message: "Hermes API_SERVER_KEY unavailable", release: release)
            return
        }
        let apiPort = auth.readHermesAPIPort()
        var subPath = String(req.path.dropFirst("/api/hermes".count))
        if subPath.isEmpty { subPath = "/" }
        let targetStr = "http://127.0.0.1:\(apiPort)\(subPath)" + (req.query.isEmpty ? "" : "?\(req.query)")
        guard let url = URL(string: targetStr) else {
            sendJSON(conn: conn, status: 400, message: "Invalid proxy URL", release: release)
            return
        }

        var upstream = URLRequest(url: url)
        upstream.httpMethod = req.method
        upstream.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        if let ct = req.headers["content-type"] {
            upstream.setValue(ct, forHTTPHeaderField: "Content-Type")
        }
        if let accept = req.headers["accept"] {
            upstream.setValue(accept, forHTTPHeaderField: "Accept")
        }
        if !req.body.isEmpty && req.method != "GET" && req.method != "HEAD" {
            upstream.httpBody = req.body
        }

        let isLikelySSE = (req.headers["accept"]?.lowercased().contains("text/event-stream") == true)
            || subPath.hasSuffix("/events")
            || subPath.hasSuffix("/chat/stream")

        if isLikelySSE {
            await proxySSEStream(upstream: upstream, subPath: subPath, conn: conn, release: release)
            return
        }

        do {
            let (data, resp) = try await proxySession.data(for: upstream)
            let http = resp as? HTTPURLResponse
            let status = http?.statusCode ?? 502
            let contentType = http?.value(forHTTPHeaderField: "Content-Type") ?? "application/json"
            sendRawResponse(conn: conn, status: status, contentType: contentType, body: data, release: release)
        } catch {
            sendJSON(conn: conn, status: 502, message: "Upstream error: \(error.localizedDescription)", release: release)
        }
    }

    private final class AtomicFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() {
            lock.lock(); value = true; lock.unlock()
        }
        func setIfFalse() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if value { return false }
            value = true
            return true
        }
        func get() -> Bool {
            lock.lock(); defer { lock.unlock() }; return value
        }
    }

    private func proxySSEStream(
        upstream: URLRequest,
        subPath: String,
        conn: NWConnection,
        release: @escaping @Sendable () -> Void
    ) async {
        let startTime = Date()
        let runIdFromPath = Self.extractRunId(from: subPath)
        let clientDisconnected = AtomicFlag()

        conn.stateUpdateHandler = { state in
            switch state {
            case .failed, .cancelled:
                clientDisconnected.set()
                release()
            default:
                break
            }
        }

        do {
            let (bytes, resp) = try await proxySession.bytes(for: upstream)
            guard let http = resp as? HTTPURLResponse else {
                sendJSON(conn: conn, status: 502, message: "Invalid SSE upstream response", release: release)
                return
            }

            let status = http.statusCode
            let reason = HTTPURLResponse.localizedString(forStatusCode: status)
            let ct = http.value(forHTTPHeaderField: "Content-Type") ?? "text/event-stream; charset=utf-8"

            if status >= 400 {
                var errBytes: [UInt8] = []
                for try await b in bytes {
                    errBytes.append(b)
                    if errBytes.count >= 8192 { break }
                }
                sendRawResponse(conn: conn, status: status, contentType: ct, body: Data(errBytes), release: release)
                return
            }

            let head = "HTTP/1.1 \(status) \(reason)\r\n"
                + "Content-Type: \(ct)\r\n"
                + "Cache-Control: no-cache\r\n"
                + "Connection: close\r\n"
                + "X-Accel-Buffering: no\r\n\r\n"
            if !(await sendChunkAsync(conn: conn, data: Data(head.utf8))) {
                clientDisconnected.set()
            }

            var parser = SSEParser()
            var lineBytes: [UInt8] = []
            lineBytes.reserveCapacity(512)
            var outBuffer = Data()
            outBuffer.reserveCapacity(1024)

            for try await b in bytes {
                if clientDisconnected.get() {
                    // Keep watching SSE lightly ONLY for HA push notification hooks on long runs
                    if b == 0x0A {
                        let line = String(decoding: lineBytes, as: UTF8.self)
                        lineBytes.removeAll(keepingCapacity: true)
                        if let frame = parser.feed(line: line) {
                            handlePushHook(frame: frame, runIdFallback: runIdFromPath, elapsed: Date().timeIntervalSince(startTime), disconnected: true)
                        }
                    } else {
                        lineBytes.append(b)
                    }
                    continue
                }

                outBuffer.append(b)
                if b == 0x0A {
                    let line = String(decoding: lineBytes, as: UTF8.self)
                    lineBytes.removeAll(keepingCapacity: true)
                    if let frame = parser.feed(line: line) {
                        handlePushHook(frame: frame, runIdFallback: runIdFromPath, elapsed: Date().timeIntervalSince(startTime), disconnected: false)
                    }
                    // Flush every line immediately (zero buffering over WireGuard!)
                    if !outBuffer.isEmpty {
                        if !(await sendChunkAsync(conn: conn, data: outBuffer)) {
                            clientDisconnected.set()
                        }
                        outBuffer.removeAll(keepingCapacity: true)
                    }
                } else {
                    lineBytes.append(b)
                    if outBuffer.count >= 1024 {
                        if !(await sendChunkAsync(conn: conn, data: outBuffer)) {
                            clientDisconnected.set()
                        }
                        outBuffer.removeAll(keepingCapacity: true)
                    }
                }
            }

            if !outBuffer.isEmpty && !clientDisconnected.get() {
                if !(await sendChunkAsync(conn: conn, data: outBuffer)) {
                    clientDisconnected.set()
                }
            }
            if !clientDisconnected.get() {
                conn.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                    conn.cancel()
                    release()
                })
            } else {
                release()
            }
        } catch {
            if !clientDisconnected.get() {
                sendJSON(conn: conn, status: 502, message: "SSE proxy failed", release: release)
            } else {
                release()
            }
        }
    }

    private func sendChunkAsync(conn: NWConnection, data: Data) async -> Bool {
        await withCheckedContinuation { continuation in
            conn.send(content: data, completion: .contentProcessed { error in
                continuation.resume(returning: error == nil)
            })
        }
    }

    // MARK: - Local Proactive Notification Hook (100% Zero Home Assistant)

    private func handlePushHook(frame: SSEFrame, runIdFallback: String?, elapsed: TimeInterval, disconnected: Bool) {
        let phoneActiveInForeground = phoneNodeHub.currentStatus().connected
        let evt = HermesRunEventDTO.parse(frame: frame)
        switch evt {
        case .approvalRequest(let ap):
            guard disconnected || !phoneActiveInForeground else { return }
            let rid = ap.runId.isEmpty ? (runIdFallback ?? "") : ap.runId
            let sub = rid.isEmpty ? "Approbation" : "hermesdeck://run/\(rid)"
            let body = ap.command.isEmpty ? (ap.description.isEmpty ? "Action agent en attente" : ap.description) : ap.command
            emitLocalNotification(title: "HermesDeck — Approbation requise", message: String(body.prefix(160)), subtitle: sub, runId: rid.isEmpty ? nil : rid)

        case .runCompleted:
            guard disconnected && !phoneActiveInForeground && elapsed >= 10.0 else { return }
            let rid = runIdFallback ?? ""
            let sub = rid.isEmpty ? "Tâche terminée" : "hermesdeck://run/\(rid)"
            emitLocalNotification(title: "HermesDeck — Tâche terminée", message: "Votre agent a terminé sa réponse.", subtitle: sub, runId: rid.isEmpty ? nil : rid)

        case .runFailed(let msg):
            guard disconnected && !phoneActiveInForeground && elapsed >= 10.0 else { return }
            let rid = runIdFallback ?? ""
            let sub = rid.isEmpty ? "Erreur" : "hermesdeck://run/\(rid)"
            emitLocalNotification(title: "HermesDeck — Erreur run", message: String(msg.prefix(160)), subtitle: sub, runId: rid.isEmpty ? nil : rid)

        default:
            break
        }
    }

    private func emitLocalNotification(title: String, message: String, subtitle: String, runId: String?) {
        let storeRef = store
        let hubRef = phoneNodeHub
        Task { @MainActor in
            if let created = storeRef?.brainDB.createNotification(
                title: title,
                subtitle: subtitle,
                message: message,
                category: "run",
                source: "companion",
                runId: runId
            ) {
                hubRef.broadcastNotification(created)
            }
        }
        fireMacNotifyLocalOnly(title: title, message: message, subtitle: subtitle)
    }

    private func fireMacNotifyLocalOnly(title: String, message: String, subtitle: String) {
        let bin = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/mac-notify").path
        guard FileManager.default.isExecutableFile(atPath: bin) else { return }
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bin)
            p.arguments = ["--local-only", title, message, subtitle]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
        }
    }

    private static func extractRunId(from subPath: String) -> String? {
        // Matches /v1/runs/{id}/events or /p/{profile}/v1/runs/{id}/events
        let comps = subPath.split(separator: "/").map(String.init)
        if let idx = comps.firstIndex(of: "runs"), idx + 1 < comps.count {
            return comps[idx + 1]
        }
        return nil
    }

    // MARK: - Muse Local Helpers (Artifacts, Routines, Voice TTS, Coaching, Media)

    static func artifactsDirectory() -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".hermes/artifacts")
    }

    static func sanitizeFilename(_ raw: String) -> String {
        let base = URL(fileURLWithPath: raw).lastPathComponent
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let cleaned = String(base.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        let trimmed = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return trimmed.isEmpty ? "artifact.bin" : String(trimmed.prefix(120))
    }

    static func mimeType(for filename: String) -> String {
        switch URL(fileURLWithPath: filename).pathExtension.lowercased() {
        case "pdf": return "application/pdf"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "md": return "text/markdown; charset=utf-8"
        case "txt", "log": return "text/plain; charset=utf-8"
        case "csv": return "text/csv; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "mp3": return "audio/mpeg"
        case "m4a": return "audio/mp4"
        case "wav": return "audio/wav"
        default: return "application/octet-stream"
        }
    }

    static func listArtifacts() -> [ArtifactDTO] {
        let dir = artifactsDirectory()
        let fm = FileManager.default
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let entries = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return entries.compactMap { url in
            let rv = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey])
            guard rv?.isRegularFile == true else { return nil }
            let name = url.lastPathComponent
            let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
            return ArtifactDTO(
                name: name,
                sizeBytes: rv?.fileSize ?? 0,
                mimeType: mimeType(for: name),
                modifiedAt: rv?.contentModificationDate ?? Date(),
                urlPath: "/api/artifacts/file/\(encoded)"
            )
        }
        .sorted { $0.modifiedAt > $1.modifiedAt }
    }

    private static func jobsFileURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".hermes/cron/jobs.json")
    }

    static func createCronJob(_ req: RoutineCreateRequest) -> RemoteActionResponse {
        let cleanName = req.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSched = req.schedule.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPrompt = req.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !cleanSched.isEmpty, !cleanPrompt.isEmpty else {
            return RemoteActionResponse(ok: false, message: "Nom, planning et consigne requis")
        }
        let url = jobsFileURL()
        guard let data = try? Data(contentsOf: url),
              var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return RemoteActionResponse(ok: false, message: "jobs.json inaccessible")
        }
        var jobs = (root["jobs"] as? [[String: Any]]) ?? []
        let id = "routine_" + String(UUID().uuidString.prefix(12)).lowercased()
        let scheduleDict: [String: Any]
        if cleanSched.lowercased().hasPrefix("every "),
           let mins = Int(cleanSched.dropFirst(6).replacingOccurrences(of: "m", with: "").trimmingCharacters(in: .whitespaces)) {
            scheduleDict = ["kind": "interval", "minutes": max(1, mins), "display": "every \(max(1, mins))m"]
        } else {
            scheduleDict = ["kind": "cron", "expr": cleanSched, "display": cleanSched]
        }
        let nowISO = ISO8601DateFormatter().string(from: Date())
        let job: [String: Any] = [
            "id": id,
            "name": cleanName,
            "prompt": cleanPrompt,
            "schedule": scheduleDict,
            "schedule_display": cleanSched,
            "enabled": req.enabled,
            "state": req.enabled ? "scheduled" : "paused",
            "created_at": nowISO,
            "deliver": "local",
            "reasoning_effort": "low",
        ]
        jobs.append(job)
        root["jobs"] = jobs
        root["updated_at"] = nowISO
        guard let out = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]) else {
            return RemoteActionResponse(ok: false, message: "Erreur sérialisation jobs.json")
        }
        do {
            try out.write(to: url, options: .atomic)
            return RemoteActionResponse(ok: true, message: "Routine « \(cleanName) » créée (\(id))")
        } catch {
            return RemoteActionResponse(ok: false, message: "Écriture jobs.json échouée")
        }
    }

    static func deleteCronJob(id: String) -> RemoteActionResponse {
        let url = jobsFileURL()
        guard let data = try? Data(contentsOf: url),
              var root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return RemoteActionResponse(ok: false, message: "jobs.json inaccessible")
        }
        var jobs = (root["jobs"] as? [[String: Any]]) ?? []
        let before = jobs.count
        jobs.removeAll { (($0["id"] as? String) ?? "") == id }
        guard jobs.count < before else {
            return RemoteActionResponse(ok: false, message: "Routine introuvable")
        }
        root["jobs"] = jobs
        root["updated_at"] = ISO8601DateFormatter().string(from: Date())
        guard let out = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]) else {
            return RemoteActionResponse(ok: false, message: "Erreur sérialisation jobs.json")
        }
        do {
            try out.write(to: url, options: .atomic)
            return RemoteActionResponse(ok: true, message: "Routine supprimée")
        } catch {
            return RemoteActionResponse(ok: false, message: "Écriture jobs.json échouée")
        }
    }

    private func streamDirectVoiceChat(
        _ req: VoiceChatRequest,
        store: DeckStore,
        conn: NWConnection,
        release: @escaping @Sendable () -> Void
    ) async {
        let modelName = await MainActor.run {
            let m = store.activeModelName.trimmingCharacters(in: .whitespacesAndNewlines)
            return m.isEmpty ? "muse-glimmer-1.5-30b-abliterated-int4" : m
        }
        let splashURLStr = await MainActor.run { store.config.resolvedSplashURL }
        let brainHits: [String] = req.useBrainContext
            ? await MainActor.run {
                store.brainDB.search(query: req.text, kind: nil, limit: 3)
                    .map { "- \($0.subject): \(String($0.content.prefix(160)))" }
            }
            : []

        var systemPrompt = """
        Tu es Hermes, l'assistant vocal personnel sur MacBook Pro. Réponds en français naturel, chaleureux et ultra-concis (2 à 3 phrases courtes maximum). N'utilise JAMAIS de Markdown, ni listes à puces, ni astérisques, ni liens, ni code.
        """
        if !brainHits.isEmpty {
            systemPrompt += "\nContexte utile :\n" + brainHits.joined(separator: "\n")
        }

        var messages: [[String: String]] = [["role": "system", "content": systemPrompt]]
        for turn in req.history.suffix(6) {
            let r = (turn.role == "assistant") ? "assistant" : "user"
            messages.append(["role": r, "content": String(turn.content.prefix(600))])
        }
        messages.append(["role": "user", "content": req.text])

        let base = CompanionNetworkHelpers.normalizedBaseURL(splashURLStr.isEmpty ? "http://127.0.0.1:8000" : splashURLStr)
        guard let url = URL(string: "\(base)/v1/chat/completions") else {
            sendJSON(conn: conn, status: 500, message: "Invalid LLM URL", release: release)
            return
        }

        let bodyObj: [String: Any] = [
            "model": modelName,
            "messages": messages,
            "stream": true,
            "max_tokens": 260,
            "temperature": 0.65,
            "reasoning_effort": "none",
            "chat_template_kwargs": ["enable_thinking": false],
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: bodyObj) else {
            sendJSON(conn: conn, status: 500, message: "Encoding error", release: release)
            return
        }

        var upstream = URLRequest(url: url)
        upstream.httpMethod = "POST"
        upstream.timeoutInterval = 45
        upstream.setValue("application/json", forHTTPHeaderField: "Content-Type")
        upstream.httpBody = bodyData

        let head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream; charset=utf-8\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n"
        conn.send(content: Data(head.utf8), completion: .contentProcessed { _ in })

        func sendEvent(_ dict: [String: Any]) {
            guard let d = try? JSONSerialization.data(withJSONObject: dict),
                  let s = String(data: d, encoding: .utf8) else { return }
            conn.send(content: Data("data: \(s)\n\n".utf8), completion: .contentProcessed { _ in })
        }

        do {
            let (bytes, resp) = try await proxySession.bytes(for: upstream)
            if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
                sendEvent(["error": "Modèle indisponible (HTTP \(http.statusCode))"])
                conn.send(content: Data(), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                    conn.cancel(); release()
                })
                return
            }

            var inThink = false
            for try await line in bytes.lines {
                guard line.hasPrefix("data:") else { continue }
                let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                if payload == "[DONE]" { break }
                guard let data = payload.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let choices = obj["choices"] as? [[String: Any]],
                      let deltaObj = choices.first?["delta"] as? [String: Any],
                      var text = deltaObj["content"] as? String, !text.isEmpty else { continue }

                // Stateful <think>...</think> strip across streamed chunks
                if text.contains("<think>") {
                    inThink = true
                    if let r = text.range(of: "<think>") {
                        let before = String(text[..<r.lowerBound])
                        if !before.isEmpty { sendEvent(["delta": before]) }
                    }
                    if let end = text.range(of: "</think>") {
                        inThink = false
                        text = String(text[end.upperBound...])
                    } else {
                        continue
                    }
                } else if inThink {
                    if let end = text.range(of: "</think>") {
                        inThink = false
                        text = String(text[end.upperBound...])
                    } else {
                        continue
                    }
                }
                if !text.isEmpty {
                    sendEvent(["delta": text])
                }
            }
            sendEvent(["done": true])
        } catch {
            sendEvent(["error": error.localizedDescription])
        }
        conn.send(content: Data(), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            conn.cancel(); release()
        })
    }

    static func synthesizeSpeechLocal(
        text rawText: String,
        voice: String?,
        engine: String? = nil,
        speed: Double? = nil
    ) async -> (data: Data, contentType: String)? {
        let cleaned = String(VoiceTextCleaner.cleanForSpeech(rawText).prefix(900))
        guard !cleaned.isEmpty else { return nil }

        // 1. Local warm neural TTS daemon (Kokoro-82M / Qwen3-TTS MLX on 127.0.0.1:8744)
        if let daemonURL = URL(string: "http://127.0.0.1:8744/tts") {
            let payload: [String: Any] = [
                "text": cleaned,
                "engine": (engine?.isEmpty == false) ? engine! : "kokoro",
                "voice": (voice?.isEmpty == false) ? voice! : "ff_siwis",
                "speed": min(1.35, max(0.75, speed ?? 1.05)),
            ]
            if let bodyData = try? JSONSerialization.data(withJSONObject: payload) {
                var req = URLRequest(url: daemonURL)
                req.httpMethod = "POST"
                req.timeoutInterval = 20
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = bodyData
                if let (data, resp) = try? await URLSession.shared.data(for: req),
                   let http = resp as? HTTPURLResponse, http.statusCode == 200, data.count > 256 {
                    let ct = http.value(forHTTPHeaderField: "Content-Type") ?? "audio/wav"
                    return (data, ct)
                }
            }
        }

        // 2. Last-resort 100% offline macOS fallback (`say` -> `afconvert` M4A)
        return await Task.detached(priority: .userInitiated) { () -> (Data, String)? in
            let tmpDir = FileManager.default.temporaryDirectory
            let stamp = UUID().uuidString
            let aiff = tmpDir.appendingPathComponent("hd_tts_\(stamp).aiff")
            let m4a = tmpDir.appendingPathComponent("hd_tts_\(stamp).m4a")
            defer {
                try? FileManager.default.removeItem(at: aiff)
                try? FileManager.default.removeItem(at: m4a)
            }
            let say = Process()
            say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            say.arguments = ["-o", aiff.path, cleaned]
            say.standardOutput = FileHandle.nullDevice
            say.standardError = FileHandle.nullDevice
            guard (try? say.run()) != nil else { return nil }
            say.waitUntilExit()
            guard say.terminationStatus == 0 else { return nil }

            let conv = Process()
            conv.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
            conv.arguments = ["-f", "m4af", "-d", "aac", aiff.path, m4a.path]
            conv.standardOutput = FileHandle.nullDevice
            conv.standardError = FileHandle.nullDevice
            guard (try? conv.run()) != nil else { return nil }
            conv.waitUntilExit()
            if conv.terminationStatus == 0, let d = try? Data(contentsOf: m4a), d.count > 256 {
                return (d, "audio/mp4")
            }
            return nil
        }.value
    }

    static func buildCoachingSummary(brainDB: BrainDatabase) -> CoachingSummaryDTO {
        let recent = brainDB.listMemories(kind: nil, limit: 200)

        let health = recent
            .filter { CoachingParser.isGenuineHealthMemory(subject: $0.subject, tags: $0.tags, source: $0.source) }
            .map { BrainMemoryDTO(from: $0) }

        var dedupBudget: [BrainMemoryDTO] = []
        var seenIds = Set<Int>()
        for m in recent where !seenIds.contains(m.id) {
            if CoachingParser.isGenuineBudgetMemory(subject: m.subject, tags: m.tags) {
                seenIds.insert(m.id)
                dedupBudget.append(BrainMemoryDTO(from: m))
            }
        }

        let fm = FileManager.default
        let invoicesDir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Factures")
        let invoices: [String] = ((try? fm.contentsOfDirectory(at: invoicesDir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? [])
            .sorted {
                let d1 = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let d2 = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return d1 > d2
            }
            .prefix(12)
            .map(\.lastPathComponent)

        let wishlistURL = fm.homeDirectoryForCurrentUser.appendingPathComponent(".hermes/memories/wishlist.md")
        let wishlistRaw = (try? String(contentsOf: wishlistURL, encoding: .utf8)) ?? ""
        let wishlistItems = CoachingParser.parseWishlistItems(from: wishlistRaw, limit: 12)

        let alerts = brainDB.listNotifications(includeArchived: false, limit: 40)
            .filter { $0.category == "wishlist" }

        return CoachingSummaryDTO(
            healthEntries: Array(health.prefix(10)),
            invoices: invoices,
            budgetNotes: Array(dedupBudget.prefix(10)),
            wishlistItems: wishlistItems,
            wishlistAlerts: Array(alerts.prefix(10))
        )
    }

    private static func findExecutable(named binary: String) -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.hermes/media-venv/bin/\(binary)",
            "\(home)/.local/bin/\(binary)",
            "/opt/homebrew/bin/\(binary)",
        ]
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    static func detectMediaStatus(glimmerPaused: Bool = false, graceRemaining: Int = 0) -> MediaStatusDTO {
        let fastOK = findExecutable(named: "mflux-generate-z-image-turbo") != nil
        let ultraOK = UltraMediaCoordinator.isUltraAvailable()
        if fastOK {
            return MediaStatusDTO(
                available: true,
                backend: "mflux-z-image-turbo",
                detail: "Z-Image-Turbo Q4 (libre · ~5 s)",
                ultraAvailable: ultraOK,
                ultraModel: ultraOK ? "Qwen-Image-2.1 Turbo 8-bit (libre)" : "",
                editAvailable: fastOK || ultraOK,
                glimmerPaused: glimmerPaused,
                graceSecondsRemaining: graceRemaining
            )
        }
        if findExecutable(named: "mflux-generate") != nil {
            return MediaStatusDTO(
                available: true,
                backend: "mflux",
                detail: "MLX Flux prêt sur M5 Pro",
                ultraAvailable: ultraOK,
                ultraModel: ultraOK ? "Qwen-Image-2.1 Turbo 8-bit (libre)" : "",
                editAvailable: ultraOK,
                glimmerPaused: glimmerPaused,
                graceSecondsRemaining: graceRemaining
            )
        }
        return MediaStatusDTO(
            available: false,
            backend: "none",
            detail: "Installez mflux (Z-Image-Turbo Q4) dans ~/.hermes/media-venv"
        )
    }

    static func generateMediaLocal(_ req: MediaGenerateRequest) async -> MediaGenerateResponse {
        let st = detectMediaStatus()
        guard st.available else {
            return MediaGenerateResponse(ok: false, artifact: nil, message: st.detail)
        }
        let dir = artifactsDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let isEdit = (req.mode == "edit") && (req.inputImageBase64?.isEmpty == false)
        let filename = isEdit ? "muse_edit_\(Int(Date().timeIntervalSince1970)).png" : "muse_\(Int(Date().timeIntervalSince1970)).png"
        let outURL = dir.appendingPathComponent(filename)

        let safeWidth = max(256, min(1024, (req.width / 16) * 16))
        let safeHeight = max(256, min(1024, (req.height / 16) * 16))

        var tmpInputURL: URL?
        defer {
            if let tmpInputURL {
                try? FileManager.default.removeItem(at: tmpInputURL)
            }
        }

        let exePath: String?
        var args: [String]
        if st.backend == "mflux-z-image-turbo" {
            exePath = findExecutable(named: "mflux-generate-z-image-turbo")
            args = [
                "--model", "mflux-community/z-image-turbo-mflux-q4",
                "--prompt", req.prompt,
                "--steps", String(max(4, min(req.steps, 12))),
                "--width", String(safeWidth),
                "--height", String(safeHeight),
                "--low-ram",
                "--output", outURL.path,
            ]
        } else {
            exePath = findExecutable(named: "mflux-generate")
            args = [
                "--prompt", req.prompt,
                "--steps", String(max(1, min(req.steps, 20))),
                "--width", String(safeWidth),
                "--height", String(safeHeight),
                "--low-ram",
                "--output", outURL.path,
            ]
        }

        if isEdit, let rawB64 = req.inputImageBase64 {
            let cleanB64: String
            if let comma = rawB64.firstIndex(of: ","), rawB64.hasPrefix("data:") {
                cleanB64 = String(rawB64[rawB64.index(after: comma)...])
            } else {
                cleanB64 = rawB64
            }
            guard let imgData = Data(base64Encoded: cleanB64, options: .ignoreUnknownCharacters) else {
                return MediaGenerateResponse(ok: false, artifact: nil, message: "Image source invalide.")
            }
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("hd_fast_in_\(UUID().uuidString).png")
            do {
                try imgData.write(to: tmp, options: .atomic)
                tmpInputURL = tmp
                let strength = min(0.92, max(0.20, req.imageStrength ?? 0.60))
                args.append(contentsOf: ["--image-path", tmp.path, "--image-strength", String(format: "%.2f", strength)])
            } catch {
                return MediaGenerateResponse(ok: false, artifact: nil, message: "Écriture image source échouée.")
            }
        }

        guard let binary = exePath else {
            return MediaGenerateResponse(ok: false, artifact: nil, message: "Exécutable introuvable (\(st.backend))")
        }

        let (ok, errText) = await Task.detached(priority: .utility) { () -> (Bool, String) in
            let p = Process()
            let errPipe = Pipe()
            p.executableURL = URL(fileURLWithPath: binary)
            p.arguments = args
            var env = ProcessInfo.processInfo.environment
            env["TQDM_DISABLE"] = "1"
            p.environment = env
            p.standardOutput = FileHandle.nullDevice
            p.standardError = errPipe
            guard (try? p.run()) != nil else { return (false, "Lancement impossible") }
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let errStr = String(decoding: errData, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let success = p.terminationStatus == 0 && FileManager.default.fileExists(atPath: outURL.path)
            return (success, String(errStr.suffix(240)))
        }.value

        if ok, let size = (try? FileManager.default.attributesOfItem(atPath: outURL.path)[.size]) as? Int {
            let art = ArtifactDTO(name: filename, sizeBytes: size, mimeType: "image/png", modifiedAt: Date(), urlPath: "/api/artifacts/file/\(filename)")
            let label = isEdit ? "Photo retouchée" : "Image générée"
            return MediaGenerateResponse(ok: true, artifact: art, message: "\(label) (\(safeWidth)×\(safeHeight))")
        }
        let detail = errText.isEmpty ? "Échec génération locale (\(st.backend))" : "Erreur \(st.backend) : \(errText)"
        return MediaGenerateResponse(ok: false, artifact: nil, message: detail)
    }

    // MARK: - HTTP Response Helpers

    private func sendEncodable<T: Encodable>(conn: NWConnection, status: Int, value: T, release: @escaping @Sendable () -> Void) {
        guard let data = try? encoder.encode(value) else {
            sendJSON(conn: conn, status: 500, message: "Encoding failed", release: release)
            return
        }
        sendRawResponse(conn: conn, status: status, contentType: "application/json; charset=utf-8", body: data, release: release)
    }

    private func sendJSONObject(conn: NWConnection, status: Int, object: [String: Any], release: @escaping @Sendable () -> Void) {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        sendRawResponse(conn: conn, status: status, contentType: "application/json; charset=utf-8", body: data, release: release)
    }

    private func sendJSON(conn: NWConnection, status: Int, message: String, release: @escaping @Sendable () -> Void) {
        let resp = RemoteActionResponse(ok: (200..<300).contains(status), message: message)
        sendEncodable(conn: conn, status: status, value: resp, release: release)
    }

    private func sendRawResponse(
        conn: NWConnection,
        status: Int,
        contentType: String,
        body: Data,
        release: @escaping @Sendable () -> Void
    ) {
        let reason = HTTPURLResponse.localizedString(forStatusCode: status)
        let head = "HTTP/1.1 \(status) \(reason)\r\n"
            + "Content-Type: \(contentType)\r\n"
            + "Content-Length: \(body.count)\r\n"
            + "Connection: close\r\n\r\n"
        var payload = Data(head.utf8)
        payload.append(body)
        conn.send(content: payload, completion: .contentProcessed { _ in
            conn.cancel()
            release()
        })
    }
}
