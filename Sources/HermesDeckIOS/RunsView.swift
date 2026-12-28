import HermesDeckCore
import SwiftUI

struct RunsView: View {
    @ObservedObject var chatVM: ChatViewModel
    @ObservedObject var connection: ConnectionManager
    @ObservedObject var inbox: NotificationInboxManager
    var onOpenChat: () -> Void

    @State private var selectedSection = 0 // 0 = Alertes, 1 = Runs
    @State private var expandedIds: Set<Int> = []

    var body: some View {
        NavigationStack {
            ZStack {
                IOSAmbientBackdrop()

                VStack(spacing: 10) {
                    Picker("Section", selection: $selectedSection) {
                        Text(inbox.unreadCount > 0 ? "Alertes (\(inbox.unreadCount))" : "Alertes").tag(0)
                        Text("Runs").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)

                    if selectedSection == 0 {
                        alertsContent
                    } else {
                        runsContent
                    }
                }
            }
            .navigationTitle("Activité")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Task {
                            await connection.checkHealth()
                            await inbox.refresh(using: connection)
                            await chatVM.loadSessions()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 8) {
                        if selectedSection == 0 && inbox.unreadCount > 0 {
                            Button("Tout lire") {
                                inbox.markAllRead(using: connection)
                                IOSHaptics.light()
                            }
                            .font(.caption.weight(.semibold))
                        }
                        connectionBadge
                    }
                }
            }
            .task(id: connection.isPaired) {
                if connection.isPaired {
                    await inbox.refresh(using: connection)
                }
            }
        }
    }

    // MARK: - Proactive Alerts Inbox

    private var alertsContent: some View {
        Group {
            if inbox.notifications.isEmpty && chatVM.pendingApproval == nil {
                ContentUnavailableView(
                    "Aucune alerte",
                    systemImage: "bell.badge",
                    description: Text("Tes alertes Mac (Briefing, Bourse, Mails, Homelab, CVE, Wishlist) arriveront ici en local, prêtes à répondre en 1 tap.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        if let ap = chatVM.pendingApproval {
                            ApprovalBannerCard(approval: ap) { choice in
                                chatVM.respondApproval(ap, choice: choice)
                            }
                        }

                        ForEach(inbox.notifications) { notif in
                            notificationCard(notif)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                }
                .refreshable {
                    await connection.checkHealth()
                    await inbox.refresh(using: connection)
                }
            }
        }
    }

    private func notificationCard(_ notif: AgentNotificationDTO) -> some View {
        let style = Self.categoryStyle(notif.category)
        let isExpanded = expandedIds.contains(notif.id)

        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: style.icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(style.color)
                    .frame(width: 30, height: 30)
                    .background(style.color.opacity(0.16), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if notif.isUnread {
                            Circle()
                                .fill(IOSTheme.accent)
                                .frame(width: 7, height: 7)
                        }
                        Text(notif.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(isExpanded ? 4 : 2)
                    }
                    HStack(spacing: 6) {
                        if !notif.subtitle.isEmpty {
                            Text(notif.subtitle)
                                .lineLimit(1)
                            Text("·")
                        }
                        Text(notif.createdAt, style: .relative)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
            }

            Text(notif.message)
                .font(.subheadline)
                .foregroundStyle(.primary.opacity(0.92))
                .lineLimit(isExpanded ? nil : 4)
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        if isExpanded {
                            expandedIds.remove(notif.id)
                        } else {
                            expandedIds.insert(notif.id)
                        }
                    }
                    inbox.markRead(notif, using: connection)
                }

            HStack(spacing: 8) {
                Button {
                    chatVM.openNotificationForReply(notif)
                    onOpenChat()
                } label: {
                    Label(
                        notif.sessionId != nil ? "Ouvrir le fil" : "Répondre",
                        systemImage: notif.sessionId != nil ? "bubble.left.and.bubble.right" : "arrowshape.turn.up.left"
                    )
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .iosGlassPill(tint: IOSTheme.accent)

                Button {
                    chatVM.deepDiveNotification(notif)
                    onOpenChat()
                } label: {
                    Label("Approfondir", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .iosGlassPill(tint: IOSTheme.secondaryAccent)

                Spacer()

                Button(role: .destructive) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        inbox.archive(notif, using: connection)
                    }
                    IOSHaptics.light()
                } label: {
                    Image(systemName: "archivebox")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(7)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Archiver l'alerte")
            }
        }
        .padding(14)
        .iosGlassCard(cornerRadius: 18)
        .opacity(notif.status == "read" ? 0.88 : 1.0)
    }

    // MARK: - Runs History

    private var runsContent: some View {
        Group {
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
                Text(Humanizer.runStatusLabel(run.status))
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
        .iosGlassCard(cornerRadius: 18)
    }

    private var connectionBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(connection.isOnline ? IOSTheme.statusOK : IOSTheme.statusError)
                .frame(width: 7, height: 7)
            Text(connection.isOnline ? "Mac OK" : "Hors ligne")
                .font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .iosGlassPill(tint: connection.isOnline ? IOSTheme.statusOK : IOSTheme.statusError)
    }

    private static func categoryStyle(_ category: String) -> (icon: String, color: Color) {
        switch category {
        case "bourse": return ("chart.line.uptrend.xyaxis", IOSTheme.statusOK)
        case "mail": return ("envelope.badge", IOSTheme.secondaryAccent)
        case "homelab": return ("server.rack", IOSTheme.statusWarn)
        case "security": return ("shield.lefthalf.filled", IOSTheme.statusError)
        case "briefing": return ("sun.max.fill", .orange)
        case "wishlist": return ("tag.fill", .pink)
        case "imessage": return ("message.fill", .green)
        case "run": return ("waveform.path.ecg", IOSTheme.accent)
        default: return ("bell.fill", IOSTheme.accent)
        }
    }
}
