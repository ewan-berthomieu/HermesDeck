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
                "version": "2.6.0",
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
            let invokeResp = await phoneNodeHub.invoke(tool: body.tool, argumentsJSON: body.argumentsJSON)
            sendEncodable(conn: conn, status: 200, value: invokeResp, release: release)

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
