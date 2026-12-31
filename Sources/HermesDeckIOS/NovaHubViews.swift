import HermesDeckCore
import SwiftUI

// MARK: - Tab 2: Moi (liste native claire, zéro doublon)

struct MeHubView: View {
    @EnvironmentObject private var theme: IOSThemeStore
    @ObservedObject var connection: ConnectionManager
    @ObservedObject var phoneNode: PhoneNodeClient
    @ObservedObject var voice: VoiceController
    @ObservedObject var chatVM: ChatViewModel

    var openLifeToken: Int = 0
    var openMacToken: Int = 0
    var openSecurityToken: Int = 0
    var openRoutinesToken: Int = 0
    var onAskMox: (String) -> Void

    @State private var snapshot = DeckSnapshotDTO()
    @State private var brainStats = BrainStatsDTO()

    @State private var navigateToMac = false
    @State private var navigateToLife = false
    @State private var navigateToRoutines = false
    @State private var navigateToSecurity = false
    @State private var navigateToSettings = false

    @State private var showMediaStudio = false
    @State private var showLiveBrowser = false
    @State private var showArtifacts = false

    var body: some View {
        NavigationStack {
            ZStack {
                IOSAmbientBackdrop()

                List {
                    // Section 1 — Mon Mac
                    Section {
                        Button {
                            navigateToMac = true
                            IOSHaptics.light()
                        } label: {
                            HStack(spacing: 12) {
                                iconBadge("laptopcomputer", tint: connection.isOnline ? theme.accent : IOSTheme.statusWarn)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(snapshot.hostName.isEmpty ? "MacBook Pro" : snapshot.hostName)
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Text(macSubtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Circle()
                                    .fill(connection.isOnline ? IOSTheme.statusOK : IOSTheme.statusWarn)
                                    .frame(width: 8, height: 8)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    } header: {
                        Text("Mon Mac")
                    }

                    // Section 2 — Outils (un seul point d'entrée dans toute l'app)
                    Section {
                        rowButton("Studio Photo", sub: "Création & retouche locale", icon: "wand.and.stars", tint: theme.accent) {
                            showMediaStudio = true
                        }
                        rowButton("Navigateur", sub: "Session isolée", icon: "globe", tint: theme.secondaryAccent) {
                            showLiveBrowser = true
                        }
                        rowButton("Fichiers", sub: "Documents & aperçu rapide", icon: "doc.richtext", tint: theme.accent) {
                            showArtifacts = true
                        }
                        rowButton(
                            "Vie & Mémoire",
                            sub: brainStats.active > 0 ? "Santé, budget & \(brainStats.active) souvenirs" : "Santé, budget & souvenirs",
                            icon: "heart.text.square",
                            tint: IOSTheme.statusOK
                        ) {
                            navigateToLife = true
                        }
                    } header: {
                        Text("Outils")
                    }

                    // Section 3 — Automatisation & Réglages
                    Section {
                        rowButton("Routines", sub: "Tâches automatiques", icon: "clock.arrow.2.circlepath", tint: theme.secondaryAccent) {
                            navigateToRoutines = true
                        }
                        rowButton("Sécurité", sub: "Règles & journal d'audit", icon: "shield.checkered", tint: theme.accent) {
                            navigateToSecurity = true
                        }
                        rowButton("Réglages", sub: "Apparence, voix, profil & accès iPhone", icon: "slider.horizontal.3", tint: .secondary) {
                            navigateToSettings = true
                        }
                    } header: {
                        Text("Système")
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .refreshable {
                    await refreshSummary()
                }
            }
            .navigationTitle("Moi")
            .navigationDestination(isPresented: $navigateToMac) {
                MacDeckView(connection: connection, phoneNode: phoneNode, embedded: true) { prompt in
                    navigateToMac = false
                    onAskMox(prompt)
                }
            }
            .navigationDestination(isPresented: $navigateToLife) {
                LifeMemoryHubView(connection: connection, phoneNode: phoneNode) { prompt in
                    navigateToLife = false
                    onAskMox(prompt)
                }
            }
            .navigationDestination(isPresented: $navigateToRoutines) {
                BrainCronsView(connection: connection, phoneNode: phoneNode, initialSegment: 1, embeddedCronsOnly: true)
            }
            .navigationDestination(isPresented: $navigateToSecurity) {
                SentinelSheet(connection: connection, embedded: true)
            }
            .navigationDestination(isPresented: $navigateToSettings) {
                SettingsView(connection: connection, phoneNode: phoneNode, voice: voice, chatVM: chatVM, embedded: true)
            }
            .sheet(isPresented: $showMediaStudio) {
                MediaStudioSheet(connection: connection)
                    .environmentObject(theme)
            }
            .sheet(isPresented: $showLiveBrowser) {
                LiveBrowserSheet(connection: connection)
                    .environmentObject(theme)
            }
            .sheet(isPresented: $showArtifacts) {
                ArtifactsVaultSheet(connection: connection)
                    .environmentObject(theme)
            }
            .task(id: connection.isPaired) {
                await refreshSummary()
            }
            .onChange(of: openLifeToken) { _, _ in
                navigateToLife = true
            }
            .onChange(of: openMacToken) { _, _ in
                navigateToMac = true
            }
            .onChange(of: openSecurityToken) { _, _ in
                navigateToSecurity = true
            }
            .onChange(of: openRoutinesToken) { _, _ in
                navigateToRoutines = true
            }
        }
    }

    private var macSubtitle: String {
        guard connection.isOnline else {
            return "Hors ligne — toucher pour vérifier ou appairer"
        }
        let state = snapshot.thermalWarning ? "Chaud" : "Calme"
        let ram = String(format: "%.0f/%.0f Go RAM", snapshot.ramUsedGB, snapshot.ramTotalGB)
        return "En ligne · \(state) · CPU \(Int(snapshot.cpuPercent))% · \(ram)"
    }

    private func rowButton(_ title: String, sub: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            action()
            IOSHaptics.light()
        } label: {
            HStack(spacing: 12) {
                iconBadge(icon, tint: tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(.primary)
                    Text(sub)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func iconBadge(_ name: String, tint: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 30, height: 30)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func refreshSummary() async {
        guard connection.isPaired, let client = connection.client else { return }
        if let snap = try? await client.fetchSnapshot() {
            snapshot = snap
        }
        if let st = try? await client.fetchBrainStats() {
            brainStats = st
        }
    }
}

// MARK: - Vie & Mémoire (Coaching + Souvenirs)

struct LifeMemoryHubView: View {
    @EnvironmentObject private var theme: IOSThemeStore
    @ObservedObject var connection: ConnectionManager
    @ObservedObject var phoneNode: PhoneNodeClient
    var onAskMox: (String) -> Void

    @State private var section = 0 // 0 = Santé & Vie, 1 = Mémoire

    var body: some View {
        ZStack {
            IOSAmbientBackdrop()

            VStack(spacing: 10) {
                Picker("Vie & Mémoire", selection: $section) {
                    Text("Santé & Vie").tag(0)
                    Text("Mémoire").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 4)

                if section == 0 {
                    CoachingHubSheet(connection: connection, embedded: true) { prompt in
                        onAskMox(prompt)
                    }
                } else {
                    BrainCronsView(
                        connection: connection,
                        phoneNode: phoneNode,
                        initialSegment: 0,
                        embeddedBrainOnly: true,
                        onAskMox: { prompt in onAskMox(prompt) }
                    )
                }
            }
        }
        .navigationTitle("Vie & Mémoire")
        .navigationBarTitleDisplayMode(.inline)
    }
}
