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
    public var type: String // "hello", "ping", "pong", "command", "result"
    public var requestId: String?
    public var tool: String?
    public var argumentsJSON: String?
    public var ok: Bool?
    public var resultJSON: String?
    public var error: String?
    public var status: PhoneNodeStatusDTO?

    public init(
        type: String,
        requestId: String? = nil,
        tool: String? = nil,
        argumentsJSON: String? = nil,
        ok: Bool? = nil,
        resultJSON: String? = nil,
        error: String? = nil,
        status: PhoneNodeStatusDTO? = nil
    ) {
        self.type = type
        self.requestId = requestId
        self.tool = tool
        self.argumentsJSON = argumentsJSON
        self.ok = ok
        self.resultJSON = resultJSON
        self.error = error
        self.status = status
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
