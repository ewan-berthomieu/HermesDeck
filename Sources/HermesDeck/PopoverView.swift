import HermesDeckCore
import SwiftUI

struct PopoverView: View {
    @ObservedObject var store: DeckStore
    @ObservedObject var telemetry: TelemetryStore

    private var palette: DeckPalette { DeckPalette(accentStyle: store.config.accentStyle) }

    var statusColor: Color {
        if !store.gatewayRunning || !store.splashHealthy { return DeckTheme.statusWarn }
        if store.ecoForced { return .secondary }
        return DeckTheme.statusOK
    }

    var statusLabel: String {
        if !store.gatewayRunning { return "En pause" }
        if !store.splashHealthy { return "Hors ligne" }
        if store.ecoForced { return "Éco" }
        return "Actif"
    }

    var inferenceStateLabel: String {
        guard telemetry.splashInfOnline else { return "Hors ligne" }
        if let last = telemetry.lastInferenceActivity, Date().timeIntervalSince(last) < 6 {
            return "Inférence"
        }
        return "En veille"
    }

    var powerTitle: String {
        if !telemetry.powerInfo.valid { return telemetry.onACPower ? "Secteur" : "Batterie" }
        if telemetry.powerInfo.bypassActive { return "\(telemetry.powerInfo.percent)% · Bypass" }
        if telemetry.onACPower { return "\(telemetry.powerInfo.percent)% · Charge" }
        return "Batt. \(telemetry.powerInfo.percent)%"
    }

    var shortModel: String {
        let m = store.activeModelName
        return m.count > 26 ? String(m.prefix(25)) + "…" : m
    }

    private var backdropOpacity: Double {
        guard store.config.ambientBackdrop else { return 0 }
        if store.systemReduceTransparency || store.config.glassStyle == .subtle { return 0.96 }
        return store.config.glassStyle == .clear ? 0.56 : 0.86
    }

    var body: some View {
        ZStack {
            WindowGlassCanvas(style: store.config.glassStyle, reduceTransparency: store.systemReduceTransparency)
            if backdropOpacity > 0 {
                AmbientBackdrop(opacity: backdropOpacity)
            }

            VStack(spacing: 10) {
                // Header avec logo HermesDeck
                HStack(spacing: 10) {
                    AppLogoView(size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("HermesDeck")
                            .font(.system(size: 14.5, weight: .semibold))
                        Text("\(shortModel) · \(store.brainStats.active) mém.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    HStack(spacing: 5) {
                        Circle().fill(statusColor).frame(width: 6.5, height: 6.5)
                        Text(statusLabel)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .deckGlassPill(tint: statusColor)
                }

                // Inférence temps réel (multi-moteur) : live + moyenne + TTFT/ITL + sparkline
                GlassCard(padding: 11, radius: 13) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 6) {
                            Image(systemName: "waveform")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(DeckTheme.decodeColor)
                            Text("Inférence \(store.engineDisplayName)")
                                .font(.system(size: 11.5, weight: .semibold))
                            Spacer()
                            Text(inferenceStateLabel)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(telemetry.splashInfOnline ? DeckTheme.statusOK : DeckTheme.statusWarn)
                        }

                        // Ligne 1 : Temps réel (live)
                        HStack(spacing: 6) {
                            MiniMetricCell(
                                label: "Decode live",
                                value: telemetry.splashDecodeTokS.map { String(format: "%.0f t/s", $0) } ?? "—",
                                valueColor: telemetry.splashDecodeTokS != nil ? DeckTheme.decodeColor : nil
                            )
                            MiniMetricCell(
                                label: "Prefill live",
                                value: telemetry.splashPrefillTokS.map { String(format: "%.0f t/s", $0) } ?? "—",
                                valueColor: telemetry.splashPrefillTokS != nil ? DeckTheme.prefillColor : nil
                            )
                            MiniMetricCell(
                                label: "TTFT",
                                value: telemetry.splashTTFTMs.map { String(format: "%.0f ms", $0) } ?? "—"
                            )
                        }

                        // Ligne 2 : Moyennes + ITL
                        HStack(spacing: 6) {
                            MiniMetricCell(
                                label: "Decode moy.",
                                value: telemetry.splashDecodeAvgTokS.map { String(format: "%.0f t/s", $0) } ?? "—",
                                valueColor: DeckTheme.decodeColor
                            )
                            MiniMetricCell(
                                label: "Prefill moy.",
                                value: telemetry.splashPrefillAvgTokS.map { String(format: "%.0f t/s", $0) } ?? "—"
                            )
                            MiniMetricCell(
                                label: "ITL",
                                value: telemetry.splashITLMS.map { String(format: "%.1f ms", $0) } ?? "—"
                            )
                        }

                        DeckSparkline(
                            values: telemetry.decodeHistory,
                            color: DeckTheme.decodeColor,
                            maxValue: max(220, (telemetry.decodeHistory.max() ?? 160) * 1.15),
                            height: 28
                        )
                    }
                }

                // 3 Graphiques système live : CPU / GPU / RAM
                HStack(spacing: 7) {
                    CompactGraphTile(
                        title: "CPU",
                        value: String(format: "%.0f%%", telemetry.systemStats.cpuPercent),
                        subtitle: "Mac global",
                        icon: "cpu",
                        history: telemetry.cpuHistory,
                        color: DeckTheme.cpuColor
                    )
                    CompactGraphTile(
                        title: "GPU",
                        value: String(format: "%.0f%%", telemetry.systemStats.gpuPercent),
                        subtitle: store.engineSupportsGpuShare
                            ? String(format: "Plaf. %d%%", store.currentGpuShare)
                            : String(format: "%.1f Go VRAM", telemetry.systemStats.gpuMemGB),
                        icon: "sparkles.tv",
                        history: telemetry.gpuHistory,
                        color: DeckTheme.gpuColor
                    )
                    CompactGraphTile(
                        title: "RAM",
                        value: String(format: "%.0f Go", telemetry.systemStats.ramUsedGB),
                        subtitle: String(format: "%.0f%% / %.0f Go", telemetry.systemStats.ramPercent, telemetry.systemStats.ramTotalGB),
                        icon: "memorychip",
                        history: telemetry.ramHistory,
                        color: DeckTheme.ramColor
                    )
                }

                // Alimentation & capteurs réels + sparkline watts
                GlassCard(padding: 9, radius: 12) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1.5) {
                            HStack(spacing: 5) {
                                Image(systemName: telemetry.powerInfo.bypassActive ? "bolt.shield.fill" : (telemetry.onACPower ? "powerplug.fill" : "battery.75percent"))
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(telemetry.onACPower ? DeckTheme.statusOK : (telemetry.powerInfo.percent <= 25 ? DeckTheme.statusCritical : DeckTheme.statusWarn))
                                Text(powerTitle)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .lineLimit(1)
                            }
                            Text(String(format: "%.1f W · %@ · %d cyc. · %.1f Go VRAM", telemetry.powerInfo.systemLoadWatts, store.thermalLabel, telemetry.powerInfo.cycleCount, telemetry.systemStats.gpuMemGB))
                                .font(.system(size: 10))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        DeckSparkline(
                            values: telemetry.powerWattsHistory,
                            color: DeckTheme.powerColor,
                            maxValue: max(25, (telemetry.powerWattsHistory.max() ?? 15) * 1.3),
                            height: 22,
                            showGrid: false
                        )
                        .frame(width: 72)
                    }
                }

                // Canaux
                HStack(spacing: 7) {
                    StatusDotPill(label: "iMessage", ok: store.imsgState != "IMSG_NO_ACCESS" && store.imsgState != "—")
                    StatusDotPill(label: "WhatsApp", ok: store.waState != "—")
                    StatusDotPill(label: "Discord", ok: telemetry.onACPower || store.discordAllowedOnBattery)
                }

                // Plafond GPU Splash (ou résumé moteur si non-Splash)
                if store.engineSupportsGpuShare {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("Plafond GPU Splash")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("Limite autorisée : \(store.currentGpuShare)%")
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        DeckSegmentedControl(
                            options: [
                                DeckSegmentedOption("auto", "Auto"),
                                DeckSegmentedOption("eco", "Éco 50%"),
                                DeckSegmentedOption("perf", "Perf \(store.powerPolicy.acGpuShare)%"),
                            ],
                            selection: Binding(
                                get: { store.powerPolicy.mode },
                                set: { store.setPowerMode($0) }
                            ),
                            compact: true
                        )
                    }
                } else {
                    HStack {
                        Text("Moteur détecté")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(store.engineDisplayName) · \(store.maxContextLabel)")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 4)
                }

                // CTA principal plat moderne
                Button {
                    store.onOpenDashboard?(.overview)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "rectangle.grid.2x2")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("Ouvrir HermesDeck")
                    }
                }
                .buttonStyle(DeckGlassButtonStyle(variant: .primary, size: .large, fullWidth: true, tint: palette.accent))

                if let toast = store.toastMessage {
                    Text(toast)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                // Footer unifié
                HStack(spacing: 7) {
                    if store.engineSupportsUnload {
                        Button { store.toggleUnloadModel() } label: {
                            Label(store.splashUnloaded ? "Charger" : "Décharger", systemImage: store.splashUnloaded ? "arrow.down.circle" : "eject")
                        }
                        .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .compact))
                    }

                    Button { store.restartSplash() } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(DeckGlassButtonStyle(variant: .icon, size: .compact))
                    .help(store.detectedEngine == .splash ? "Redémarrer Splash" : "Reconnecter au moteur")

                    Spacer()

                    Button { store.openHermesApp() } label: {
                        Text("Hermes App")
                    }
                    .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .compact))

                    Button { NSApplication.shared.terminate(nil) } label: {
                        Image(systemName: "power")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(DeckGlassButtonStyle(variant: .icon, size: .compact))
                    .help("Quitter complètement HermesDeck (⌘Q)")
                }
            }
            .padding(14)
        }
        .frame(width: 412)
        .environment(\.deckGlassStyle, store.config.glassStyle)
        .environment(\.deckAccentStyle, store.config.accentStyle)
        .environment(\.deckReduceTransparency, store.systemReduceTransparency)
    }
}
