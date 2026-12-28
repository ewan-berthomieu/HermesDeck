import HermesDeckCore
import SwiftUI

// MARK: - Tab 1: Suivi (Activité · Sécurité · Routines)

struct ActivityHubView: View {
    @EnvironmentObject private var theme: IOSThemeStore
    @Binding var selectedSection: Int
    @ObservedObject var chatVM: ChatViewModel
    @ObservedObject var connection: ConnectionManager
    @ObservedObject var inbox: NotificationInboxManager
    @ObservedObject var phoneNode: PhoneNodeClient
    var onOpenChat: () -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                IOSAmbientBackdrop()

                VStack(spacing: 12) {
                    Picker("Suivi", selection: $selectedSection) {
                        Text(inbox.unreadCount > 0 ? "Activité (\(inbox.unreadCount))" : "Activité").tag(0)
                        Text("Sécurité").tag(1)
                        Text("Routines").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)

                    switch selectedSection {
                    case 0:
                        RunsView(chatVM: chatVM, connection: connection, inbox: inbox, embedded: true, onOpenChat: onOpenChat)
                    case 1:
                        SentinelSheet(connection: connection, embedded: true)
                    default:
                        BrainCronsView(connection: connection, phoneNode: phoneNode, initialSegment: 1, embeddedCronsOnly: true)
                    }
                }
            }
            .navigationTitle(selectedSection == 0 ? "Activité" : (selectedSection == 1 ? "Sécurité" : "Routines"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            await connection.checkHealth()
                            await inbox.refresh(using: connection)
                            await chatVM.loadSessions()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(theme.accent)
                    }
                    .accessibilityLabel("Actualiser")
                }
            }
        }
    }
}

// MARK: - Tab 2: Outils (Mac · Vie & Mémoire · Outils ponctuels · Réglages)

struct ToolsHubView: View {
    @EnvironmentObject private var theme: IOSThemeStore
    @ObservedObject var connection: ConnectionManager
    @ObservedObject var phoneNode: PhoneNodeClient
    @ObservedObject var voice: VoiceController
    var openLifeToken: Int = 0
    var openMacToken: Int = 0
    var onAskNova: (String) -> Void

    @State private var snapshot = DeckSnapshotDTO()
    @State private var brainStats = BrainStatsDTO()
    @State private var navigateToMac = false
    @State private var navigateToLife = false
    @State private var navigateToSettings = false

    @State private var showMediaStudio = false
    @State private var showLiveBrowser = false
    @State private var showArtifacts = false
    @State private var showPhoneNode = false

    var body: some View {
        NavigationStack {
            ZStack {
                IOSAmbientBackdrop()

                ScrollView {
                    VStack(spacing: 14) {
                        macStatusCard
                        lifeMemoryCard
                        toolsGridCard
                        quickStyleCard
                        settingsLinkCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
                .refreshable {
                    await refreshSummary()
                }
            }
            .navigationTitle("Outils")
            .navigationDestination(isPresented: $navigateToMac) {
                MacDeckView(connection: connection, phoneNode: phoneNode, embedded: true) { prompt in
                    navigateToMac = false
                    onAskNova(prompt)
                }
            }
            .navigationDestination(isPresented: $navigateToLife) {
                LifeMemoryHubView(connection: connection, phoneNode: phoneNode) { prompt in
                    navigateToLife = false
                    onAskNova(prompt)
                }
            }
            .navigationDestination(isPresented: $navigateToSettings) {
                SettingsView(connection: connection, phoneNode: phoneNode, voice: voice, embedded: true)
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
            .sheet(isPresented: $showPhoneNode) {
                PhoneNodeSheet(phoneNode: phoneNode, connection: connection)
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
        }
    }

    private var macStatusCard: some View {
        Button {
            navigateToMac = true
            IOSHaptics.light()
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(theme.accent)
                        .frame(width: 50, height: 50)
                    Image(systemName: "laptopcomputer")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(theme.onAccent)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(connection.isOnline ? (snapshot.thermalWarning ? "Actif · Chaud" : "Prêt · Calme") : "Hors ligne")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Circle()
                            .fill(connection.isOnline ? theme.accent : IOSTheme.statusWarn)
                            .frame(width: 7, height: 7)
                    }
                    Text(connection.isOnline
                         ? "\(snapshot.hostName.isEmpty ? "MacBook Pro" : snapshot.hostName) · CPU \(Int(snapshot.cpuPercent))% · \(String(format: "%.0f", snapshot.ramUsedGB))/\(String(format: "%.0f", snapshot.ramTotalGB)) Go"
                         : "Touche pour vérifier ou appairer ton Mac")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(theme.accent)
            }
            .padding(14)
            .iosGlassCard(cornerRadius: 22, tint: theme.accent)
        }
        .buttonStyle(.plain)
    }

    private var lifeMemoryCard: some View {
        Button {
            navigateToLife = true
            IOSHaptics.light()
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(theme.secondaryAccent.opacity(0.18))
                        .frame(width: 44, height: 44)
                    Image(systemName: "heart.text.square.fill")
                        .font(.title3)
                        .foregroundStyle(theme.secondaryAccent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Vie & Mémoire")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(brainStats.active > 0
                         ? "Santé · Budget · \(brainStats.active) souvenirs"
                         : "Santé · Budget · Souvenirs & Envies")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .iosGlassCard(cornerRadius: 20)
        }
        .buttonStyle(.plain)
    }

    private var toolsGridCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Outils ponctuels & capteurs")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                toolTile(
                    title: "Studio Photo",
                    sub: "Zéro historique",
                    icon: "wand.and.stars",
                    tint: theme.accent
                ) {
                    showMediaStudio = true
                }

                toolTile(
                    title: "Navigateur",
                    sub: "Session isolée",
                    icon: "globe",
                    tint: theme.secondaryAccent
                ) {
                    showLiveBrowser = true
                }

                toolTile(
                    title: "Fichiers",
                    sub: "PDF & QuickLook",
                    icon: "doc.richtext",
                    tint: theme.accent
                ) {
                    showArtifacts = true
                }

                toolTile(
                    title: "Capteurs",
                    sub: phoneNode.isConnected ? "\(phoneNode.capabilities.activeCapabilities.count) actifs" : "Hors ligne",
                    icon: "iphone.gen3.radiowaves.left.and.right",
                    tint: phoneNode.isConnected ? theme.accent : IOSTheme.statusWarn
                ) {
                    showPhoneNode = true
                }
            }
        }
    }

    private func toolTile(title: String, sub: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            action()
            IOSHaptics.light()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(sub)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .iosGlassCard(cornerRadius: 20)
        }
        .buttonStyle(.plain)
    }

    private var quickStyleCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Couleur rapide")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(theme.accentPreset.label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(theme.accent)
            }
            HStack(spacing: 10) {
                ForEach(IOSAccentPreset.allCases) { preset in
                    let selected = theme.accentPreset == preset
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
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
        .padding(14)
        .iosGlassCard(cornerRadius: 20)
    }

    private var settingsLinkCard: some View {
        Button {
            navigateToSettings = true
            IOSHaptics.light()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "slider.horizontal.3")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.accent)
                    .frame(width: 34, height: 34)
                    .background(theme.accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Réglages complets")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("Thème, verre, voix & connexion Mac")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .iosGlassCard(cornerRadius: 20)
        }
        .buttonStyle(.plain)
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

// MARK: - Combined Vie & Mémoire Hub (Coaching + Cerveau, zéro perte!)

struct LifeMemoryHubView: View {
    @EnvironmentObject private var theme: IOSThemeStore
    @ObservedObject var connection: ConnectionManager
    @ObservedObject var phoneNode: PhoneNodeClient
    var onAskNova: (String) -> Void

    @State private var section = 0 // 0 = Coaching & Vie, 1 = Mémoire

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
                        onAskNova(prompt)
                    }
                } else {
                    BrainCronsView(connection: connection, phoneNode: phoneNode, initialSegment: 0, embeddedBrainOnly: true)
                }
            }
        }
        .navigationTitle("Vie & Mémoire")
        .navigationBarTitleDisplayMode(.inline)
    }
}
