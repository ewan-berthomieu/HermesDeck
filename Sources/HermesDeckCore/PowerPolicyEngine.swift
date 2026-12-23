import Foundation

public enum BatteryBand: String, Sendable {
    case ac, high, mid, low
}

public struct PowerDecision: Equatable, Sendable {
    public let gpuShare: Int
    public let band: BatteryBand
    public let shouldUnload: Bool
    public let shouldReload: Bool
}

public enum PowerPolicyEngine {
    public static func evaluate(
        policy: PowerPolicy,
        power: PowerInfo,
        previousBand: BatteryBand,
        isInteractiveActive: Bool,
        splashHealthy: Bool,
        splashUnloaded: Bool,
        autoUnloadedByPolicy: Bool
    ) -> PowerDecision {
        // Critical battery auto-unload / AC auto-reload
        if policy.mode == "auto" && policy.autoUnloadEnabled && power.valid {
            if !power.onAC && power.percent <= policy.autoUnloadThreshold && splashHealthy && !splashUnloaded {
                return PowerDecision(gpuShare: 50, band: .low, shouldUnload: true, shouldReload: false)
            }
            if power.onAC && autoUnloadedByPolicy && splashUnloaded {
                return PowerDecision(
                    gpuShare: clamp(policy.acGpuShare),
                    band: .ac,
                    shouldUnload: false,
                    shouldReload: true
                )
            }
        }

        switch policy.mode {
        case "eco":
            return PowerDecision(gpuShare: 50, band: power.onAC ? .ac : .low, shouldUnload: false, shouldReload: false)
        case "perf":
            return PowerDecision(gpuShare: clamp(policy.acGpuShare), band: power.onAC ? .ac : .high, shouldUnload: false, shouldReload: false)
        default:
            if power.onAC {
                return PowerDecision(gpuShare: clamp(policy.acGpuShare), band: .ac, shouldUnload: false, shouldReload: false)
            }
            let pct = power.valid ? power.percent : 100
            let h = max(0, policy.hysteresis)
            let highTh = policy.highBattThreshold
            let midTh = policy.midBattThreshold

            let band: BatteryBand
            if previousBand == .low && pct < midTh + h {
                band = .low
            } else if previousBand == .mid && pct < highTh + h && pct > midTh {
                band = .mid
            } else if pct > highTh {
                band = .high
            } else if pct > midTh {
                band = .mid
            } else {
                band = .low
            }

            var target: Int
            switch band {
            case .ac: target = policy.acGpuShare
            case .high: target = policy.highBattGpuShare
            case .mid: target = policy.midBattGpuShare
            case .low: target = policy.lowBattGpuShare
            }

            if policy.interactiveBoostEnabled && band != .low && isInteractiveActive {
                target = min(100, target + 15)
            }
            return PowerDecision(gpuShare: clamp(target), band: band, shouldUnload: false, shouldReload: false)
        }
    }

    public static func clamp(_ percent: Int) -> Int {
        max(50, min(100, percent))
    }
}
