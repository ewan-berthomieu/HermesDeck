import HermesDeckCore
import SwiftUI

struct RunsView: View {
    @EnvironmentObject var theme: IOSThemeStore
    @ObservedObject var chatVM: ChatViewModel
    @ObservedObject var connection: ConnectionManager
    @ObservedObject var inbox: NotificationInboxManager
    var embedded: Bool = false
    var onOpenChat: () -> Void

    @State private var selectedSection = 0 // 0 = Alertes, 1 = Runs
    @State private var selectedCategory = "all"
    @State private var expandedIds: Set<Int> = []

    private let categories: [(id: String, label: String)] = [
        ("all", "Toutes"),
        ("briefing", "Briefing"),
        ("bourse", "Bourse"),
        ("mail", "Mails"),
        ("homelab", "Homelab"),
        ("security", "Sécurité"),
        ("wishlist", "Wishlist"),
    ]

    private var activeRunsCount: Int {
        chatVM.runs.filter { $0.status == "running" }.count
    }

    private var approvalsCount: Int {
        chatVM.pendingApproval != nil ? 1 : 0
    }

    private var filteredNotifications: [AgentNotificationDTO] {
        guard selectedCategory != "all" else { return inbox.notifications }
        return inbox.notifications.filter { $0.category == selectedCategory }
    }

    var body: some View {
        if embedded {
            runsBodyContent
                .task(id: connection.isPaired) {
                    if connection.isPaired {
                        await inbox.refresh(using: connection)
                    }
                }
        } else {
            NavigationStack {
                ZStack {
                    IOSAmbientBackdrop()
                    runsBodyContent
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
    }

    private var runsBodyContent: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                kpiTile("Non lues", count: inbox.unreadCount, color: theme.accent) {
                    selectedSection = 0
                    selectedCategory = "all"
                }
                kpiTile("En cours", count: activeRunsCount, color: theme.secondaryAccent) {
                    selectedSection = 1
                }
                kpiTile("Actions", count: approvalsCount, color: IOSTheme.statusWarn) {
                    selectedSection = approvalsCount > 0 ? 0 : 1
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)

            HStack(spacing: 8) {
                Picker("Section", selection: $selectedSection) {
                    Text(inbox.unreadCount > 0 ? "Alertes (\(inbox.unreadCount))" : "Alertes").tag(0)
                    Text("Exécutions (\(chatVM.runs.count))").tag(1)
                }
                .pickerStyle(.segmented)

                if embedded && selectedSection == 0 && inbox.unreadCount > 0 {
                    Button("Tout lire") {
                        inbox.markAllRead(using: connection)
                        IOSHaptics.light()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.accent)
                }
            }
            .padding(.horizontal, 16)

            if selectedSection == 0 {
                categoryStrip
                alertsContent
            } else {
                runsContent
            }
        }
    }

    private func kpiTile(_ title: String, count: Int, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: {
            withAnimation(.easeInOut(duration: 0.16)) { action() }
            IOSHaptics.light()
        }) {
            VStack(spacing: 2) {
                Text("\(count)")
                    .font(.headline.weight(.bold).monospacedDigit())
                    .foregroundStyle(color)
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .iosGlassCard(cornerRadius: 14)
        }
        .buttonStyle(.plain)
    }

    private var categoryStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(categories, id: \.id) { cat in
                    let active = selectedCategory == cat.id
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            selectedCategory = cat.id
                        }
                        IOSHaptics.light()
                    } label: {
                        Text(cat.label)
                            .font(.caption2.weight(active ? .bold : .medium))
                            .foregroundStyle(active ? .white : .secondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(
                                active ? theme.accentPreset.color : Color.primary.opacity(0.05),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Alertes

    private var alertsContent: some View {
        Group {
            if filteredNotifications.isEmpty && chatVM.pendingApproval == nil {
                ContentUnavailableView(
                    "Aucune alerte",
                    systemImage: "bell.badge",
                    description: Text("Tes notifications Mac arrivent ici en local, prêtes à répondre en 1 tap.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if let ap = chatVM.pendingApproval {
                            ApprovalBannerCard(approval: ap) { choice in
                                chatVM.respondApproval(ap, choice: choice)
                            }
                        }

                        ForEach(filteredNotifications) { notif in
                            notificationCard(notif)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
                .refreshable {
                    await connection.checkHealth()
                    await inbox.refresh(using: connection)
                }
            }
        }
    }

    private func notificationCard(_ notif: AgentNotificationDTO) -> some View {
        let style = categoryStyle(notif.category)
        let isExpanded = expandedIds.contains(notif.id)

        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: style.icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(style.color)
                    .frame(width: 34, height: 34)
                    .background(style.color.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if notif.isUnread {
                            Circle()
                                .fill(theme.accentPreset.color)
                                .frame(width: 7, height: 7)
                        }
                        Text(notif.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(isExpanded ? 4 : 1)
                    }
                    Text(notif.createdAt, style: .relative)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
            }

            Text(notif.message)
                .font(.caption)
                .foregroundStyle(.primary.opacity(0.85))
                .lineLimit(isExpanded ? nil : 2)
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if isExpanded { expandedIds.remove(notif.id) } else { expandedIds.insert(notif.id) }
                    }
                    inbox.markRead(notif, using: connection)
                }

            HStack(spacing: 7) {
                Button {
                    chatVM.openNotificationForReply(notif)
                    onOpenChat()
                } label: {
                    Label(notif.sessionId != nil ? "Ouvrir" : "Répondre", systemImage: notif.sessionId != nil ? "bubble.left.and.bubble.right" : "arrowshape.turn.up.left")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .iosGlassPill(tint: theme.accentPreset.color)

                Button {
                    chatVM.deepDiveNotification(notif)
                    onOpenChat()
                } label: {
                    Label("Approfondir", systemImage: "sparkles")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .iosGlassPill(tint: theme.secondaryAccent)

                Spacer()

                Button(role: .destructive) {
                    withAnimation(.easeOut(duration: 0.18)) {
                        inbox.archive(notif, using: connection)
                    }
                    IOSHaptics.light()
                } label: {
                    Image(systemName: "archivebox")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Archiver")
            }
        }
        .padding(12)
        .iosGlassCard(cornerRadius: 16)
        .opacity(notif.status == "read" ? 0.88 : 1.0)
    }

    // MARK: - Exécutions (humanisées)

    private var runsContent: some View {
        Group {
            if chatVM.runs.isEmpty && chatVM.pendingApproval == nil {
                ContentUnavailableView(
                    "Aucune exécution",
                    systemImage: "waveform.path.ecg",
                    description: Text("Tes échanges agentiques lancés depuis l'iPhone apparaîtront ici en temps réel.")
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        if let ap = chatVM.pendingApproval {
                            ApprovalBannerCard(approval: ap) { choice in
                                chatVM.respondApproval(ap, choice: choice)
                            }
                        }

                        ForEach(chatVM.runs) { run in
                            runCard(run)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
                .refreshable {
                    await connection.checkHealth()
                    await chatVM.loadSessions()
                }
            }
        }
    }

    private func runCard(_ run: HermesRunDTO) -> some View {
        let color: Color = {
            switch run.status {
            case "running": return theme.accentPreset.color
            case "waiting_approval": return IOSTheme.statusWarn
            case "completed": return IOSTheme.statusOK
            case "failed": return IOSTheme.statusError
            default: return .secondary
            }
        }()

        let stepLabel: String = {
            if run.lastEvent.hasPrefix("tool:") {
                let raw = String(run.lastEvent.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                return ToolHumanizer.describe(pattern: raw).title
            }
            if run.lastEvent == "run.started" { return "Démarrage" }
            if run.lastEvent == "completed" { return "Terminé avec succès" }
            if run.lastEvent == "cancelled" || run.lastEvent == "stopped" { return "Arrêté par l'utilisateur" }
            return Humanizer.runStatusLabel(run.status)
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: run.status == "running" ? "waveform.path.ecg" : (run.status == "completed" ? "checkmark.circle.fill" : (run.status == "failed" ? "xmark.circle.fill" : "clock.fill")))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(width: 32, height: 32)
                    .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(run.profile == "default" ? "Session principale" : "Profil \(run.profile)")
                        .font(.subheadline.weight(.semibold))
                    Text("\(stepLabel) · \(run.startedAt.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(Humanizer.runStatusLabel(run.status))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .iosGlassPill(tint: color)
            }

            HStack(spacing: 8) {
                Button {
                    chatVM.reconnectRun(runId: run.runId)
                    onOpenChat()
                } label: {
                    Label("Ouvrir", systemImage: "arrow.up.right")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .iosGlassPill(tint: theme.secondaryAccent)

                if run.status == "running" || run.status == "waiting_approval" {
                    Button(role: .destructive) {
                        chatVM.activeRunId = run.runId
                        chatVM.stopActiveRun()
                    } label: {
                        Label("Arrêter", systemImage: "stop.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(IOSTheme.statusError)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .iosGlassPill(tint: IOSTheme.statusError)
                }
                Spacer()
            }
        }
        .padding(12)
        .iosGlassCard(cornerRadius: 16)
    }

    private var connectionBadge: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(connection.isOnline ? IOSTheme.statusOK : IOSTheme.statusError)
                .frame(width: 7, height: 7)
            Text(connection.isOnline ? "En ligne" : "Hors ligne")
                .font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .iosGlassPill(tint: connection.isOnline ? IOSTheme.statusOK : IOSTheme.statusError)
    }

    private func categoryStyle(_ category: String) -> (icon: String, color: Color) {
        switch category {
        case "bourse": return ("chart.line.uptrend.xyaxis", theme.accent)
        case "mail": return ("envelope.badge", theme.secondaryAccent)
        case "homelab": return ("server.rack", IOSTheme.statusWarn)
        case "security": return ("shield.lefthalf.filled", IOSTheme.statusError)
        case "briefing": return ("sun.max.fill", theme.accent)
        case "wishlist": return ("tag.fill", theme.secondaryAccent)
        case "imessage": return ("message.fill", theme.accent)
        case "run": return ("waveform.path.ecg", theme.accent)
        default: return ("bell.fill", theme.secondaryAccent)
        }
    }
}
