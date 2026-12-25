import HermesDeckCore
import SwiftUI

struct RunsView: View {
    @ObservedObject var chatVM: ChatViewModel
    @ObservedObject var connection: ConnectionManager
    var onOpenChat: () -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                IOSAmbientBackdrop()

                if chatVM.runs.isEmpty && chatVM.pendingApproval == nil {
                    ContentUnavailableView(
                        "Aucun run récent",
                        systemImage: "waveform.path.ecg",
                        description: Text("Les exécutions agentiques lancées depuis l'iPhone apparaîtront ici avec leurs approbations et statut temps réel.")
                    )
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            if let ap = chatVM.pendingApproval {
                                ApprovalBannerCard(approval: ap) { choice in
                                    chatVM.respondApproval(ap, choice: choice)
                                }
                            }

                            ForEach(chatVM.runs) { run in
                                runRow(run)
                            }
                        }
                        .padding(16)
                    }
                    .refreshable {
                        await connection.checkHealth()
                        await chatVM.loadSessions()
                    }
                }
            }
            .navigationTitle("Runs & Approbations")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task {
                            await connection.checkHealth()
                            await chatVM.loadSessions()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    connectionBadge
                }
            }
        }
    }

    private func runRow(_ run: HermesRunDTO) -> some View {
        let color: Color = {
            switch run.status {
            case "running": return IOSTheme.accent
            case "waiting_approval": return IOSTheme.statusWarn
            case "completed": return IOSTheme.statusOK
            case "failed": return IOSTheme.statusError
            default: return .secondary
            }
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle().fill(color).frame(width: 9, height: 9)
                Text(run.runId.prefix(12))
                    .font(.subheadline.weight(.semibold).monospaced())
                Spacer()
                Text(run.status)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .iosGlassPill(tint: color)
            }

            HStack {
                Label(run.profile, systemImage: "person.crop.circle")
                Spacer()
                Text(run.startedAt, style: .time)
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if !run.lastEvent.isEmpty {
                Text(run.lastEvent)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 10) {
                Button {
                    chatVM.reconnectRun(runId: run.runId)
                    onOpenChat()
                } label: {
                    Label("Ouvrir le flux", systemImage: "arrow.triangle.branch")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
                .iosGlassPill(tint: IOSTheme.secondaryAccent)

                if run.status == "running" || run.status == "waiting_approval" {
                    Button(role: .destructive) {
                        chatVM.activeRunId = run.runId
                        chatVM.stopActiveRun()
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                    }
                    .iosGlassPill(tint: IOSTheme.statusError)
                }
            }
        }
        .padding(14)
        .iosGlassCard(cornerRadius: 16, tint: run.status == "waiting_approval" ? IOSTheme.statusWarn : nil)
    }

    private var connectionBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(connection.isOnline ? IOSTheme.statusOK : IOSTheme.statusWarn)
                .frame(width: 8, height: 8)
            Text(connection.isOnline ? (connection.latencyMs.map { "\($0) ms" } ?? "VPN") : "Hors ligne")
                .font(.caption2.monospaced())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .iosGlassPill(tint: connection.isOnline ? IOSTheme.statusOK : IOSTheme.statusWarn)
    }
}
