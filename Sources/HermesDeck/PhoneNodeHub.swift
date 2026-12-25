import Foundation
import HermesDeckCore
import Network

/// Minimal RFC 6455 WebSocket Hub bridging the Mac Companion Server to the iPhone-as-MCP-Node.
/// Uses Apple Network.framework + CryptoKit (zero external dependencies).
final class PhoneNodeHub: @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "ai.hermes.deck.phonenode", qos: .userInitiated)
    private var activeConnection: NWConnection?
    private var activeRelease: (@Sendable () -> Void)?
    private var activeSessionID: UUID?
    private var status = PhoneNodeStatusDTO()
    private var pendingInvocations: [String: CheckedContinuation<PhoneNodeInvokeResponse, Never>] = [:]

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

    var onStatusChange: ((PhoneNodeStatusDTO) -> Void)?

    // MARK: - RFC 6455 Handshake Helper

    static func computeAcceptKey(clientKey: String) -> String {
        WebSocketCodec.computeAcceptKey(clientKey: clientKey)
    }

    // MARK: - Status & Lifecycle

    func currentStatus() -> PhoneNodeStatusDTO {
        lock.lock()
        defer { lock.unlock() }
        return status
    }

    func accept(conn: NWConnection, initialTrailingBytes: Data = Data(), release: @escaping @Sendable () -> Void) {
        let sessionID = UUID()
        var oldConn: NWConnection?
        var oldRelease: (@Sendable () -> Void)?
        var cancelledWaiters: [CheckedContinuation<PhoneNodeInvokeResponse, Never>] = []

        lock.lock()
        oldConn = activeConnection
        oldRelease = activeRelease
        activeConnection = conn
        activeRelease = release
        activeSessionID = sessionID
        status.connected = true
        status.lastSeen = Date()
        let current = status
        cancelledWaiters = Array(pendingInvocations.values)
        pendingInvocations.removeAll()
        lock.unlock()

        if let oldConn {
            oldConn.cancel()
        }
        oldRelease?()
        for cont in cancelledWaiters {
            cont.resume(returning: PhoneNodeInvokeResponse(ok: false, error: "iPhone reconnected; retry tool call"))
        }
        onStatusChange?(current)

        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.disconnect(sessionID: sessionID)
            default:
                break
            }
        }

        receiveLoop(conn: conn, sessionID: sessionID, buffer: initialTrailingBytes)
    }

    func disconnectAll() {
        var conn: NWConnection?
        var rel: (@Sendable () -> Void)?
        var waiters: [CheckedContinuation<PhoneNodeInvokeResponse, Never>] = []
        var updated: PhoneNodeStatusDTO?

        lock.lock()
        conn = activeConnection
        rel = activeRelease
        activeConnection = nil
        activeRelease = nil
        activeSessionID = nil
        status.connected = false
        updated = status
        waiters = Array(pendingInvocations.values)
        pendingInvocations.removeAll()
        lock.unlock()

        conn?.cancel()
        rel?()
        for w in waiters {
            w.resume(returning: PhoneNodeInvokeResponse(ok: false, error: "PhoneNodeHub stopped"))
        }
        if let updated { onStatusChange?(updated) }
    }

    private func disconnect(sessionID: UUID) {
        var rel: (@Sendable () -> Void)?
        var waiters: [CheckedContinuation<PhoneNodeInvokeResponse, Never>] = []
        var updated: PhoneNodeStatusDTO?

        lock.lock()
        guard activeSessionID == sessionID else {
            lock.unlock()
            return
        }
        rel = activeRelease
        activeConnection = nil
        activeRelease = nil
        activeSessionID = nil
        status.connected = false
        updated = status
        waiters = Array(pendingInvocations.values)
        pendingInvocations.removeAll()
        lock.unlock()

        rel?()
        for w in waiters {
            w.resume(returning: PhoneNodeInvokeResponse(ok: false, error: "iPhone disconnected"))
        }
        if let updated { onStatusChange?(updated) }
    }

    // MARK: - Proactive Notification Broadcast (Mac -> iPhone WebSocket)

    @discardableResult
    func broadcastNotification(_ notification: AgentNotificationDTO) -> Bool {
        let targetConn = lock.withLock { activeConnection }
        guard let conn = targetConn else { return false }
        let envelope = PhoneNodeEnvelope(type: "notification", notification: notification)
        guard let payload = try? encoder.encode(envelope) else { return false }
        sendFrame(conn: conn, opcode: 0x01, payload: payload)
        return true
    }

    // MARK: - Tool Invocation (Mac MCP -> iPhone WebSocket)

    func invoke(tool: String, argumentsJSON: String, timeout: TimeInterval = 25) async -> PhoneNodeInvokeResponse {
        let requestId = UUID().uuidString

        let targetConn = lock.withLock { activeConnection }

        guard let conn = targetConn else {
            return PhoneNodeInvokeResponse(
                ok: false,
                resultJSON: "{}",
                error: "iPhone non connecté — ouvrez HermesDeck sur l'iPhone (VPN/Wi-Fi actif)."
            )
        }

        let envelope = PhoneNodeEnvelope(
            type: "command",
            requestId: requestId,
            tool: tool,
            argumentsJSON: argumentsJSON
        )
        guard let payload = try? encoder.encode(envelope) else {
            return PhoneNodeInvokeResponse(ok: false, error: "Encoding error")
        }

        return await withCheckedContinuation { continuation in
            lock.lock()
            pendingInvocations[requestId] = continuation
            lock.unlock()

            sendFrame(conn: conn, opcode: 0x01, payload: payload)

            queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self else { return }
                var timedOut: CheckedContinuation<PhoneNodeInvokeResponse, Never>?
                self.lock.lock()
                timedOut = self.pendingInvocations.removeValue(forKey: requestId)
                self.lock.unlock()
                timedOut?.resume(returning: PhoneNodeInvokeResponse(
                    ok: false,
                    resultJSON: "{}",
                    error: "Timeout (\(Int(timeout))s) en attendant la réponse de l'iPhone."
                ))
            }
        }
    }

    // MARK: - RFC 6455 Frame Reader & Writer

    private func receiveLoop(conn: NWConnection, sessionID: UUID, buffer existing: Data) {
        var buf = existing
        var shouldClose = false

        while let parsed = WebSocketCodec.parseNextFrame(from: &buf) {
            switch parsed.opcode {
            case 0x01: // text frame
                handleTextFrame(parsed.payload, conn: conn, sessionID: sessionID)
            case 0x08: // close
                sendFrame(conn: conn, opcode: 0x08, payload: Data())
                shouldClose = true
            case 0x09: // ping -> pong
                sendFrame(conn: conn, opcode: 0x0A, payload: parsed.payload)
            default:
                break
            }
            if shouldClose { break }
        }

        if shouldClose {
            conn.cancel()
            disconnect(sessionID: sessionID)
            return
        }

        let carry = buf
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] chunk, _, isComplete, error in
            guard let self else { return }
            var nextBuf = carry
            if let chunk, !chunk.isEmpty {
                nextBuf.append(chunk)
            }
            if isComplete || error != nil {
                conn.cancel()
                self.disconnect(sessionID: sessionID)
                return
            }
            self.receiveLoop(conn: conn, sessionID: sessionID, buffer: nextBuf)
        }
    }

    private func handleTextFrame(_ data: Data, conn: NWConnection, sessionID: UUID) {
        guard let env = try? decoder.decode(PhoneNodeEnvelope.self, from: data) else { return }

        switch env.type {
        case "hello":
            var updated: PhoneNodeStatusDTO?
            lock.lock()
            if activeSessionID == sessionID {
                if var incoming = env.status {
                    incoming.connected = true
                    incoming.lastSeen = Date()
                    status = incoming
                } else {
                    status.connected = true
                    status.lastSeen = Date()
                }
                updated = status
            }
            lock.unlock()
            if let updated { onStatusChange?(updated) }

        case "ping":
            lock.lock()
            if activeSessionID == sessionID {
                status.lastSeen = Date()
            }
            lock.unlock()
            if let pong = try? encoder.encode(PhoneNodeEnvelope(type: "pong")) {
                sendFrame(conn: conn, opcode: 0x01, payload: pong)
            }

        case "result":
            guard let rid = env.requestId else { return }
            var waiter: CheckedContinuation<PhoneNodeInvokeResponse, Never>?
            lock.lock()
            if activeSessionID == sessionID {
                status.lastSeen = Date()
            }
            waiter = pendingInvocations.removeValue(forKey: rid)
            lock.unlock()
            waiter?.resume(returning: PhoneNodeInvokeResponse(
                ok: env.ok ?? false,
                resultJSON: env.resultJSON ?? "{}",
                error: env.error
            ))

        default:
            break
        }
    }

    private func sendFrame(conn: NWConnection, opcode: UInt8, payload: Data) {
        let frame = WebSocketCodec.encodeServerFrame(opcode: opcode, payload: payload)
        conn.send(content: frame, completion: .contentProcessed { _ in })
    }
}
