import Darwin
import Foundation
import HermesDeckCore
import IOKit

struct CpuTicks: Sendable {
    let user: UInt64
    let system: UInt64
    let idle: UInt64
    let nice: UInt64
}

enum DeckTelemetry {
    /// Executes a command safely: drains stdout BEFORE waitUntilExit to prevent 64KB pipe deadlocks.
    static func runSync(_ path: String, args: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            try? pipe.fileHandleForReading.close()
            p.waitUntilExit()
            return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
        } catch {
            try? pipe.fileHandleForReading.close()
            try? pipe.fileHandleForWriting.close()
            return (-1, "")
        }
    }

    static func readCpuTicks() -> CpuTicks? {
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        var info = host_cpu_load_info_data_t()
        let result = withUnsafeMutablePointer(to: &info) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return CpuTicks(
            user: UInt64(info.cpu_ticks.0),
            system: UInt64(info.cpu_ticks.1),
            idle: UInt64(info.cpu_ticks.2),
            nice: UInt64(info.cpu_ticks.3)
        )
    }

    static func computeCpuPercent(prev: CpuTicks?, current: CpuTicks?) -> Double {
        guard let p = prev, let c = current else { return 0 }
        let dUser = c.user >= p.user ? c.user - p.user : 0
        let dSys = c.system >= p.system ? c.system - p.system : 0
        let dIdle = c.idle >= p.idle ? c.idle - p.idle : 0
        let dNice = c.nice >= p.nice ? c.nice - p.nice : 0
        let total = Double(dUser + dSys + dIdle + dNice)
        guard total > 0 else { return 0 }
        return min(100, max(0, Double(dUser + dSys + dNice) / total * 100.0))
    }

    static func readMemoryGB() -> (Double, Double) {
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        var stats = vm_statistics64_data_t()
        let result = withUnsafeMutablePointer(to: &stats) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, totalBytes / 1_073_741_824.0) }
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let usedPages = UInt64(stats.active_count) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        let usedGB = Double(usedPages) * Double(pageSize) / 1_073_741_824.0
        let totalGB = totalBytes / 1_073_741_824.0
        return (min(totalGB, usedGB), totalGB)
    }

    /// Reads GPU utilization & active memory directly via native IOKit (zero subprocess forks!).
    static func readGpuStats() -> (Double, Double) {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iter) == KERN_SUCCESS else {
            return (0, 0)
        }
        defer { IOObjectRelease(iter) }

        var svc = IOIteratorNext(iter)
        while svc != 0 {
            defer {
                IOObjectRelease(svc)
                svc = IOIteratorNext(iter)
            }
            var props: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = props?.takeRetainedValue() as? [String: Any],
                  let perf = dict["PerformanceStatistics"] as? [String: Any] else {
                continue
            }
            let util = (perf["Device Utilization %"] as? NSNumber)?.doubleValue ?? 0
            let memBytes = (perf["In use system memory"] as? NSNumber)?.doubleValue ?? 0
            return (min(100, max(0, util)), memBytes / 1_073_741_824.0)
        }
        return (0, 0)
    }

    /// Reads battery & wall power telemetry directly via native IOKit (zero subprocess forks!).
    static func readPowerInfo() -> PowerInfo {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard svc != 0 else { return .empty }
        defer { IOObjectRelease(svc) }

        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any] else {
            return .empty
        }
        return DeckParsers.parseAppleSmartBatteryDict(dict)
    }

    static func thermalInfo() -> (String, Bool) {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return ("Nominal", false)
        case .fair: return ("Tiède", false)
        case .serious: return ("Chaud", true)
        case .critical: return ("Critique", true)
        @unknown default: return ("Nominal", false)
        }
    }

    static func checkProcess(_ pattern: String) -> Bool {
        runSync("/usr/bin/pgrep", args: ["-f", pattern]).0 == 0
    }

    static func fileModDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    }

    static func detectSplashLaunchAgent(home: URL) -> String? {
        let dir = home.appendingPathComponent("Library/LaunchAgents")
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return nil }
        let match = files.first { $0.lowercased().contains("splash") && !$0.lowercased().contains("bridge") && $0.hasSuffix(".plist") }
        return match.map { String($0.dropLast(".plist".count)) }
    }
}
