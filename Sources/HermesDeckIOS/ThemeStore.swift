import HermesDeckCore
import SwiftUI
import UIKit

enum IOSAccentPreset: String, CaseIterable, Identifiable, Sendable {
    case sage
    case system
    case graphite
    case amethyst
    case amber

    var id: String { rawValue }

    var label: String {
        switch self {
        case .sage: return "Sauge discret"
        case .system: return "Système iOS"
        case .graphite: return "Graphite"
        case .amethyst: return "Améthyste"
        case .amber: return "Ambre"
        }
    }

    var color: Color {
        switch self {
        case .sage:
            return Color(uiColor: UIColor { tc in
                tc.userInterfaceStyle == .dark
                    ? UIColor(red: 0.36, green: 0.68, blue: 0.58, alpha: 1.0)
                    : UIColor(red: 0.16, green: 0.48, blue: 0.39, alpha: 1.0)
            })
        case .system:
            return .blue
        case .graphite:
            return Color(uiColor: UIColor { tc in
                tc.userInterfaceStyle == .dark ? UIColor(white: 0.84, alpha: 1.0) : UIColor(white: 0.24, alpha: 1.0)
            })
        case .amethyst:
            return Color(uiColor: UIColor { tc in
                tc.userInterfaceStyle == .dark
                    ? UIColor(red: 0.66, green: 0.54, blue: 0.96, alpha: 1.0)
                    : UIColor(red: 0.44, green: 0.30, blue: 0.82, alpha: 1.0)
            })
        case .amber:
            return Color(uiColor: UIColor { tc in
                tc.userInterfaceStyle == .dark
                    ? UIColor(red: 0.93, green: 0.68, blue: 0.32, alpha: 1.0)
                    : UIColor(red: 0.72, green: 0.44, blue: 0.08, alpha: 1.0)
            })
        }
    }
}

@MainActor
final class IOSThemeStore: ObservableObject {
    @Published var appearanceMode: AppearanceMode {
        didSet { UserDefaults.standard.set(appearanceMode.rawValue, forKey: "ios_appearance_mode") }
    }
    @Published var glassStyle: GlassStyle {
        didSet {
            UserDefaults.standard.set(glassStyle.rawValue, forKey: "ios_glass_style")
            IOSTheme.currentGlassStyle = glassStyle
        }
    }
    @Published var accentPreset: IOSAccentPreset {
        didSet {
            UserDefaults.standard.set(accentPreset.rawValue, forKey: "ios_accent_preset")
            IOSTheme.currentAccent = accentPreset.color
        }
    }
    @Published var ambientBackdropEnabled: Bool {
        didSet {
            UserDefaults.standard.set(ambientBackdropEnabled, forKey: "ios_ambient_backdrop")
            IOSTheme.currentAmbientEnabled = ambientBackdropEnabled
        }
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

    init() {
        let appRaw = UserDefaults.standard.string(forKey: "ios_appearance_mode") ?? AppearanceMode.system.rawValue
        let glassRaw = UserDefaults.standard.string(forKey: "ios_glass_style") ?? GlassStyle.system.rawValue
        let accRaw = UserDefaults.standard.string(forKey: "ios_accent_preset") ?? IOSAccentPreset.sage.rawValue
        let ambient = UserDefaults.standard.object(forKey: "ios_ambient_backdrop") as? Bool ?? true

        let mode = AppearanceMode(rawValue: appRaw) ?? .system
        let gStyle = GlassStyle(rawValue: glassRaw) ?? .system
        let acc = IOSAccentPreset(rawValue: accRaw) ?? .sage

        self.appearanceMode = mode
        self.glassStyle = gStyle
        self.accentPreset = acc
        self.ambientBackdropEnabled = ambient

        self.voiceEngine = UserDefaults.standard.string(forKey: "ios_voice_engine") ?? "kokoro"
        let savedSpeed = UserDefaults.standard.double(forKey: "ios_voice_speed")
        self.voiceSpeed = savedSpeed >= 0.7 ? savedSpeed : 1.05
        self.voiceDirectMode = UserDefaults.standard.object(forKey: "ios_voice_direct_mode") as? Bool ?? true
        self.voiceContinuousLoop = UserDefaults.standard.object(forKey: "ios_voice_continuous_loop") as? Bool ?? true

        IOSTheme.currentAccent = acc.color
        IOSTheme.currentGlassStyle = gStyle
        IOSTheme.currentAmbientEnabled = ambient
    }

    var colorScheme: ColorScheme? {
        switch appearanceMode {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
