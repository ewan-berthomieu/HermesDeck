import CryptoKit
import Foundation

// MARK: - Bidirectional iPhone-as-MCP-Node Protocol (Jalon V2)

public struct PhoneNodeStatusDTO: Codable, Equatable, Sendable {
    public var connected: Bool
    public var deviceName: String
    public var iosVersion: String
    public var batteryPercent: Int
    public var batteryState: String
    public var capabilities: [String]
    public var allowedShortcuts: [String]
    public var lastSeen: Date?

    public init(
        connected: Bool = false,
        deviceName: String = "",
        iosVersion: String = "",
        batteryPercent: Int = -1,
        batteryState: String = "unknown",
        capabilities: [String] = [],
        allowedShortcuts: [String] = [],
        lastSeen: Date? = nil
    ) {
        self.connected = connected
        self.deviceName = deviceName
        self.iosVersion = iosVersion
        self.batteryPercent = batteryPercent
        self.batteryState = batteryState
        self.capabilities = capabilities
        self.allowedShortcuts = allowedShortcuts
        self.lastSeen = lastSeen
    }
}

public struct PhoneNodeInvokeRequest: Codable, Equatable, Sendable {
    public var tool: String
    public var argumentsJSON: String

    public init(tool: String, argumentsJSON: String = "{}") {
        self.tool = tool
        self.argumentsJSON = argumentsJSON
    }
}

public struct PhoneNodeInvokeResponse: Codable, Equatable, Sendable {
    public var ok: Bool
    public var resultJSON: String
    public var error: String?

    public init(ok: Bool, resultJSON: String = "{}", error: String? = nil) {
        self.ok = ok
        self.resultJSON = resultJSON
        self.error = error
    }
}

public struct PhoneNodeEnvelope: Codable, Equatable, Sendable {
    public var type: String // "hello", "ping", "pong", "command", "result", "notification"
    public var requestId: String?
    public var tool: String?
    public var argumentsJSON: String?
    public var ok: Bool?
    public var resultJSON: String?
    public var error: String?
    public var status: PhoneNodeStatusDTO?
    public var notification: AgentNotificationDTO?

    public init(
        type: String,
        requestId: String? = nil,
        tool: String? = nil,
        argumentsJSON: String? = nil,
        ok: Bool? = nil,
        resultJSON: String? = nil,
        error: String? = nil,
        status: PhoneNodeStatusDTO? = nil,
        notification: AgentNotificationDTO? = nil
    ) {
        self.type = type
        self.requestId = requestId
        self.tool = tool
        self.argumentsJSON = argumentsJSON
        self.ok = ok
        self.resultJSON = resultJSON
        self.error = error
        self.status = status
        self.notification = notification
    }
}

public struct HealthSyncRequest: Codable, Equatable, Sendable {
    public var dateISO: String?
    public var steps: Int?
    public var activeEnergyKcal: Double?
    public var sleepHours: Double?
    public var heartRateAvg: Double?
    public var note: String?

    public init(
        dateISO: String? = nil,
        steps: Int? = nil,
        activeEnergyKcal: Double? = nil,
        sleepHours: Double? = nil,
        heartRateAvg: Double? = nil,
        note: String? = nil
    ) {
        self.dateISO = dateISO
        self.steps = steps
        self.activeEnergyKcal = activeEnergyKcal
        self.sleepHours = sleepHours
        self.heartRateAvg = heartRateAvg
        self.note = note
    }
}

// MARK: - Deduplicated iPhone-Exclusive Context -> Brain Sync

public struct IPhoneContextEntryDTO: Codable, Equatable, Sendable {
    public var subject: String
    public var content: String
    public var tags: String
    public var importance: Int

    public init(subject: String, content: String, tags: String = "iphone", importance: Int = 5) {
        self.subject = subject
        self.content = content
        self.tags = tags
        self.importance = importance
    }
}

public struct IPhoneContextSyncRequest: Codable, Equatable, Sendable {
    public var entries: [IPhoneContextEntryDTO]

    public init(entries: [IPhoneContextEntryDTO]) {
        self.entries = entries
    }
}

public struct IPhoneContextSyncResponse: Codable, Equatable, Sendable {
    public var ok: Bool
    public var inserted: Int
    public var updated: Int
    public var unchanged: Int
    public var message: String

    public init(ok: Bool, inserted: Int, updated: Int, unchanged: Int, message: String) {
        self.ok = ok
        self.inserted = inserted
        self.updated = updated
        self.unchanged = unchanged
        self.message = message
    }
}

// MARK: - Pure RFC 6455 WebSocket Codec (shared by Mac hub & unit tests)

public enum WebSocketCodec {
    public static func computeAcceptKey(clientKey: String) -> String {
        let magic = clientKey.trimmingCharacters(in: .whitespacesAndNewlines) + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        let digest = Insecure.SHA1.hash(data: Data(magic.utf8))
        return Data(digest).base64EncodedString()
    }

    /// Server -> Client RFC 6455 frame (unmasked per spec).
    public static func encodeServerFrame(opcode: UInt8, payload: Data) -> Data {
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

    /// Parses one complete RFC 6455 frame (handles masked client -> server frames).
    /// Leaves any trailing bytes belonging to subsequent frames in `buffer`.
    public static func parseNextFrame(from buffer: inout Data) -> (opcode: UInt8, payload: Data)? {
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
            let mask = [bytes[maskOffset], bytes[maskOffset + 1], bytes[maskOffset + 2], bytes[maskOffset + 3]]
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
