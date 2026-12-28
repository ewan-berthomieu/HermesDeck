import HermesDeckCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var theme: IOSThemeStore
    @ObservedObject var connection: ConnectionManager
    @ObservedObject var phoneNode: PhoneNodeClient
    @ObservedObject var voice: VoiceController
    var embedded: Bool = false

    @State private var showPhoneNodeSheet = false
    @State private var showMediaStudio = false

    var body: some View {
        if embedded {
            settingsContent
                .navigationTitle("Réglages")
                .navigationBarTitleDisplayMode(.inline)
                .sheet(isPresented: $showPhoneNodeSheet) {
                    PhoneNodeSheet(phoneNode: phoneNode, connection: connection)
                        .environmentObject(theme)
                }
                .sheet(isPresented: $showMediaStudio) {
                    MediaStudioSheet(connection: connection)
                        .environmentObject(theme)
                }
        } else {
            NavigationStack {
                settingsContent
                    .navigationTitle("Réglages")
                    .sheet(isPresented: $showPhoneNodeSheet) {
                        PhoneNodeSheet(phoneNode: phoneNode, connection: connection)
                            .environmentObject(theme)
                    }
                    .sheet(isPresented: $showMediaStudio) {
                        MediaStudioSheet(connection: connection)
                            .environmentObject(theme)
                    }
            }
        }
    }

    private var settingsContent: some View {
        ZStack {
            IOSAmbientBackdrop()

            ScrollView {
                VStack(spacing: 14) {
                    studioPhotoLauncherCard
                    livePreviewCard
                    appearanceCard
                    voiceCard
                    connectionCard
                    phoneNodeCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
        }
    }

    private var studioPhotoLauncherCard: some View {
        Button {
            showMediaStudio = true
            IOSHaptics.light()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "wand.and.stars")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(theme.onAccent)
                    .frame(width: 40, height: 40)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Studio Photo")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("Outil ponctuel · Zéro historique enregistré")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("Ouvrir")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.onAccent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(theme.accent, in: Capsule())
            }
            .padding(14)
            .iosGlassCard(cornerRadius: 20, tint: theme.accent)
        }
        .buttonStyle(.plain)
    }

    private var livePreviewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.headline)
                    .foregroundStyle(theme.onAccent)
                    .frame(width: 36, height: 36)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nova · Aperçu en direct")
                        .font(.subheadline.weight(.semibold))
                    Text("\(theme.appearanceMode.label) · \(theme.glassStyle.label) · \(theme.accentPreset.label)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text("v2.3")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .iosGlassPill(tint: theme.accent)
            }
            HStack(spacing: 8) {
                Text("Action principale")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.onAccent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(theme.accent, in: Capsule())
                Text("Badge verre")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .iosGlassPill(tint: theme.accent)
                Spacer()
            }
        }
        .padding(14)
        .iosGlassCard(cornerRadius: 20, tint: theme.accent)
    }

    private var appearanceCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Style & couleurs", systemImage: "paintbrush.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.accent)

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
                Text("Style de surface").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Picker("Style de verre", selection: $theme.glassStyle) {
                    Text("Auto").tag(GlassStyle.system)
                    Text("Dépoli").tag(GlassStyle.regular)
                    Text("Clair").tag(GlassStyle.clear)
                    Text("Renforcé").tag(GlassStyle.subtle)
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Accentuation (100 % synchronisée)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 10) {
                    ForEach(IOSAccentPreset.allCases) { preset in
                        let selected = theme.accentPreset == preset
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                theme.accentPreset = preset
                            }
                            IOSHaptics.light()
                        } label: {
                            VStack(spacing: 5) {
                                ZStack {
                                    Circle()
                                        .fill(preset.color)
                                        .frame(width: 32, height: 32)
                                    if selected {
                                        Circle()
                                            .strokeBorder(.white, lineWidth: 2.2)
                                            .frame(width: 32, height: 32)
                                        Image(systemName: "checkmark")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(preset.onAccent)
                                    }
                                }
                                Text(preset.label)
                                    .font(.caption2.weight(selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? .primary : .secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Toggle("Halo atmosphérique", isOn: $theme.ambientBackdropEnabled)
                .font(.subheadline)
                .tint(theme.accent)
        }
        .padding(14)
        .iosGlassCard()
    }

    private var voiceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Voix & Live", systemImage: "waveform.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.secondaryAccent)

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
                    Text("Vitesse").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.2f×", theme.voiceSpeed))
                        .font(.caption.monospacedDigit().weight(.semibold))
                }
                Slider(value: $theme.voiceSpeed, in: 0.85...1.25, step: 0.05)
                    .tint(theme.accent)
            }

            Toggle("Mode Direct rapide par défaut", isOn: $theme.voiceDirectMode)
                .font(.subheadline)
                .tint(theme.accent)

            Toggle("Boucle mains-libres continue", isOn: $theme.voiceContinuousLoop)
                .font(.subheadline)
                .tint(theme.accent)

            Toggle("Lire les réponses à voix haute", isOn: $voice.speakReplies)
                .font(.subheadline)
                .tint(theme.accent)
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
                        .fill(connection.isOnline ? theme.accent : IOSTheme.statusWarn)
                        .frame(width: 7, height: 7)
                    Text(connection.isOnline ? (connection.latencyMs.map { "\($0) ms" } ?? "En ligne") : "Hors ligne")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .iosGlassPill(tint: connection.isOnline ? theme.accent : IOSTheme.statusWarn)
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
                .tint(theme.accent)
            }

            HStack(spacing: 10) {
                Button {
                    connection.showPairingSheet = true
                } label: {
                    Label("QR / Appairer", systemImage: "qrcode")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .iosGlassCard(cornerRadius: 12, tint: theme.accent)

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
                    .foregroundStyle(phoneNode.isConnected ? theme.accent : IOSTheme.statusWarn)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Capteurs iPhone & Permissions")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(phoneNode.isConnected
                         ? "Connecté · \(phoneNode.capabilities.activeCapabilities.count) outils actifs"
                         : "Calendrier, Rappels, Contacts, GPS & Santé")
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
            .iosGlassCard(cornerRadius: 18)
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
