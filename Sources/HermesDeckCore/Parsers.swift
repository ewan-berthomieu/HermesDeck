import Foundation

public enum DeckParsers {
    /// Strict JSON parser for `brain stats` (fixes the regex bug that picked up `by_kind.procedure`).
    public static func parseBrainStatsJSON(_ raw: String) -> BrainStats {
        guard let data = raw.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let stats = try? JSONDecoder().decode(BrainStats.self, from: data) else {
            return .empty
        }
        return stats
    }

    /// Parses signed 64-bit integers returned by `ioreg` (which serializes negatives as unsigned uint64).
    public static func parseSignedInt64(_ raw: String) -> Int64? {
        guard let u = UInt64(raw.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return Int64(bitPattern: u)
    }

    /// Parses a native IOKit `AppleSmartBattery` CFProperties dictionary (zero subprocess overhead).
    public static func parseAppleSmartBatteryDict(_ dict: [String: Any]) -> PowerInfo {
        guard !dict.isEmpty else { return .empty }

        func signedInt64(_ value: Any?) -> Int64 {
            guard let value else { return 0 }
            if let i = value as? Int64 { return i }
            if let i = value as? Int { return Int64(i) }
            if let u = value as? UInt64 { return Int64(bitPattern: u) }
            if let n = value as? NSNumber {
                // CFNumber from IOKit may wrap negative 64-bit values as unsigned
                return n.int64Value
            }
            if let s = value as? String {
                if let i = Int64(s) { return i }
                return parseSignedInt64(s) ?? 0
            }
            return 0
        }

        func boolValue(_ value: Any?) -> Bool {
            if let b = value as? Bool { return b }
            if let n = value as? NSNumber { return n.boolValue }
            if let s = value as? String { return s == "Yes" || s == "true" || s == "1" }
            return false
        }

        let adapter = dict["AdapterDetails"] as? [String: Any]
        let battData = dict["BatteryData"] as? [String: Any]
        let telemetry = dict["PowerTelemetryData"] as? [String: Any]

        let onAC = boolValue(dict["ExternalConnected"])
        let isCharging = boolValue(dict["IsCharging"])
        let pct = Int(signedInt64(dict["CurrentCapacity"]))
        let cycles = Int(signedInt64(dict["CycleCount"]))
        let adapterWatts = Int(signedInt64(adapter?["Watts"]))
        let maxCapMah = Int(signedInt64(battData?["AppleRawMaxCapacity"]))
        let designCapMah = Int(signedInt64(battData?["DesignCapacity"]))

        let sysLoadMW = signedInt64(telemetry?["SystemLoad"])
        let sysInMW = signedInt64(telemetry?["SystemPowerIn"])
        let battMW = signedInt64(telemetry?["BatteryPower"])
        let voltMV = signedInt64(telemetry?["SystemVoltageIn"])
        let currMA = signedInt64(telemetry?["SystemCurrentIn"])

        return PowerInfo(
            onAC: onAC,
            percent: max(0, min(100, pct)),
            isCharging: isCharging,
            bypassActive: onAC && !isCharging && abs(battMW) < 500,
            cycleCount: cycles,
            adapterWatts: adapterWatts,
            systemLoadWatts: max(0, Double(sysLoadMW) / 1000.0),
            systemPowerInWatts: max(0, Double(sysInMW) / 1000.0),
            batteryPowerWatts: Double(battMW) / 1000.0,
            voltageInV: max(0, Double(voltMV) / 1000.0),
            currentInA: max(0, Double(currMA) / 1000.0),
            maxCapacityMah: maxCapMah,
            designCapacityMah: designCapMah,
            valid: true
        )
    }

    /// Parses `ioreg -rw0 -c AppleSmartBattery` into real hardware power telemetry.
    public static func parseAppleSmartBattery(_ out: String) -> PowerInfo {
        guard !out.isEmpty else { return .empty }

        func topLevelValue(_ key: String) -> String? {
            let pattern = "\"\(key)\" = "
            for line in out.split(separator: "\n") {
                if let range = line.range(of: pattern) {
                    return line[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            return nil
        }

        func dictValue(dictKey: String, field: String) -> Int64? {
            guard let line = out.split(separator: "\n").first(where: { $0.contains("\"\(dictKey)\" = {") }) else {
                return nil
            }
            guard let r = line.range(of: "\"\(field)\"=") else { return nil }
            let rest = line[r.upperBound...]
            let digits = rest.prefix { $0.isNumber || $0 == "-" }
            if let s = Int64(digits) { return s }
            return parseSignedInt64(String(digits))
        }

        let onAC = topLevelValue("ExternalConnected") == "Yes"
        let isCharging = topLevelValue("IsCharging") == "Yes"
        let pct = Int(topLevelValue("CurrentCapacity") ?? "") ?? 100
        let cycles = Int(topLevelValue("CycleCount") ?? "") ?? 0
        let adapterWatts = Int(dictValue(dictKey: "AdapterDetails", field: "Watts") ?? 0)
        let maxCapMah = Int(dictValue(dictKey: "BatteryData", field: "AppleRawMaxCapacity") ?? 0)
        let designCapMah = Int(dictValue(dictKey: "BatteryData", field: "DesignCapacity") ?? 0)

        let sysLoadMW = dictValue(dictKey: "PowerTelemetryData", field: "SystemLoad") ?? 0
        let sysInMW = dictValue(dictKey: "PowerTelemetryData", field: "SystemPowerIn") ?? 0
        let battMW = dictValue(dictKey: "PowerTelemetryData", field: "BatteryPower") ?? 0
        let voltMV = dictValue(dictKey: "PowerTelemetryData", field: "SystemVoltageIn") ?? 0
        let currMA = dictValue(dictKey: "PowerTelemetryData", field: "SystemCurrentIn") ?? 0

        return PowerInfo(
            onAC: onAC,
            percent: max(0, min(100, pct)),
            isCharging: isCharging,
            bypassActive: onAC && !isCharging && abs(battMW) < 500,
            cycleCount: cycles,
            adapterWatts: adapterWatts,
            systemLoadWatts: max(0, Double(sysLoadMW) / 1000.0),
            systemPowerInWatts: max(0, Double(sysInMW) / 1000.0),
            batteryPowerWatts: Double(battMW) / 1000.0,
            voltageInV: max(0, Double(voltMV) / 1000.0),
            currentInA: max(0, Double(currMA) / 1000.0),
            maxCapacityMah: maxCapMah,
            designCapacityMah: designCapMah,
            valid: true
        )
    }

    /// Parses `~/.hermes/cron/jobs.json` using the real `schedule_display` field.
    public static func parseCronJobs(_ data: Data) -> [CronJobItem] {
        guard let raw = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let arr: [[String: Any]]
        if let list = raw as? [[String: Any]] { arr = list }
        else if let dict = raw as? [String: Any], let jobs = dict["jobs"] as? [[String: Any]] { arr = jobs }
        else { return [] }

        return arr.compactMap { j in
            guard let id = j["id"] as? String else { return nil }
            let name = (j["name"] as? String) ?? id
            let sched = (j["schedule_display"] as? String)
                ?? (j["schedule_human"] as? String)
                ?? (j["schedule"] as? String)
                ?? ""
            let enabled = (j["enabled"] as? Bool) ?? true
            let streak = (j["failure_streak"] as? Int) ?? 0
            let status = (j["last_status"] as? String) ?? ""
            let lastRun = (j["last_run_at"] as? String) ?? ""
            let nextRun = (j["next_run_at"] as? String) ?? ""
            return CronJobItem(
                id: id,
                name: name,
                scheduleDisplay: sched,
                enabled: enabled,
                failureStreak: streak,
                lastStatus: status,
                lastRunAt: lastRun,
                nextRunAt: nextRun
            )
        }
    }

    public static func parseActions(text: String, limit: Int) -> [ActionItem] {
        let lines = text.split(separator: "\n").suffix(limit).reversed()
        return lines.map { line in
            let s = String(line)
            if let end = s.firstIndex(of: "]") {
                let ts = String(s[s.index(after: s.startIndex)..<end].suffix(8))
                let rest = s[s.index(after: end)...].trimmingCharacters(in: .whitespaces)
                let parts = rest.components(separatedBy: " | ")
                return ActionItem(time: ts, title: parts.first ?? rest, detail: parts.dropFirst().joined(separator: " · "))
            }
            return ActionItem(time: "", title: s, detail: "")
        }
    }

    public static func parseMoves(text: String, limit: Int) -> [MoveItem] {
        let lines = text.split(separator: "\n").suffix(limit).reversed()
        return lines.compactMap { line in
            let parts = String(line).components(separatedBy: " -> ")
            guard parts.count == 2 else { return nil }
            let src = URL(fileURLWithPath: parts[0]).lastPathComponent
            let dstURL = URL(fileURLWithPath: parts[1])
            return MoveItem(
                fileName: src,
                folderName: dstURL.deletingLastPathComponent().lastPathComponent,
                folderPath: dstURL.deletingLastPathComponent().path
            )
        }
    }
}
