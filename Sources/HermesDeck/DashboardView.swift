import HermesDeckCore
import SwiftUI

struct DashboardView: View {
    @ObservedObject var store: DeckStore

    private var palette: DeckPalette { DeckPalette(accentStyle: store.config.accentStyle) }

    private var backdropOpacity: Double {
        guard store.config.ambientBackdrop else { return 0 }
        if store.systemReduceTransparency || store.config.glassStyle == .subtle { return 0.96 }
        return store.config.glassStyle == .clear ? 0.56 : 0.88
    }

    var body: some View {
        ZStack {
            WindowGlassCanvas(style: store.config.glassStyle, reduceTransparency: store.systemReduceTransparency)
                .ignoresSafeArea()
            if backdropOpacity > 0 {
                AmbientBackdrop(opacity: backdropOpacity)
                    .ignoresSafeArea()
            }

            HStack(spacing: 14) {
                // Sidebar Liquid Glass flottante (1 seul pass WindowServer = 120 fps!)
                SidebarGlassSurface(radius: 22) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 10) {
                            AppLogoView(size: 36)
                            VStack(alignment: .leading, spacing: 0) {
                                Text("HermesDeck")
                                    .font(.system(size: 13.5, weight: .semibold))
                                Text("Centre IA Mac")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.top, 6)
                        .padding(.bottom, 14)

                        ForEach(DeckTab.allCases) { tab in
                            SidebarTabButton(
                                tab: tab,
                                selected: store.selectedTab == tab,
                                palette: palette
                            ) {
                                store.selectedTab = tab
                            }
                        }

                        Spacer()

                        Divider().opacity(0.32).padding(.horizontal, 4)

                        SidebarStatusFooter(store: store, telemetry: store.telemetry)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 6)

                        Button {
                            NSApplication.shared.terminate(nil)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "power")
                                    .font(.system(size: 11, weight: .semibold))
                                Text("Quitter HermesDeck")
                                Spacer()
                            }
                        }
                        .buttonStyle(DeckGlassButtonStyle(variant: .subtle, size: .compact, fullWidth: true))
                        .help("Quitter complètement HermesDeck (⌘Q)")
                    }
                }
                .frame(width: 214)
                .frame(maxHeight: .infinity)

                // Detail Surface
                VStack(spacing: 0) {
                    HStack {
                        Text(store.selectedTab.rawValue)
                            .font(.system(size: 20, weight: .semibold))
                        Spacer()
                        if let toast = store.toastMessage {
                            Text(toast)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .deckGlassPill(tint: palette.accent)
                        }
                        Button {
                            store.refreshAll(force: true)
                            store.refreshTelemetry()
                        } label: {
                            Label("Actualiser", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(DeckGlassButtonStyle(variant: .secondary, size: .compact))
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 12)
                    .padding(.bottom, 14)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            switch store.selectedTab {
                            case .overview: OverviewTabView(store: store, telemetry: store.telemetry)
                            case .energy: EnergySensorsView(store: store, telemetry: store.telemetry)
                            case .brain: BrainTabView(store: store)
                            case .crons: CronsTabView(store: store)
                            case .settings: ActivitySettingsTabView(store: store)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 18)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.top, 34)
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
        .frame(minWidth: 940, minHeight: 620)
        .environment(\.deckGlassStyle, store.config.glassStyle)
        .environment(\.deckAccentStyle, store.config.accentStyle)
        .environment(\.deckReduceTransparency, store.systemReduceTransparency)
    }
}

private struct SidebarStatusFooter: View {
    @ObservedObject var store: DeckStore
    @ObservedObject var telemetry: TelemetryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle()
                    .fill(store.splashHealthy ? DeckTheme.statusOK : DeckTheme.statusWarn)
                    .frame(width: 6.5, height: 6.5)
                Text(store.splashHealthy ? "\(store.engineDisplayName) actif" : "\(store.engineDisplayName) arrêté")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            Text(telemetry.powerInfo.bypassActive
                 ? String(format: "%d%% · Bypass · %.1f W", telemetry.powerInfo.percent, telemetry.powerInfo.systemLoadWatts)
                 : String(format: "%d%% · %.1f W", telemetry.powerInfo.percent, telemetry.powerInfo.systemLoadWatts))
                .font(.system(size: 10.5))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            if store.engineSupportsGpuShare {
                Text("Plafond GPU : \(store.currentGpuShare)%")
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

private struct SidebarTabButton: View {
    let tab: DeckTab
    let selected: Bool
    let palette: DeckPalette
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let hoverFill = colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.045)

        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: tab.icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(selected ? palette.accent : .secondary)
                    .frame(width: 18)
                Text(tab.rawValue)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? .primary : (isHovering ? Color.primary.opacity(0.88) : .secondary))
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Group {
                    if selected {
                        shape.fill(palette.accentSoft)
                            .overlay(shape.strokeBorder(palette.accent.opacity(0.24), lineWidth: 0.65))
                    } else if isHovering {
                        shape.fill(hoverFill)
                    } else {
                        Color.clear
                    }
                }
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .contentShape(shape)
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .onHover { isHovering = $0 }
    }
}
