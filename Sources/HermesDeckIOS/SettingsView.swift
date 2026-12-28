import HermesDeckCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var theme: IOSThemeStore
    @ObservedObject var connection: ConnectionManager
    @ObservedObject var phoneNode: PhoneNodeClient
    @ObservedObject var voice: VoiceController

    @State private var showPhoneNodeSheet = false

    var body: some View {
        NavigationStack {
            ZStack {
                IOSAmbientBackdrop()

                ScrollView {
                    VStack(spacing: 14) {
                        livePreviewCard
                        appearanceCard
                        voiceCard
                        connectionCard
                        phoneNodeCard
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Réglages")
            .sheet(isPresented: $showPhoneNodeSheet) {
                PhoneNodeSheet(phoneNode: phoneNode, connection: connection)
            }
        }
    }

    private var livePreviewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(theme.accentPreset.color, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Aperçu en direct")
                        .font(.subheadline.weight(.semibold))
                    Text("\(theme.appearanceMode.label) · \(theme.glassStyle.label) · \(theme.accentPreset.label)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text("v2.2")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(theme.accentPreset.color)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .iosGlassPill(tint: theme.accentPreset.color)
            }
            HStack(spacing: 8) {
                Text("Bouton principal")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(theme.accentPreset.color, in: Capsule())
                Text("Pilule verre")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.accentPreset.color)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .iosGlassPill(tint: theme.accentPreset.color)
                Spacer()
            }
        }
        .padding(14)
        .iosGlassCard(cornerRadius: 20, tint: theme.accentPreset.color)
    }

    private var appearanceCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Apparence & Liquid Glass", systemImage: "paintbrush.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.accentPreset.color)

            VStack(alignment: .leading, spacing: 6) {
                Text("Thème").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Picker("Apparence", selection: $theme.appearanceMode) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Style de verre").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Picker("Style de verre", selection: $theme.glassStyle) {
                    Text("Auto").tag(GlassStyle.system)
                    Text("Dépoli").tag(GlassStyle.regular)
                    Text("Clair").tag(GlassStyle.clear)
                    Text("Renforcé").tag(GlassStyle.subtle)
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Accentuation").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    ForEach(IOSAccentPreset.allCases) { preset in
                        let selected = theme.accentPreset == preset
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                theme.accentPreset = preset
                            }
                            IOSHaptics.light()
                        } label: {
                            VStack(spacing: 4) {
                                ZStack {
                                    Circle()
                                        .fill(preset.color)
                                        .frame(width: 30, height: 30)
                                    if selected {
                                        Circle()
                                            .strokeBorder(.white, lineWidth: 2.2)
                                            .frame(width: 30, height: 30)
                                        Image(systemName: "checkmark")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                                Text(preset.label.components(separatedBy: " ").first ?? preset.label)
                                    .font(.caption2)
                                    .foregroundStyle(selected ? .primary : .secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Toggle("Fond atmosphérique doux", isOn: $theme.ambientBackdropEnabled)
                .font(.subheadline)
                .tint(theme.accentPreset.color)
        }
        .padding(14)
        .iosGlassCard()
    }

    private var voiceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Voix & Mode Live", systemImage: "waveform.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(IOSTheme.secondaryAccent)

            VStack(alignment: .leading, spacing: 6) {
                Text("Moteur vocal").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Picker("Moteur vocal", selection: $theme.voiceEngine) {
                    Text("Kokoro FR").tag("kokoro")
                    Text("Qwen3 FR").tag("qwen3-tts")
                    Text("iPhone").tag("device")
                }
                .pickerStyle(.segmented)
                Text(voiceEngineHint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Vitesse de parole").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.2f×", theme.voiceSpeed))
                        .font(.caption.monospacedDigit().weight(.semibold))
                }
                Slider(value: $theme.voiceSpeed, in: 0.85...1.25, step: 0.05)
                    .tint(theme.accentPreset.color)
            }

            Toggle("Mode Direct ultra-rapide par défaut", isOn: $theme.voiceDirectMode)
                .font(.subheadline)
                .tint(theme.accentPreset.color)

            Toggle("Boucle mains-libres continue", isOn: $theme.voiceContinuousLoop)
                .font(.subheadline)
                .tint(theme.accentPreset.color)

            Toggle("Lire les réponses du chat à voix haute", isOn: $voice.speakReplies)
                .font(.subheadline)
                .tint(theme.accentPreset.color)
        }
        .padding(14)
        .iosGlassCard()
    }

    private var connectionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Connexion Mac", systemImage: "laptopcomputer.and.iphone")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                HStack(spacing: 5) {
                    Circle()
                        .fill(connection.isOnline ? IOSTheme.statusOK : IOSTheme.statusWarn)
                        .frame(width: 7, height: 7)
                    Text(connection.isOnline ? (connection.latencyMs.map { "\($0) ms" } ?? "En ligne") : "Hors ligne")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .iosGlassPill(tint: connection.isOnline ? IOSTheme.statusOK : IOSTheme.statusWarn)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(connection.hostName.isEmpty ? "MacBook Pro" : connection.hostName)
                    .font(.subheadline.weight(.semibold))
                Text(connection.baseURL.isEmpty ? "Non appairé" : connection.baseURL)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack {
                Text("Profil actif").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Picker("Profil", selection: Binding(
                    get: { connection.activeProfile },
                    set: { connection.setProfile($0) }
                )) {
                    ForEach(connection.availableProfiles, id: \.self) { prof in
                        Text(prof == "default" ? "Principal" : prof).tag(prof)
                    }
                }
                .pickerStyle(.menu)
            }

            HStack(spacing: 10) {
                Button {
                    connection.showPairingSheet = true
                } label: {
                    Label("QR / Appairer", systemImage: "qrcode")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .iosGlassCard(cornerRadius: 12, tint: theme.accentPreset.color)

                Button(role: .destructive) {
                    connection.disconnect()
                } label: {
                    Label("Déconnecter", systemImage: "rectangle.portrait.and.arrow.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(IOSTheme.statusError)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .iosGlassCard(cornerRadius: 12, tint: IOSTheme.statusError)
            }
        }
        .padding(14)
        .iosGlassCard()
    }

    private var phoneNodeCard: some View {
        Button {
            showPhoneNodeSheet = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                    .font(.title3)
                    .foregroundStyle(phoneNode.isConnected ? IOSTheme.statusOK : IOSTheme.statusWarn)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nœud iPhone & Permissions")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(phoneNode.isConnected
                         ? "Connecté · \(phoneNode.capabilities.activeCapabilities.count) outils actifs"
                         : "Gérer Calendrier, Rappels, Contacts, GPS & Santé")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .iosGlassCard(cornerRadius: 16)
        }
        .buttonStyle(.plain)
    }

    private var voiceEngineHint: String {
        switch theme.voiceEngine {
        case "qwen3-tts": return "Voix studio très naturelle (~400 ms/phrase, MLX local)."
        case "device": return "Synthèse hors-ligne intégrée à l'iPhone (instantanée)."
        default: return "Voix neuronale française rapide (~120 ms/phrase, MLX local)."
        }
    }
}
