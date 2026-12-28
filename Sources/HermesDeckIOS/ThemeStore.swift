import HermesDeckCore
import SwiftUI
import UIKit

enum IOSAccentPreset: String, CaseIterable, Identifiable, Sendable {
    case iris
    case cobalt
    case terracotta
    case vermillion
    case amber
    case rose
    case silver

    var id: String { rawValue }

    var label: String {
        switch self {
        case .iris: return "Iris"
        case .cobalt: return "Cobalt"
        case .terracotta: return "Terracotta"
        case .vermillion: return "Vermillon"
        case .amber: return "Ambre"
        case .rose: return "Rose"
        case .silver: return "Argent"
        }
    }

    var color: Color {
        switch self {
        case .iris:
            return Color(uiColor: UIColor { tc in
                tc.userInterfaceStyle == .dark
                    ? UIColor(red: 0.486, green: 0.361, blue: 1.000, alpha: 1.0) // #7C5CFF
                    : UIColor(red: 0.384, green: 0.275, blue: 0.918, alpha: 1.0) // #6246EA
            })
        case .cobalt:
            return Color(uiColor: UIColor { tc in
                tc.userInterfaceStyle == .dark
                    ? UIColor(red: 0.231, green: 0.510, blue: 0.965, alpha: 1.0) // #3B82F6
                    : UIColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1.0) // #2563EB
            })
        case .terracotta:
            return Color(uiColor: UIColor { tc in
                tc.userInterfaceStyle == .dark
                    ? UIColor(red: 0.878, green: 0.478, blue: 0.333, alpha: 1.0) // #E07A55
                    : UIColor(red: 0.784, green: 0.353, blue: 0.196, alpha: 1.0) // #C85A32
            })
        case .vermillion:
            return Color(uiColor: UIColor { tc in
                tc.userInterfaceStyle == .dark
                    ? UIColor(red: 1.000, green: 0.353, blue: 0.322, alpha: 1.0) // #FF5A52
                    : UIColor(red: 0.863, green: 0.149, blue: 0.149, alpha: 1.0) // #DC2626
            })
        case .amber:
            return Color(uiColor: UIColor { tc in
                tc.userInterfaceStyle == .dark
                    ? UIColor(red: 0.933, green: 0.667, blue: 0.267, alpha: 1.0) // #EEAA44
                    : UIColor(red: 0.769, green: 0.490, blue: 0.094, alpha: 1.0) // #C47D18
            })
        case .rose:
            return Color(uiColor: UIColor { tc in
                tc.userInterfaceStyle == .dark
                    ? UIColor(red: 0.941, green: 0.384, blue: 0.659, alpha: 1.0) // #F062A8
                    : UIColor(red: 0.820, green: 0.220, blue: 0.522, alpha: 1.0) // #D13885
            })
        case .silver:
            return Color(uiColor: UIColor { tc in
                tc.userInterfaceStyle == .dark
                    ? UIColor(red: 0.784, green: 0.804, blue: 0.847, alpha: 1.0) // #C8CDD8
                    : UIColor(red: 0.247, green: 0.267, blue: 0.322, alpha: 1.0) // #3F4452
            })
        }
    }

    var secondaryColor: Color {
        switch self {
        case .iris:
            return Color(uiColor: UIColor { tc in
                tc.userInterfaceStyle == .dark
                    ? UIColor(red: 0.753, green: 0.518, blue: 0.988, alpha: 1.0) // #C084FC
                    : UIColor(red: 0.576, green: 0.200, blue: 0.918, alpha: 1.0) // #9333EA
            })
        case .cobalt:
            return Color(uiColor: UIColor { tc in
                tc.userInterfaceStyle == .dark
                    ? UIColor(red: 0.376, green: 0.647, blue: 0.980, alpha: 1.0) // #60A5FA
                    : UIColor(red: 0.008, green: 0.518, blue: 0.780, alpha: 1.0) // #0284C7
            })
        case .terracotta:
            return Color(uiColor: UIColor { tc in
                tc.userInterfaceStyle == .dark
                    ? UIColor(red: 0.941, green: 0.690, blue: 0.471, alpha: 1.0) // #F0B078
                    : UIColor(red: 0.706, green: 0.412, blue: 0.204, alpha: 1.0) // #B46934
            })
        case .vermillion:
            return Color(uiColor: UIColor { tc in
                tc.userInterfaceStyle == .dark
                    ? UIColor(red: 0.984, green: 0.443, blue: 0.522, alpha: 1.0) // #FB7185
                    : UIColor(red: 0.882, green: 0.114, blue: 0.282, alpha: 1.0) // #E11D48
            })
        case .amber:
            return Color(uiColor: UIColor { tc in
                tc.userInterfaceStyle == .dark
                    ? UIColor(red: 0.961, green: 0.769, blue: 0.412, alpha: 1.0) // #F5C469
                    : UIColor(red: 0.631, green: 0.384, blue: 0.027, alpha: 1.0) // #A16207
            })
        case .rose:
            return Color(uiColor: UIColor { tc in
                tc.userInterfaceStyle == .dark
                    ? UIColor(red: 0.753, green: 0.518, blue: 0.988, alpha: 1.0) // #C084FC
                    : UIColor(red: 0.576, green: 0.200, blue: 0.918, alpha: 1.0) // #9333EA
            })
        case .silver:
            return Color(uiColor: UIColor { tc in
                tc.userInterfaceStyle == .dark
                    ? UIColor(red: 0.580, green: 0.639, blue: 0.722, alpha: 1.0) // #94A3B8
                    : UIColor(red: 0.392, green: 0.455, blue: 0.545, alpha: 1.0) // #64748B
            })
        }
    }

    /// Readable foreground color on top of a solid `accent` button fill.
    var onAccent: Color {
        self == .silver ? Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.08, alpha: 1.0) : .white }) : .white
    }

    static func migrated(from raw: String?) -> IOSAccentPreset {
        guard let raw else { return .iris }
        if let direct = IOSAccentPreset(rawValue: raw) { return direct }
        switch raw {
        case "sage": return .cobalt
        case "system": return .cobalt
        case "amethyst": return .iris
        case "graphite": return .silver
        default: return .cobalt
        }
    }
}

@MainActor
final class IOSThemeStore: ObservableObject {
    @Published var appearanceMode: AppearanceMode {
        didSet { UserDefaults.standard.set(appearanceMode.rawValue, forKey: "ios_appearance_mode") }
    }
    @Published var glassStyle: GlassStyle {
        didSet { UserDefaults.standard.set(glassStyle.rawValue, forKey: "ios_glass_style") }
    }
    @Published var accentPreset: IOSAccentPreset {
        didSet { UserDefaults.standard.set(accentPreset.rawValue, forKey: "ios_accent_preset") }
    }
    @Published var ambientBackdropEnabled: Bool {
        didSet { UserDefaults.standard.set(ambientBackdropEnabled, forKey: "ios_ambient_backdrop") }
    }

    // Voice Live preferences
    @Published var voiceEngine: String { // "kokoro" | "qwen3-tts" | "device"
        didSet { UserDefaults.standard.set(voiceEngine, forKey: "ios_voice_engine") }
    }
    @Published var voiceSpeed: Double {
        didSet { UserDefaults.standard.set(voiceSpeed, forKey: "ios_voice_speed") }
    }
    @Published var voiceDirectMode: Bool {
        didSet { UserDefaults.standard.set(voiceDirectMode, forKey: "ios_voice_direct_mode") }
    }
    @Published var voiceContinuousLoop: Bool {
        didSet { UserDefaults.standard.set(voiceContinuousLoop, forKey: "ios_voice_continuous_loop") }
    }

    @Published var defaultReasoningEffort: String {
        didSet { UserDefaults.standard.set(defaultReasoningEffort, forKey: "ios_default_reasoning_effort") }
    }

    init() {
        let appRaw = UserDefaults.standard.string(forKey: "ios_appearance_mode") ?? AppearanceMode.system.rawValue
        let glassRaw = UserDefaults.standard.string(forKey: "ios_glass_style") ?? GlassStyle.system.rawValue
        let accRaw = UserDefaults.standard.string(forKey: "ios_accent_preset")
        let ambient = UserDefaults.standard.object(forKey: "ios_ambient_backdrop") as? Bool ?? false

        let migratedAccent = IOSAccentPreset.migrated(from: accRaw)
        if accRaw != migratedAccent.rawValue {
            UserDefaults.standard.set(migratedAccent.rawValue, forKey: "ios_accent_preset")
        }

        self.appearanceMode = AppearanceMode(rawValue: appRaw) ?? .system
        self.glassStyle = GlassStyle(rawValue: glassRaw) ?? .system
        self.accentPreset = migratedAccent
        self.ambientBackdropEnabled = ambient

        self.voiceEngine = UserDefaults.standard.string(forKey: "ios_voice_engine") ?? "kokoro"
        let savedSpeed = UserDefaults.standard.double(forKey: "ios_voice_speed")
        self.voiceSpeed = savedSpeed >= 0.7 ? savedSpeed : 1.05
        self.voiceDirectMode = UserDefaults.standard.object(forKey: "ios_voice_direct_mode") as? Bool ?? true
        self.voiceContinuousLoop = UserDefaults.standard.object(forKey: "ios_voice_continuous_loop") as? Bool ?? true
        let savedEffort = UserDefaults.standard.string(forKey: "ios_default_reasoning_effort") ?? "low"
        self.defaultReasoningEffort = ["low", "medium", "high", "xhigh"].contains(savedEffort) ? savedEffort : "low"
    }

    var accent: Color { accentPreset.color }
    var secondaryAccent: Color { accentPreset.secondaryColor }
    var onAccent: Color { accentPreset.onAccent }

    func canvasColor(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.047, green: 0.051, blue: 0.063) // #0C0D10 Charbon doux
            : Color(red: 0.969, green: 0.969, blue: 0.973) // #F7F7F8 Perle neutre
    }

    func cardColor(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.082, green: 0.090, blue: 0.110) // #15171C
            : Color.white
    }

    func softColor(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.118, green: 0.125, blue: 0.157) // #1E2028
            : Color(red: 0.933, green: 0.933, blue: 0.949) // #EEEEF2
    }

    func borderColor(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.06)
    }

    var colorScheme: ColorScheme? {
        switch appearanceMode {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
