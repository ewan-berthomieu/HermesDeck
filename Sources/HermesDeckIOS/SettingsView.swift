import HermesDeckCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var theme: IOSThemeStore
    @ObservedObject var connection: ConnectionManager
    @ObservedObject var phoneNode: PhoneNodeClient
    @ObservedObject var voice: VoiceController
    @ObservedObject var chatVM: ChatViewModel
    var embedded: Bool = false

    @State private var showPhoneNodeSheet = false

    private let efforts = ["low", "medium", "high", "xhigh"]

    var body: some View {
        if embedded {
            settingsList
                .navigationTitle("Réglages")
                .navigationBarTitleDisplayMode(.inline)
                .sheet(isPresented: $showPhoneNodeSheet) {
                    PhoneNodeSheet(phoneNode: phoneNode, connection: connection)
                        .environmentObject(theme)
                }
        } else {
            NavigationStack {
                settingsList
                    .navigationTitle("Réglages")
                    .sheet(isPresented: $showPhoneNodeSheet) {
                        PhoneNodeSheet(phoneNode: phoneNode, connection: connection)
                            .environmentObject(theme)
                    }
            }
        }
    }

    private var settingsList: some View {
        ZStack {
            IOSAmbientBackdrop()

            List {
                // Section 1 — Apparence
                Section("Apparence") {
                    Picker("Thème", selection: $theme.appearanceMode) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }

                    Picker("Surface", selection: $theme.glassStyle) {
                        Text("Standard").tag(GlassStyle.system)
                        Text("Solide").tag(GlassStyle.subtle)
                        Text("Verre clair").tag(GlassStyle.clear)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Couleur d'accent")
                            Spacer()
                            Text(theme.accentPreset.label)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 10) {
                            ForEach(IOSAccentPreset.allCases) { preset in
                                let selected = theme.accentPreset == preset
                                Button {
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        theme.accentPreset = preset
                                    }
                                    IOSHaptics.light()
                                } label: {
                                    ZStack {
                                        Circle()
                                            .fill(preset.color)
                                            .frame(width: 28, height: 28)
                                        if selected {
                                            Circle()
                                                .strokeBorder(.white, lineWidth: 2)
                                                .frame(width: 28, height: 28)
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(preset.onAccent)
                                        }
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(preset.label)
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    Toggle("Halo de fond discret", isOn: $theme.ambientBackdropEnabled)
                        .tint(theme.accent)
                }

                // Section 2 — Voix & Chat
                Section {
                    Picker("Moteur vocal", selection: $theme.voiceEngine) {
                        Text("Kokoro FR").tag("kokoro")
                        Text("Qwen3 FR").tag("qwen3-tts")
                        Text("iPhone").tag("device")
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Vitesse vocale")
                            Spacer()
                            Text(String(format: "%.2f×", theme.voiceSpeed))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $theme.voiceSpeed, in: 0.85...1.25, step: 0.05)
                            .tint(theme.accent)
                    }

                    Toggle("Mode vocal direct (~1,5 s)", isOn: $theme.voiceDirectMode)
                        .tint(theme.accent)
                    Toggle("Boucle mains-libres", isOn: $theme.voiceContinuousLoop)
                        .tint(theme.accent)
                    Toggle("Lire les réponses à voix haute", isOn: $voice.speakReplies)
                        .tint(theme.accent)

                    Picker("Effort de réflexion", selection: $theme.defaultReasoningEffort) {
                        ForEach(efforts, id: \.self) { eff in
                            Text(effortLabel(eff)).tag(eff)
                        }
                    }
                    .onChange(of: theme.defaultReasoningEffort) { _, val in
                        chatVM.reasoningEffort = val
                    }
                } header: {
                    Text("Voix & Chat")
                } footer: {
                    Text(voiceEngineHint)
                }

                // Section 3 — Connexion Mac
                Section("Connexion Mac") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(connection.hostName.isEmpty ? "MacBook Pro" : connection.hostName)
                                .font(.body.weight(.medium))
                            Text(connection.baseURL.isEmpty ? "Non appairé" : connection.baseURL)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        HStack(spacing: 5) {
                            Circle()
                                .fill(connection.isOnline ? IOSTheme.statusOK : IOSTheme.statusWarn)
                                .frame(width: 7, height: 7)
                            Text(connection.isOnline ? (connection.latencyMs.map { "\($0) ms" } ?? "En ligne") : "Hors ligne")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    Picker("Profil actif", selection: Binding(
                        get: { connection.activeProfile },
                        set: { connection.setProfile($0) }
                    )) {
                        ForEach(connection.availableProfiles, id: \.self) { prof in
                            Text(prof == "default" ? "Principal" : prof).tag(prof)
                        }
                    }

                    Button {
                        connection.showPairingSheet = true
                    } label: {
                        Label("Appairer via QR code", systemImage: "qrcode")
                    }

                    Button(role: .destructive) {
                        connection.disconnect()
                    } label: {
                        Label("Déconnecter ce Mac", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                }

                // Section 4 — Accès iPhone
                Section("Accès iPhone") {
                    Button {
                        showPhoneNodeSheet = true
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Permissions & Bouton Action")
                                    .foregroundStyle(.primary)
                                Text(phoneNode.isConnected
                                     ? "\(phoneNode.capabilities.activeCapabilities.count) accès actifs"
                                     : "Calendrier, rappels, contacts, GPS & pas")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                }

                Section {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text("MOX 2.4.0")
                            .foregroundStyle(.secondary)
                            .font(.subheadline.monospacedDigit())
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
        }
    }

    private func effortLabel(_ effort: String) -> String {
        switch effort {
        case "low": return "Rapide (Low)"
        case "medium": return "Équilibré (Medium)"
        case "high": return "Approfondi (High)"
        case "xhigh": return "Maximum (XHigh)"
        default: return effort
        }
    }

    private var voiceEngineHint: String {
        switch theme.voiceEngine {
        case "qwen3-tts": return "Qwen3-TTS local (voix studio, ~400 ms/phrase)."
        case "device": return "Synthèse intégrée à l'iPhone (instantanée, hors-ligne)."
        default: return "Kokoro FR local (rapide, ~120 ms/phrase)."
        }
    }
}
