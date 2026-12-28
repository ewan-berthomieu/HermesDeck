import HermesDeckCore
import SwiftUI

struct MacDeckView: View {
    @EnvironmentObject private var theme: IOSThemeStore
    @ObservedObject var connection: ConnectionManager
    @ObservedObject var phoneNode: PhoneNodeClient
    var embedded: Bool = false
    var onAskHermes: ((String) -> Void)? = nil

    @State private var snapshot = DeckSnapshotDTO()
    @State private var cpuHistory: [Double] = []
    @State private var gpuHistory: [Double] = []
    @State private var ramHistory: [Double] = []
    @State private var decodeHistory: [Double] = []
    @State private var powerHistory: [Double] = []
    @State private var gpuSlider: Double = 100
    @State private var isDraggingSlider = false
    @State private var showPhoneNodeSheet = false
    @State private var showSentinelSheet = false
    @State private var showLiveBrowserSheet = false
    @State private var showCoachingSheet = false
    @State private var showArtifactsSheet = false
    @State private var showMediaSheet = false
    @State private var actionFeedback: String?
    @State private var errorMsg: String?

    var body: some View {
        if embedded {
            macDeckContent
                .navigationTitle("Mon Mac")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            connection.showPairingSheet = true
                        } label: {
                            Image(systemName: "qrcode")
                                .foregroundStyle(theme.accent)
                        }
                    }
                }
                .task(id: connection.isPaired) {
                    guard connection.isPaired else { return }
                    while !Task.isCancelled {
                        await fetchSnapshot()
                        try? await Task.sleep(for: .seconds(3))
                    }
                }
                .sheet(isPresented: $showPhoneNodeSheet) {
                    PhoneNodeSheet(phoneNode: phoneNode, connection: connection)
                        .environmentObject(theme)
                }
        } else {
            NavigationStack {
                macDeckContent
                    .navigationTitle("Mon Mac")
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                connection.showPairingSheet = true
                            } label: {
                                Image(systemName: "qrcode")
                                    .foregroundStyle(theme.accent)
                            }
                        }
                    }
                    .task(id: connection.isPaired) {
                        guard connection.isPaired else { return }
                        while !Task.isCancelled {
                            await fetchSnapshot()
                            try? await Task.sleep(for: .seconds(3))
                        }
                    }
                    .sheet(isPresented: $showPhoneNodeSheet) {
                        PhoneNodeSheet(phoneNode: phoneNode, connection: connection)
                            .environmentObject(theme)
                    }
            }
        }
    }

    private var macDeckContent: some View {
        ZStack {
            IOSAmbientBackdrop()

            ScrollView {
                VStack(spacing: 14) {
                    statusHeader

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        metricCard("CPU", value: "\(Int(snapshot.cpuPercent))%", sub: "Charge Mac", history: cpuHistory, color: theme.secondaryAccent, maxVal: 100)
                        metricCard("GPU", value: "\(Int(snapshot.gpuPercent))%", sub: String(format: "%.1f Go · Cap %d%%", snapshot.gpuMemGB, snapshot.gpuShare), history: gpuHistory, color: theme.accent, maxVal: 100)
                        metricCard("RAM unifiée", value: String(format: "%.1f Go", snapshot.ramUsedGB), sub: String(format: "/ %.0f Go", snapshot.ramTotalGB), history: ramHistory, color: theme.accent, maxVal: max(1, snapshot.ramTotalGB))
                        metricCard("Decode", value: decodeLabel, sub: snapshot.maxContextLabel, history: decodeHistory, color: theme.secondaryAccent, maxVal: max(150, (decodeHistory.max() ?? 100) * 1.15))
                    }

                    inferenceCard
                    powerCard
                    phoneNodeCard
                    controlsCard

                    if let actionFeedback {
                        Text(actionFeedback)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .iosGlassPill(tint: theme.accent)
                    }

                    if let errorMsg {
                        Text(errorMsg)
                            .font(.caption)
                            .foregroundStyle(IOSTheme.statusError)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .refreshable {
                await fetchSnapshot()
            }
        }
    }

    private var museLocalHubCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Suite Muse Locale", systemImage: "sparkles.rectangle.stack.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.accent)
                Spacer()
                Text("100 % local")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .iosGlassPill(tint: IOSTheme.statusOK)
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                hubTile("Sentinel", sub: "Règles & Audit", icon: "shield.checkered", color: theme.accent) {
                    showSentinelSheet = true
                }
                hubTile("Live Browser", sub: "Chromium isolé", icon: "globe", color: theme.secondaryAccent) {
                    showLiveBrowserSheet = true
                }
                hubTile("Coaching", sub: "Santé · Budget", icon: "heart.text.square", color: IOSTheme.statusOK) {
                    showCoachingSheet = true
                }
                hubTile("Artifacts", sub: "QuickLook & PDF", icon: "doc.richtext", color: theme.secondaryAccent) {
                    showArtifactsSheet = true
                }
            }
            hubTile("Studio Média", sub: "Génération d'images locale sur M5 Pro", icon: "wand.and.stars", color: theme.accent) {
                showMediaSheet = true
            }
        }
        .padding(14)
        .iosGlassCard()
    }

    private func hubTile(_ title: String, sub: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(width: 28, height: 28)
                    .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                    Text(sub).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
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
                    Text("Nœud iPhone (MCP) & Raccourcis")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(phoneNode.isConnected
                         ? "Connecté · \(phoneNode.capabilities.activeCapabilities.count) outils actifs · \(phoneNode.activityLog.count) appels"
                         : "Hors ligne — touchez pour configurer permissions & Bouton Action")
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
            .iosGlassCard(cornerRadius: 16, tint: phoneNode.isConnected ? IOSTheme.statusOK : nil)
        }
        .buttonStyle(.plain)
    }

    private var decodeLabel: String {
        if let live = snapshot.decodeTokS, live > 0 {
            return String(format: "%.0f t/s", live)
        }
        if let avg = snapshot.decodeAvgTokS, avg > 0 {
            return String(format: "%.0f t/s", avg)
        }
        return "—"
    }

    private var statusHeader: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(theme.accent)
                    .frame(width: 44, height: 44)
                Image(systemName: "laptopcomputer")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(theme.onAccent)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(connection.isOnline ? (snapshot.thermalWarning ? "Actif · Chaud" : "Prêt · Calme") : "Hors ligne")
                    .font(.headline)
                Text(snapshot.activeModel.isEmpty ? snapshot.activeEngine : snapshot.activeModel)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            HStack(spacing: 6) {
                Circle()
                    .fill(connection.isOnline ? theme.accent : IOSTheme.statusWarn)
                    .frame(width: 7, height: 7)
                Text(connection.isOnline ? (connection.latencyMs.map { "\($0) ms" } ?? "En ligne") : "Hors ligne")
                    .font(.caption2.weight(.semibold).monospacedDigit())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .iosGlassPill(tint: connection.isOnline ? theme.accent : IOSTheme.statusWarn)
        }
        .padding(14)
        .iosGlassCard(cornerRadius: 20, tint: theme.accent)
    }

    private func metricCard(_ title: String, value: String, sub: String, history: [Double], color: Color, maxVal: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title2.weight(.bold).monospacedDigit())
            Text(sub)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            IOSSparkline(values: history, color: color, maxValue: maxVal)
                .frame(height: 30)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .iosGlassCard(cornerRadius: 16)
    }

    private var inferenceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Moteur \(snapshot.activeEngine)", systemImage: "bolt.horizontal.circle")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(snapshot.splashHealthy ? "Actif" : (snapshot.splashUnloaded ? "Déchargé" : "Arrêté"))
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .iosGlassPill(tint: snapshot.splashHealthy ? IOSTheme.statusOK : IOSTheme.statusWarn)
            }

            HStack(spacing: 16) {
                miniStat("Prefill", snapshot.prefillTokS ?? snapshot.prefillAvgTokS, "t/s")
                miniStat("TTFT p50", snapshot.ttftMs, "ms")
                miniStat("ITL p50", snapshot.itlMs, "ms")
            }

            Divider().opacity(0.3)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Plafond GPU Splash")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text("\(Int(gpuSlider))%")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(theme.accent)
                }
                Slider(value: $gpuSlider, in: 50...100, step: 5) { editing in
                    isDraggingSlider = editing
                    if !editing {
                        let val = Int(gpuSlider)
                        Task { await applyGpuShare(val) }
                    }
                }
                .tint(theme.accent)
            }
        }
        .padding(14)
        .iosGlassCard()
    }

    private func miniStat(_ label: String, _ value: Double?, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value.map { $0 > 0 ? String(format: "%.0f %@", $0, unit) : "—" } ?? "—")
                .font(.subheadline.weight(.semibold).monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var powerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Énergie & Bypass", systemImage: snapshot.bypassActive ? "powerplug.fill" : "battery.75percent")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.secondaryAccent)
                Spacer()
                Text(snapshot.thermalLabel)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .iosGlassPill(tint: snapshot.thermalWarning ? IOSTheme.statusWarn : IOSTheme.statusOK)
            }

            HStack {
                Text(String(format: "%.1f W", snapshot.powerWatts))
                    .font(.title3.weight(.bold).monospacedDigit())
                Spacer()
                Text("\(snapshot.batteryPercent)% · \(snapshot.bypassActive ? "Bypass actif" : (snapshot.onAC ? "Secteur" : "Batterie"))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            IOSSparkline(values: powerHistory, color: theme.secondaryAccent)
                .frame(height: 26)
        }
        .padding(14)
        .iosGlassCard()
    }

    private var controlsCard: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                actionButton(
                    snapshot.splashUnloaded ? "Charger modèle" : "Décharger",
                    icon: "eject",
                    tint: theme.secondaryAccent
                ) {
                    await sendAction("/api/deck/splash/unload")
                }
                actionButton("Redémarrer Splash", icon: "arrow.clockwise", tint: theme.accent) {
                    await sendAction("/api/deck/splash/restart")
                }
            }
            HStack(spacing: 10) {
                actionButton(
                    snapshot.gatewayRunning ? "Pause Gateway" : "Démarrer Gateway",
                    icon: snapshot.gatewayRunning ? "pause.circle" : "play.circle",
                    tint: theme.accent
                ) {
                    await sendAction("/api/deck/gateway/toggle")
                }
                actionButton("Déconnecter", icon: "rectangle.portrait.and.arrow.right", tint: IOSTheme.statusError) {
                    connection.disconnect()
                }
            }
        }
    }

    private func actionButton(_ title: String, icon: String, tint: Color, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
        .iosGlassCard(cornerRadius: 14, tint: tint)
    }

    private func fetchSnapshot() async {
        guard let client = connection.client else { return }
        do {
            let s = try await client.fetchSnapshot()
            snapshot = s
            errorMsg = nil
            if !isDraggingSlider {
                gpuSlider = Double(s.gpuShare)
            }
            append(&cpuHistory, s.cpuPercent)
            append(&gpuHistory, s.gpuPercent)
            append(&ramHistory, s.ramUsedGB)
            append(&powerHistory, s.powerWatts)
            if let d = s.decodeTokS ?? s.decodeAvgTokS, d > 0 {
                append(&decodeHistory, d)
            }
        } catch {
            if !(error is CancellationError) && (error as? URLError)?.code != .cancelled && !Task.isCancelled {
                errorMsg = error.localizedDescription
            }
        }
    }

    private func applyGpuShare(_ percent: Int) async {
        guard let client = connection.client else { return }
        do {
            let res = try await client.setGpuShare(percent: percent)
            showFeedback(res.message)
            IOSHaptics.light()
        } catch {
            if !(error is CancellationError) && (error as? URLError)?.code != .cancelled && !Task.isCancelled {
                errorMsg = error.localizedDescription
            }
        }
    }

    private func sendAction(_ path: String) async {
        guard let client = connection.client else { return }
        do {
            let res = try await client.deckAction(path)
            showFeedback(res.message)
            IOSHaptics.success()
            try? await Task.sleep(for: .seconds(1))
            await fetchSnapshot()
        } catch {
            errorMsg = error.localizedDescription
            IOSHaptics.error()
        }
    }

    private func showFeedback(_ text: String) {
        actionFeedback = text
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            if actionFeedback == text { actionFeedback = nil }
        }
    }

    private func append(_ arr: inout [Double], _ val: Double, limit: Int = 28) {
        arr.append(val)
        if arr.count > limit { arr.removeFirst(arr.count - limit) }
    }
}
