import AppKit
import Combine
import CoreImage.CIFilterBuiltins
import HermesDeckCore
import SwiftUI

// MARK: - 1. Vue d'ensemble

struct OverviewTabView: View {
    @ObservedObject var store: DeckStore
    @ObservedObject var telemetry: TelemetryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                HeroMetricCard(
                    title: "CPU",
                    value: String(format: "%.0f%%", telemetry.systemStats.cpuPercent),
                    subtitle: "Charge globale Mac",
                    icon: "cpu",
                    history: telemetry.cpuHistory,
                    color: DeckTheme.cpuColor
                )
                HeroMetricCard(
                    title: "Utilisation GPU",
                    value: String(format: "%.0f%%", telemetry.systemStats.gpuPercent),
                    subtitle: store.engineSupportsGpuShare
                        ? String(format: "%.1f Go · Plafond %d%%", telemetry.systemStats.gpuMemGB, store.currentGpuShare)
                        : String(format: "%.1f Go VRAM active", telemetry.systemStats.gpuMemGB),
                    icon: "sparkles.tv",
                    history: telemetry.gpuHistory,
                    color: DeckTheme.gpuColor
                )
                HeroMetricCard(
                    title: "RAM unifiée",
                    value: String(format: "%.1f Go", telemetry.systemStats.ramUsedGB),
                    subtitle: String(format: "%.0f%% de %.0f Go", telemetry.systemStats.ramPercent, telemetry.systemStats.ramTotalGB),
                    icon: "memorychip",
                    history: telemetry.ramHistory,
                    color: DeckTheme.ramColor
                )
                HeroMetricCard(
                    title: "Decode",
                    value: (telemetry.splashDecodeTokS ?? telemetry.splashDecodeAvgTokS).map { String(format: "%.0f t/s", $0) } ?? "—",
                    subtitle: telemetry.splashInfOnline ? "Ctx \(store.maxContextLabel)" : "Hors ligne",
                    icon: "waveform",
                    history: telemetry.decodeHistory,
                    color: DeckTheme.decodeColor,
                    maxValue: max(220, (telemetry.decodeHistory.max() ?? 150) * 1.15)
                )
            }

            HStack(alignment: .top, spacing: 12) {
                GlassCard(padding: 15, radius: 14) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            SectionHeader(title: "Inférence \(store.engineDisplayName)", subtitle: store.activeModelName)
                            Spacer()
                            Text(store.engineSupportsGpuShare ? "Plafond GPU : \(store.currentGpuShare)%" : store.engineDisplayName)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .deckGlassPill()
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                            MiniMetricCell(
                                label: "Decode moy.",
                                value: telemetry.splashDecodeAvgTokS.map { String(format: "%.0f t/s", $0) } ?? "—",
                                valueColor: DeckTheme.decodeColor
                            )
                            MiniMetricCell(label: "Prefill moy.", value: telemetry.splashPrefillAvgTokS.map { String(format: "%.0f t/s", $0) } ?? "—")
                            MiniMetricCell(label: "Prefill live", value: telemetry.splashPrefillTokS.map { String(format: "%.0f t/s", $0) } ?? "—")
                            MiniMetricCell(label: "TTFT (p50)", value: telemetry.splashTTFTMs.map { String(format: "%.0f ms", $0) } ?? "—")
                            MiniMetricCell(label: "ITL (p50)", value: telemetry.splashITLMS.map { String(format: "%.1f ms", $0) } ?? "—")
                            MiniMetricCell(label: "Contexte", value: store.maxContextLabel)
                        }
                    }
                }

                GlassCard(padding: 15, radius: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: telemetry.powerInfo.bypassActive ? "bolt.shield.fill" : "battery.75percent")
                                .foregroundStyle(telemetry.onACPower ? DeckTheme.statusOK : DeckTheme.statusWarn)
                            Text("Puissance réelle")
                                .font(.system(size: 13.5, weight: .semibold))
                            Spacer()
                            Text(store.thermalLabel)
                                .font(.system(size: 11))
                                .foregroundStyle(store.thermalWarning ? DeckTheme.statusWarn : .secondary)
                        }
                        Text(String(format: "%.1f W", telemetry.powerInfo.systemLoadWatts))
                            .font(.system(size: 26, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text(telemetry.powerInfo.bypassActive
                             ? "Bypass actif · \(telemetry.powerInfo.percent)% · 0,0 W batterie"
                             : (telemetry.onACPower ? "Charge · \(telemetry.powerInfo.percent)%" : "Batterie · \(telemetry.powerInfo.percent)%"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        DeckSparkline(
                            values: telemetry.powerWattsHistory,
                            color: DeckTheme.powerColor,
                            maxValue: max(30, (telemetry.powerWattsHistory.max() ?? 15) * 1.3),
                            height: 32
                        )
                        HStack(spacing: 12) {
                            Text("\(telemetry.powerInfo.cycleCount) cycles").font(.system(size: 11)).foregroundStyle(.secondary)
                            Text("Santé \(telemetry.powerInfo.healthPercent)%").font(.system(size: 11)).foregroundStyle(.secondary)
                            Text("\(store.brainStats.active) mém.").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(width: 285)
            }

            GlassCard(padding: 11, radius: 13) {
                HStack(spacing: 8) {
                    Button { store.openHermesApp() } label: { Label("Hermes", systemImage: "macwindow") }
                        .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .regular))
                    if store.engineSupportsUnload {
                        Button { store.toggleUnloadModel() } label: { Label(store.splashUnloaded ? "Charger" : "Décharger", systemImage: store.splashUnloaded ? "arrow.down.circle" : "eject") }
                            .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .regular))
                    }
                    Button { store.restartSplash() } label: { Label(store.detectedEngine == .splash ? "Redémarrer" : "Reconnecter", systemImage: "arrow.clockwise") }
                        .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .regular))
                    Button { store.togglePauseGateway() } label: { Label(store.gatewayRunning ? "Pause GW" : "Start GW", systemImage: store.gatewayRunning ? "pause.circle" : "play.circle") }
                        .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .regular))
                    Spacer()
                    Button { store.runDoctorInTerminal() } label: { Label("Diagnostic", systemImage: "stethoscope") }
                        .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .regular))
                }
            }
        }
    }
}

// MARK: - 2. Énergie & Capteurs

struct EnergySensorsView: View {
    @ObservedObject var store: DeckStore
    @ObservedObject var telemetry: TelemetryStore
    @Environment(\.deckPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                sensorCard("Conso système", String(format: "%.2f W", telemetry.powerInfo.systemLoadWatts), "PowerTelemetry · SystemLoad", "gauge.medium", DeckTheme.powerColor)
                sensorCard("Entrée secteur", String(format: "%.2f W", telemetry.powerInfo.systemPowerInWatts), String(format: "%.1f V · %.2f A", telemetry.powerInfo.voltageInV, telemetry.powerInfo.currentInA), "powerplug.fill", DeckTheme.cpuColor)
                sensorCard("Flux batterie", String(format: "%.2f W", telemetry.powerInfo.batteryPowerWatts), telemetry.powerInfo.bypassActive ? "Bypass pur (0 charge)" : (telemetry.powerInfo.isCharging ? "En charge" : "Décharge"), "bolt.shield.fill", DeckTheme.statusOK)
                sensorCard(
                    "Charge GPU live",
                    String(format: "%.0f%%", telemetry.systemStats.gpuPercent),
                    store.engineSupportsGpuShare ? String(format: "Plafond Splash : %d%%", store.currentGpuShare) : "\(store.engineDisplayName) actif",
                    "sparkles.tv",
                    DeckTheme.gpuColor
                )
            }

            if store.engineSupportsGpuShare {
                GlassCard(padding: 15, radius: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            SectionHeader(
                                title: "Plafond GPU alloué à Splash",
                                subtitle: "Chargeur : \(telemetry.powerInfo.adapterWatts) W · Santé batt. \(telemetry.powerInfo.healthPercent)% (\(telemetry.powerInfo.maxCapacityMah)/\(telemetry.powerInfo.designCapacityMah) mAh · \(telemetry.powerInfo.cycleCount) cyc.)"
                            )
                            Spacer()
                            Text("Limite \(store.currentGpuShare)%")
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .deckGlassPill(tint: palette.accent)
                        }
                        DeckSegmentedControl(
                            options: [
                                DeckSegmentedOption("auto", "Auto (selon batterie)"),
                                DeckSegmentedOption("eco", "Éco forcé (50%)"),
                                DeckSegmentedOption("perf", "Perf / Manuel"),
                            ],
                            selection: Binding(
                                get: { store.powerPolicy.mode },
                                set: { store.setPowerMode($0) }
                            )
                        )

                        HStack(spacing: 12) {
                            Text("Plafond autorisé").font(.system(size: 12.5)).frame(width: 140, alignment: .leading)
                            Slider(value: Binding(
                                get: { Double(store.currentGpuShare) },
                                set: { store.setManualGpuShare(Int($0.rounded())) }
                            ), in: 50...100, step: 5)
                            .tint(palette.accent)
                            Text("\(store.currentGpuShare)%")
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
            } else {
                GlassCard(padding: 13, radius: 15, tintColor: DeckTheme.cpuColor) {
                    HStack(spacing: 10) {
                        Image(systemName: "info.circle.fill").foregroundStyle(DeckTheme.cpuColor)
                        Text("Le moteur \(store.engineDisplayName) n'expose pas /v1/gpu-share : le plafond GPU dynamique est réservé à Splash. Le déchargement automatique sur batterie reste actif pour Ollama et Splash.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            GlassCard(padding: 15, radius: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Règles automatiques sur batterie")
                            .font(.system(size: 13.5, weight: .semibold))
                        Spacer()
                        Button("Réinitialiser") { store.resetPowerPolicy() }
                            .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .compact))
                    }

                    policyRow("Secteur (AC)", value: $store.powerPolicy.acGpuShare, range: 50...100, suffix: "% plaf.")
                    policyRow("Batterie > \(store.powerPolicy.highBattThreshold)%", value: $store.powerPolicy.highBattGpuShare, range: 50...100, suffix: "% plaf.")
                    policyRow("Seuil batterie haute", value: $store.powerPolicy.highBattThreshold, range: 35...90, suffix: "%")
                    policyRow("Batterie \(store.powerPolicy.midBattThreshold)–\(store.powerPolicy.highBattThreshold)%", value: $store.powerPolicy.midBattGpuShare, range: 50...100, suffix: "% plaf.")
                    policyRow("Seuil batterie moyenne", value: $store.powerPolicy.midBattThreshold, range: 15...50, suffix: "%")
                    policyRow("Batterie ≤ \(store.powerPolicy.midBattThreshold)%", value: $store.powerPolicy.lowBattGpuShare, range: 50...100, suffix: "% plaf.")
                    policyRow("Hystérésis anti-yoyo", value: $store.powerPolicy.hysteresis, range: 0...15, suffix: "%")
                    Divider().opacity(0.32)
                    HStack(spacing: 22) {
                        Toggle("Boost interactif (+15%)", isOn: Binding(
                            get: { store.powerPolicy.interactiveBoostEnabled },
                            set: { store.powerPolicy.interactiveBoostEnabled = $0; store.savePowerPolicy(); store.applyPowerPolicyIfNeeded(force: true) }
                        ))
                        Toggle("Décharger si batt. ≤ \(store.powerPolicy.autoUnloadThreshold)%", isOn: Binding(
                            get: { store.powerPolicy.autoUnloadEnabled },
                            set: { store.powerPolicy.autoUnloadEnabled = $0; store.savePowerPolicy() }
                        ))
                        Toggle("Discord sur batterie", isOn: Binding(
                            get: { store.discordAllowedOnBattery },
                            set: { store.toggleDiscordBattery($0) }
                        ))
                    }
                    .font(.system(size: 12))
                    .toggleStyle(.checkbox)
                }
            }
        }
    }

    private func sensorCard(_ label: String, _ value: String, _ sub: String, _ icon: String, _ color: Color) -> some View {
        GlassCard(padding: 13, radius: 14) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: icon).font(.system(size: 11)).foregroundStyle(color)
                    Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                }
                Text(value)
                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                Text(sub)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func policyRow(_ label: String, value: Binding<Int>, range: ClosedRange<Int>, suffix: String) -> some View {
        HStack(spacing: 12) {
            Text(label).font(.system(size: 12)).frame(width: 195, alignment: .leading)
            Slider(value: Binding(
                get: { Double(value.wrappedValue) },
                set: {
                    value.wrappedValue = Int($0.rounded())
                    store.savePowerPolicy()
                    store.applyPowerPolicyIfNeeded()
                }
            ), in: Double(range.lowerBound)...Double(range.upperBound), step: range.lowerBound == 50 ? 5 : 1)
            .tint(palette.accent)
            Text("\(value.wrappedValue)\(suffix)")
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .frame(width: 78, alignment: .trailing)
        }
    }
}

// MARK: - 3. Cerveau (SQLite + FTS5 natif, ZERO troncature + MCP intégré)

struct BrainTabView: View {
    @ObservedObject var store: DeckStore
    @Environment(\.deckPalette) private var palette

    @State private var showAddForm = false
    @State private var newKind = "fact"
    @State private var newSubject = ""
    @State private var newContent = ""
    @State private var newTags = ""
    @State private var newImportance = 6
    @State private var expandedMemoryID: Int?

    private let allKinds = ["fact", "preference", "decision", "infra", "procedure", "error_fix"]

    var isSearching: Bool {
        !store.brainQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var displayedMemories: [MemoryItem] {
        if isSearching { return store.brainSearchResults }
        if store.brainKindFilter == "all" { return store.brainMemories }
        return store.brainMemories.filter { $0.kind == store.brainKindFilter }
    }

    var sortedKinds: [(String, Int)] {
        store.brainStats.byKind.sorted { $0.value > $1.value }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Stats + Actions
            HStack(spacing: 10) {
                statPill("Actifs", "\(store.brainStats.active)", prominent: true)
                statPill("Archivés", "\(store.brainStats.archived)")
                statPill("Liens graphe", "\(store.brainStats.edges)")
                Spacer()
                if store.hasIngestScript {
                    Button { store.runConversationIngest() } label: {
                        Label(store.ingestRunning ? "Ingestion…" : "Ingérer", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .compact))
                    .disabled(store.ingestRunning)
                }
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { showAddForm.toggle() }
                } label: {
                    Label(showAddForm ? "Fermer" : "Souvenir", systemImage: showAddForm ? "xmark" : "plus")
                }
                .buttonStyle(DeckGlassButtonStyle(variant: .primary, size: .compact, tint: palette.accent))
            }

            // Intégration Hermes MCP native (--mcp-memory)
            GlassCard(padding: 12, radius: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "link.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(mcpOK ? DeckTheme.statusOK : palette.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(mcpTitle)
                            .font(.system(size: 12, weight: .semibold))
                        Text("Serveur MCP SQLite + FTS5 embarqué (`HermesDeck --mcp-memory`), zéro dépendance Python.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Copier YAML") { store.copyMCPSnippet() }
                        .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .compact))
                    if !mcpOK {
                        Button("Connecter à Hermes") { store.connectMCPToHermes() }
                            .buttonStyle(DeckGlassButtonStyle(variant: .primary, size: .compact, tint: palette.accent))
                    }
                }
            }

            // Formulaire d'ajout inline
            if showAddForm {
                GlassCard(padding: 14, radius: 14, tintColor: palette.accent) {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Nouveau souvenir")
                            .font(.system(size: 12.5, weight: .semibold))
                        DeckSegmentedControl(
                            options: allKinds.map { DeckSegmentedOption($0, $0) },
                            selection: $newKind,
                            compact: true
                        )
                        HStack(spacing: 8) {
                            TextField("Sujet / titre court", text: $newSubject)
                                .textFieldStyle(.roundedBorder)
                            TextField("Tags (virgules)", text: $newTags)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 210)
                        }
                        TextField("Contenu du souvenir…", text: $newContent, axis: .vertical)
                            .lineLimit(2...4)
                            .textFieldStyle(.roundedBorder)
                        HStack {
                            Text("Importance : \(newImportance)/10")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                            Slider(value: Binding(
                                get: { Double(newImportance) },
                                set: { newImportance = Int($0.rounded()) }
                            ), in: 1...10, step: 1)
                            .frame(width: 140)
                            .tint(palette.accent)
                            Spacer()
                            Button("Annuler") {
                                showAddForm = false
                            }
                            .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .compact))
                            Button("Enregistrer") {
                                store.addMemory(kind: newKind, subject: newSubject, content: newContent, tags: newTags, importance: newImportance)
                                newSubject = ""
                                newContent = ""
                                newTags = ""
                                showAddForm = false
                            }
                            .buttonStyle(DeckGlassButtonStyle(variant: .primary, size: .compact, tint: palette.accent))
                            .disabled(newContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }

            // Barre de recherche FTS5
            GlassCard(padding: 11, radius: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Rechercher en FTS5 dans les \(store.brainStats.active) souvenirs…", text: $store.brainQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                            .onSubmit { store.searchBrain() }
                            .onChange(of: store.brainQuery) { _, newValue in
                                if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    store.brainSearchResults = []
                                }
                            }
                        if !store.brainQuery.isEmpty {
                            Button {
                                store.brainQuery = ""
                                store.brainSearchResults = []
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.tertiary)
                                    .padding(4)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .contentShape(Circle())
                        }
                        Button("Chercher") { store.searchBrain() }
                            .buttonStyle(DeckGlassButtonStyle(variant: .primary, size: .compact, tint: palette.accent))
                            .disabled(store.brainSearching)
                    }
                    if !store.ingestOutput.isEmpty {
                        Text(store.ingestOutput).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    if isSearching {
                        Text("\(store.brainSearchResults.count) résultat(s) pour « \(store.brainQuery.trimmingCharacters(in: .whitespaces)) »")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            // Filtres par catégorie
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    filterChip("all", "Tous (\(store.brainStats.active))")
                    ForEach(sortedKinds, id: \.0) { kind, count in
                        filterChip(kind, "\(kind) (\(count))")
                    }
                }
                .padding(.vertical, 2)
            }

            // Liste complète (LazyVStack, zéro troncature !)
            GlassCard(padding: 13, radius: 15) {
                if displayedMemories.isEmpty {
                    Text(isSearching ? "Aucun souvenir trouvé pour cette recherche." : "Aucun souvenir dans cette catégorie.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(displayedMemories) { mem in
                            let expanded = expandedMemoryID == mem.id
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .top, spacing: 10) {
                                    Text(mem.kind)
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2.5)
                                        .deckGlassPill(tint: palette.accent)
                                        .foregroundStyle(.primary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(mem.subject.isEmpty ? "#\(mem.id)" : mem.subject)
                                            .font(.system(size: 12.5, weight: .semibold))
                                        Text(mem.content)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(expanded ? nil : 2)
                                            .textSelection(.enabled)
                                        if expanded && (!mem.tags.isEmpty || !mem.source.isEmpty) {
                                            HStack(spacing: 8) {
                                                if !mem.tags.isEmpty {
                                                    Text("Tags : \(mem.tags)")
                                                }
                                                Text("Imp. \(mem.importance)/10")
                                                if !mem.source.isEmpty {
                                                    Text("Source : \(mem.source)")
                                                }
                                            }
                                            .font(.system(size: 10))
                                            .foregroundStyle(.tertiary)
                                            .padding(.top, 2)
                                        }
                                    }
                                    Spacer()
                                    Button { store.forgetMemory(mem.id) } label: {
                                        Image(systemName: "trash").font(.system(size: 11))
                                    }
                                    .buttonStyle(DeckGlassButtonStyle(variant: .subtle, size: .compact))
                                    .help("Archiver ce souvenir")
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    withAnimation(.easeOut(duration: 0.14)) {
                                        expandedMemoryID = expanded ? nil : mem.id
                                    }
                                }
                                .padding(.vertical, 3)
                                Divider().opacity(0.22)
                            }
                        }
                    }
                }
            }
        }
    }

    private var mcpOK: Bool {
        if case .alreadyConfigured = store.mcpStatus { return true }
        return false
    }

    private var mcpTitle: String {
        switch store.mcpStatus {
        case .alreadyConfigured(let name):
            return "Mémoire connectée à Hermes (\(name))"
        case .notConfigured:
            return "Connecter la mémoire intégrée à Hermes"
        case .hermesConfigMissing:
            return "Fichier ~/.hermes/config.yaml absent — créez-le en 1 clic"
        }
    }

    private func statPill(_ label: String, _ value: String, prominent: Bool = false) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 11.5)).foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(prominent ? palette.accent : .primary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .deckGlassPill(tint: prominent ? palette.accent : nil)
    }

    private func filterChip(_ id: String, _ title: String) -> some View {
        FilterChipButton(
            title: title,
            active: store.brainKindFilter == id,
            palette: palette
        ) {
            store.brainKindFilter = id
            if isSearching { store.searchBrain() }
        }
    }
}

private struct FilterChipButton: View {
    let title: String
    let active: Bool
    let palette: DeckPalette
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = Capsule()
        let hoverTint: Color? = isHovering ? (colorScheme == .dark ? .white : .black) : nil
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? .primary : (isHovering ? Color.primary.opacity(0.9) : .secondary))
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .deckGlassPill(tint: active ? palette.accent : hoverTint)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .contentShape(shape)
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .onHover { isHovering = $0 }
    }
}

// MARK: - 4. Automatisations (Crons dédiés)

struct CronsTabView: View {
    @ObservedObject var store: DeckStore
    @Environment(\.deckPalette) private var palette

    var filteredCrons: [CronJobItem] {
        switch store.cronFilter {
        case "active": return store.cronJobs.filter(\.enabled)
        case "paused": return store.cronJobs.filter { !$0.enabled }
        case "error": return store.cronJobs.filter { $0.failureStreak > 0 }
        default: return store.cronJobs
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if store.ecoForced {
                GlassCard(padding: 11, radius: 13, tintColor: DeckTheme.statusWarn) {
                    HStack {
                        Image(systemName: "film.fill").foregroundStyle(DeckTheme.statusWarn)
                        Text("Mode Cinéma / Éco actif — tous les crons sont suspendus.")
                            .font(.system(size: 12.5, weight: .medium))
                        Spacer()
                        Button("Désactiver") { store.toggleEcoMode(false) }
                            .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .compact))
                    }
                }
            }

            HStack {
                DeckSegmentedControl(
                    options: [
                        DeckSegmentedOption("all", "Tous (\(store.cronJobs.count))"),
                        DeckSegmentedOption("active", "Actifs (\(store.cronJobs.filter(\.enabled).count))"),
                        DeckSegmentedOption("paused", "Pause (\(store.cronJobs.filter { !$0.enabled }.count))"),
                        DeckSegmentedOption("error", "Erreurs (\(store.cronJobs.filter { $0.failureStreak > 0 }.count))"),
                    ],
                    selection: $store.cronFilter,
                    compact: true
                )
                .frame(maxWidth: 460)
                Spacer()
                Toggle("Mode Cinéma / Éco", isOn: Binding(
                    get: { store.ecoForced },
                    set: { store.toggleEcoMode($0) }
                ))
                .font(.system(size: 12))
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            GlassCard(padding: 13, radius: 15) {
                VStack(alignment: .leading, spacing: 6) {
                    if filteredCrons.isEmpty {
                        Text("Aucune automatisation dans ce filtre.").font(.system(size: 12)).foregroundStyle(.secondary)
                    } else {
                        ForEach(filteredCrons) { job in
                            HStack(spacing: 10) {
                                Circle()
                                    .fill(job.enabled ? (job.failureStreak > 0 ? DeckTheme.statusWarn : DeckTheme.statusOK) : Color.secondary.opacity(0.35))
                                    .frame(width: 7, height: 7)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(job.name)
                                        .font(.system(size: 12.5, weight: .semibold))
                                    HStack(spacing: 8) {
                                        if !job.scheduleDisplay.isEmpty {
                                            Text(job.scheduleDisplay)
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                        }
                                        if job.failureStreak > 0 {
                                            Text("\(job.failureStreak) échec(s)")
                                                .font(.system(size: 10.5, weight: .medium))
                                                .foregroundStyle(DeckTheme.statusWarn)
                                        }
                                    }
                                }
                                Spacer()
                                Button("Lancer") { store.runCronNow(job) }
                                    .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .compact))
                                Toggle("", isOn: Binding(
                                    get: { job.enabled },
                                    set: { store.toggleCronEnabled(job, enabled: $0) }
                                ))
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .labelsHidden()
                                .tint(palette.accent)
                            }
                            .padding(.vertical, 3)
                            Divider().opacity(0.22)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 5. Activité & Réglages (Multi-moteur + Apparence Liquid Glass)

struct ActivitySettingsTabView: View {
    @ObservedObject var store: DeckStore
    @Environment(\.deckPalette) private var palette

    private var loginItemRequiresApproval: Bool {
        if case .requiresApproval = store.loginItemStatus { return true }
        return false
    }

    private var loginItemSubtitle: String {
        switch store.loginItemStatus {
        case .enabled(.loginItem, _):
            return "Actif via Ouverture de session macOS — HermesDeck démarre automatiquement dans la barre des menus."
        case .enabled(.launchAgent, let label):
            return "Actif via LaunchAgent utilisateur (\(label)) — HermesDeck démarre automatiquement à la session."
        case .requiresApproval:
            return "En attente d'autorisation dans Réglages Système → Général → Ouverture et extensions."
        case .disabled:
            return "Désactivé — lancez HermesDeck manuellement ou activez cette option pour démarrer avec macOS."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Démarrage & Session macOS
            GlassCard(padding: 15, radius: 16) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Lancer à l'ouverture de session")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(loginItemSubtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(loginItemRequiresApproval ? DeckTheme.statusWarn : .secondary)
                    }
                    Spacer()
                    Button("Réglages macOS") { store.openLoginItemsSettings() }
                        .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .compact))
                    Toggle("", isOn: Binding(
                        get: { store.launchAtLoginEnabled },
                        set: { store.setLaunchAtLogin($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .tint(palette.accent)
                }
            }

            // Apparence & Liquid Glass
            GlassCard(padding: 15, radius: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader(
                        title: "Apparence & Liquid Glass",
                        subtitle: store.systemReduceTransparency
                            ? "macOS « Réduire la transparence » est actif — mode opaque accessible appliqué automatiquement."
                            : "Synchronisé en direct avec les réglages système macOS (Apparence, Transparence et Accentuation)."
                    )

                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                        GridRow {
                            Text("Apparence").font(.system(size: 12.5)).foregroundStyle(.secondary)
                            DeckSegmentedControl(
                                options: AppearanceMode.allCases.map { DeckSegmentedOption($0, $0.label) },
                                selection: Binding(
                                    get: { store.config.appearanceMode },
                                    set: { store.config.appearanceMode = $0; store.updateAppearancePreferences() }
                                ),
                                compact: true
                            )
                        }

                        GridRow {
                            Text("Style de verre").font(.system(size: 12.5)).foregroundStyle(.secondary)
                            DeckSegmentedControl(
                                options: GlassStyle.allCases.map { DeckSegmentedOption($0, $0.label) },
                                selection: Binding(
                                    get: { store.config.glassStyle },
                                    set: { store.config.glassStyle = $0; store.updateAppearancePreferences() }
                                ),
                                compact: true
                            )
                        }

                        GridRow {
                            Text("Accentuation").font(.system(size: 12.5)).foregroundStyle(.secondary)
                            DeckSegmentedControl(
                                options: AccentStyle.allCases.map { DeckSegmentedOption($0, $0.label) },
                                selection: Binding(
                                    get: { store.config.accentStyle },
                                    set: { store.config.accentStyle = $0; store.updateAppearancePreferences() }
                                ),
                                compact: true
                            )
                        }
                    }

                    Divider().opacity(0.28)
                    Toggle("Fond atmosphérique doux (profondeur du verre)", isOn: Binding(
                        get: { store.config.ambientBackdrop },
                        set: { store.config.ambientBackdrop = $0; store.updateAppearancePreferences() }
                    ))
                    .font(.system(size: 12))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            }

            // Moteur d'inférence multi-moteur
            GlassCard(padding: 15, radius: 16) {
                VStack(alignment: .leading, spacing: 11) {
                    HStack {
                        SectionHeader(
                            title: "Moteur d'inférence",
                            subtitle: "Compatible Splash, Ollama, LM Studio, llama.cpp et serveurs OpenAI-compatibles."
                        )
                        Spacer()
                        Text("Détecté : \(store.engineDisplayName)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .deckGlassPill(tint: store.splashHealthy ? DeckTheme.statusOK : DeckTheme.statusWarn)
                    }

                    DeckSegmentedControl(
                        options: InferenceEngineKind.allCases.map { DeckSegmentedOption($0, $0.displayName) },
                        selection: Binding(
                            get: { store.config.inferenceEngine },
                            set: { store.selectInferenceEngine($0) }
                        ),
                        compact: true
                    )

                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        GridRow {
                            Text("URL serveur").font(.system(size: 12)).foregroundStyle(.secondary)
                            TextField(store.config.inferenceEngine.defaultURL, text: $store.config.splashURL).textFieldStyle(.roundedBorder)
                        }
                        GridRow {
                            Text("LaunchAgent").font(.system(size: 12)).foregroundStyle(.secondary)
                            TextField("auto-détecté (Splash)", text: $store.config.splashLaunchAgent).textFieldStyle(.roundedBorder)
                        }
                        GridRow {
                            Text("Hermes.app").font(.system(size: 12)).foregroundStyle(.secondary)
                            TextField("/Applications/Hermes.app", text: $store.config.hermesAppPath).textFieldStyle(.roundedBorder)
                        }
                        GridRow {
                            Text("WebApp (optionnel)").font(.system(size: 12)).foregroundStyle(.secondary)
                            TextField("http://127.0.0.1:...", text: $store.config.webAppURL).textFieldStyle(.roundedBorder)
                        }
                    }
                    HStack {
                        Spacer()
                        Button("Enregistrer") { store.saveConfig(); store.refreshAll() }
                            .buttonStyle(DeckGlassButtonStyle(variant: .primary, size: .compact, tint: palette.accent))
                    }
                }
            }

            // Compagnon iPhone (VPN)
            CompanionSettingsCard(store: store)

            HStack(alignment: .top, spacing: 12) {
                GlassCard(padding: 14, radius: 15) {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: "Activité récente")
                        if store.recentActions.isEmpty {
                            Text("Aucune entrée récente.").font(.system(size: 12)).foregroundStyle(.secondary)
                        } else {
                            ForEach(store.recentActions.prefix(8)) { item in
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(item.time) · \(item.title)")
                                        .font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                                    if !item.detail.isEmpty {
                                        Text(item.detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                            }
                        }
                    }
                }

                GlassCard(padding: 14, radius: 15) {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeader(title: "Outils rapides")
                        VStack(spacing: 6) {
                            Button { store.openLogs() } label: { Label("Journaux", systemImage: "doc.text.magnifyingglass").frame(maxWidth: .infinity, alignment: .leading) }
                            Button { store.openReviewDir() } label: { Label("À vérifier", systemImage: "folder").frame(maxWidth: .infinity, alignment: .leading) }
                            Button { store.restartGateway() } label: { Label("Redémarrer GW", systemImage: "arrow.clockwise").frame(maxWidth: .infinity, alignment: .leading) }
                            Button { store.runDoctorInTerminal() } label: { Label("Diagnostic", systemImage: "stethoscope").frame(maxWidth: .infinity, alignment: .leading) }
                        }
                        .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .regular, fullWidth: true))
                    }
                }
                .frame(width: 220)
            }
        }
    }
}

// MARK: - Companion iPhone (VPN) QR Pairing Card

private struct CompanionSettingsCard: View {
    @ObservedObject var store: DeckStore
    @Environment(\.deckPalette) private var palette
    @State private var remainingSeconds: Int = 0
    private let countdownTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        GlassCard(padding: 15, radius: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    SectionHeader(
                        title: "Compagnon iPhone (VPN / LAN)",
                        subtitle: "Pilotez Hermes, vos runs, le Mac Deck et le nœud MCP iPhone via WireGuard ou Wi-Fi local (jamais sur 0.0.0.0)."
                    )
                    Spacer()
                    Text(store.phoneNodeStatus.connected ? "Nœud iPhone actif" : "Nœud déconnecté")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .deckGlassPill(tint: store.phoneNodeStatus.connected ? DeckTheme.statusOK : DeckTheme.statusWarn)
                    Text(store.companionRunning ? (store.companionIsVPN ? "VPN + LAN" : "LAN / Local") : "Arrêté")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .deckGlassPill(tint: store.companionRunning ? DeckTheme.statusOK : DeckTheme.statusWarn)
                    Toggle("", isOn: Binding(
                        get: { store.config.companionEnabled },
                        set: { store.setCompanionEnabled($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Adresses d'écoute")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Text(store.companionAllURLs.isEmpty ? store.companionURL : store.companionAllURLs.joined(separator: "  ·  "))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .textSelection(.enabled)
                        if !store.companionBoundHosts.isEmpty {
                            Text("Interfaces : \(store.companionBoundHosts.joined(separator: ", ")) · port \(store.config.companionPort)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button {
                        store.copyCompanionURL()
                    } label: {
                        Label("Copier URL", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .compact))

                    Button {
                        store.generatePairingQR()
                        remainingSeconds = 300
                    } label: {
                        Label("Générer QR d'appairage", systemImage: "qrcode")
                    }
                    .buttonStyle(DeckGlassButtonStyle(variant: .primary, size: .compact, tint: palette.accent))

                    Button {
                        store.revokeCompanionToken()
                        remainingSeconds = 0
                    } label: {
                        Label("Révoquer", systemImage: "key.slash")
                    }
                    .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .compact, tint: DeckTheme.statusCritical))
                }

                if let payload = store.activePairingPayload, let img = store.cachedPairingQRImage {
                    Divider().opacity(0.28)
                    HStack(alignment: .center, spacing: 18) {
                        Image(nsImage: img)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 164, height: 164)
                            .padding(10)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Scannez depuis HermesDeck iOS")
                                .font(.system(size: 13, weight: .semibold))
                            Text("QR fixe valable \(max(0, remainingSeconds)) s (bascule auto Wi-Fi / WireGuard).")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Hôte : \(payload.hostName)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 8) {
                                Text("Code : \(payload.pairCode.prefix(8))…")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Button("Copier le code") {
                                    store.copyPairingCode()
                                }
                                .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .compact))
                            }
                        }
                        Spacer()
                    }
                }
            }
        }
        .onReceive(countdownTimer) { _ in
            guard let exp = store.pairingExpiresAt else {
                remainingSeconds = 0
                return
            }
            remainingSeconds = max(0, Int(ceil(exp.timeIntervalSinceNow)))
        }

        GlassCard(padding: 14, radius: 18) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "sparkles.rectangle.stack.fill")
                        .foregroundStyle(palette.accent)
                    Text("Suite Muse Locale v3.0")
                        .font(.system(size: 13.5, weight: .semibold))
                    Spacer()
                    Text("100 % local")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .deckGlassPill(tint: DeckTheme.statusOK)
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    museStatTile("Sentinel", value: "\(store.brainDB.listSentinelRules().count) règles", icon: "shield.checkered", color: palette.accent)
                    museStatTile("Audit", value: "\(store.brainDB.listSentinelAudit(limit: 100).count) logs", icon: "list.bullet.clipboard", color: DeckTheme.statusOK)
                    museStatTile("Artifacts", value: "\(CompanionServer.listArtifacts().count) fichiers", icon: "doc.richtext", color: DeckTheme.cpuColor)
                    museStatTile("Média", value: CompanionServer.detectMediaStatus().available ? "Prêt" : "Config", icon: "wand.and.stars", color: DeckTheme.powerColor)
                }
            }
        }
    }

    private func museStatTile(_ title: String, value: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(color)
                Text(title)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
