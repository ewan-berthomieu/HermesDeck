import CryptoKit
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
        let magic = clientKey.trimmingCharacters(in: .whitespacesAndNewlines) + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        let digest = Insecure.SHA1.hash(data: Data(magic.utf8))
        return Data(digest).base64EncodedString()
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

        while let parsed = Self.parseNextFrame(from: &buf) {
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
        let frame = Self.encodeServerFrame(opcode: opcode, payload: payload)
        conn.send(content: frame, completion: .contentProcessed { _ in })
    }

    /// Server -> Client RFC 6455 frame (unmasked per spec).
    static func encodeServerFrame(opcode: UInt8, payload: Data) -> Data {
        var out = Data()
        out.append(0x80 | (opcode & 0x0F))
        let len = payload.count
        if len <= 125 {
            out.append(UInt8(len))
        } else if len <= 65535 {
            out.append(126)
            out.append(UInt8((len >> 8) & 0xFF))
            out.append(UInt8(len & 0xFF))
        } else {
            out.append(127)
            let len64 = UInt64(len)
            for shift in stride(from: 56, through: 0, by: -8) {
                out.append(UInt8((len64 >> shift) & 0xFF))
            }
        }
        out.append(payload)
        return out
    }

    /// Parses one complete RFC 6455 frame (handles masked client->server frames).
    static func parseNextFrame(from buffer: inout Data) -> (opcode: UInt8, payload: Data)? {
        let bytes = Array(buffer)
        guard bytes.count >= 2 else { return nil }
        let opcode = bytes[0] & 0x0F
        let masked = (bytes[1] & 0x80) != 0
        var length = UInt64(bytes[1] & 0x7F)
        var offset = 2

        if length == 126 {
            guard bytes.count >= offset + 2 else { return nil }
            length = (UInt64(bytes[offset]) << 8) | UInt64(bytes[offset + 1])
            offset += 2
        } else if length == 127 {
            guard bytes.count >= offset + 8 else { return nil }
            length = 0
            for i in 0..<8 {
                length = (length << 8) | UInt64(bytes[offset + i])
            }
            offset += 8
        }

        let maskOffset = offset
        if masked {
            guard bytes.count >= offset + 4 else { return nil }
            offset += 4
        }

        guard length <= 4 * 1024 * 1024 else { return nil } // 4 MB safety cap
        let total = offset + Int(length)
        guard bytes.count >= total else { return nil }

        var payload = Data(capacity: Int(length))
        if masked {
            let m0 = bytes[maskOffset]
            let m1 = bytes[maskOffset + 1]
            let m2 = bytes[maskOffset + 2]
            let m3 = bytes[maskOffset + 3]
            let mask = [m0, m1, m2, m3]
            for i in 0..<Int(length) {
                payload.append(bytes[offset + i] ^ mask[i & 3])
            }
        } else if length > 0 {
            payload.append(contentsOf: bytes[offset..<total])
        }

        buffer = Data(bytes.dropFirst(total))
        return (opcode: opcode, payload: payload)
    }
}
