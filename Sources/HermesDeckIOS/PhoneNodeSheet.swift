import HermesDeckCore
import SwiftUI
import UIKit
import UserNotifications

struct PhoneNodeSheet: View {
    @ObservedObject var phoneNode: PhoneNodeClient
    @ObservedObject var connection: ConnectionManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var newShortcut = ""
    @State private var copiedHint: String?
    @State private var notifAuthStatus: UNAuthorizationStatus = .notDetermined

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Circle()
                            .fill(phoneNode.isConnected ? IOSTheme.statusOK : IOSTheme.statusWarn)
                            .frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(phoneNode.isConnected ? "Nœud MCP connecté au Mac" : "Nœud MCP hors ligne")
                                .font(.subheadline.weight(.semibold))
                            Text(connection.baseURL.isEmpty ? "Non appairé" : connection.baseURL)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Reconnecter") {
                            phoneNode.reconnectIfNeeded()
                            phoneNode.sendHello()
                        }
                        .font(.caption.weight(.semibold))
                    }
                }

                Section {
                    permRow("Calendrier", state: phoneNode.capabilities.calendarState) {
                        Task { await phoneNode.capabilities.requestCalendarAccess(); phoneNode.sendHello() }
                    }
                    permRow("Rappels", state: phoneNode.capabilities.remindersState) {
                        Task { await phoneNode.capabilities.requestRemindersAccess(); phoneNode.sendHello() }
                    }
                    permRow("Position GPS", state: phoneNode.capabilities.locationState) {
                        phoneNode.capabilities.requestLocationAccess()
                    }
                    permRow("Contacts", state: phoneNode.capabilities.contactsState) {
                        Task { await phoneNode.capabilities.requestContactsAccess(); phoneNode.sendHello() }
                    }
                    permRow("Activité / Podomètre", state: phoneNode.capabilities.motionState) {
                        Task { await phoneNode.capabilities.requestMotionAccess(); phoneNode.sendHello() }
                    }
                    permRow("Notifications (Alertes)", state: notificationPermissionState) {
                        Task {
                            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
                            await refreshNotifPermission()
                        }
                    }
                    Button {
                        phoneNode.capabilities.openAppSettings()
                    } label: {
                        Label("Gérer / réinitialiser dans Réglages iOS", systemImage: "gear")
                            .font(.subheadline)
                    }
                } header: {
                    Text("Permissions accordées à Hermes")
                } footer: {
                    Text("Par sécurité, iOS ne permet pas à une app de réafficher une alerte refusée : utilisez le bouton ci-dessus pour réactiver une permission.")
                }

                Section {
                    Toggle("Auto-sync (max 1× / 30 min)", isOn: $phoneNode.autoSyncEnabled)
                    Toggle("Position & fuseau horaire", isOn: $phoneNode.syncLocation)
                    Toggle("Activité & pas du jour (CoreMotion)", isOn: $phoneNode.syncActivity)
                    Toggle("Rappels actifs (exclusif iPhone)", isOn: $phoneNode.syncReminders)
                    Toggle("État mobile (Wi-Fi/5G, batterie)", isOn: $phoneNode.syncDeviceState)
                    Toggle("Agenda secondaire (hors iCloud)", isOn: $phoneNode.syncCalendar)

                    Button {
                        Task { await phoneNode.syncContextToBrain(using: connection, force: true) }
                    } label: {
                        HStack {
                            Label("Synchroniser vers Cerveau", systemImage: "arrow.triangle.2.circlepath")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            if phoneNode.isSyncingBrain {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(phoneNode.isSyncingBrain || !connection.isPaired)

                    if !phoneNode.lastBrainSyncSummary.isEmpty {
                        Text(phoneNode.lastBrainSyncSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Enrichissement Cerveau (anti-doublons Mac)")
                } footer: {
                    Text("iMessage, WhatsApp, Contacts et l'agenda iCloud sont déjà gérés par le Mac. L'agenda secondaire reste donc désactivé par défaut pour éviter tout doublon.")
                }

                Section("Raccourcis Apple autorisés (liste blanche)") {
                    HStack {
                        TextField("Nom exact du raccourci", text: $newShortcut)
                        Button("Ajouter") {
                            phoneNode.capabilities.addShortcut(newShortcut)
                            newShortcut = ""
                            phoneNode.sendHello()
                        }
                        .disabled(newShortcut.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    ForEach(phoneNode.capabilities.allowedShortcuts, id: \.self) { name in
                        Text(name)
                            .swipeActions {
                                Button(role: .destructive) {
                                    phoneNode.capabilities.removeShortcut(name)
                                    phoneNode.sendHello()
                                } label: {
                                    Label("Retirer", systemImage: "trash")
                                }
                            }
                    }
                }

                Section("Bouton Action & Pack Raccourcis") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Bouton Action (iPhone 17 Pro)")
                            .font(.subheadline.weight(.semibold))
                        Text("Réglages → Bouton Action → Raccourci → choisir « Demander à Hermes » ou « Mémoriser dans Hermes ».")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    copyEndpointRow(title: "Webhook Partage (POST)", path: "/api/share")
                    copyEndpointRow(title: "Webhook Santé (POST)", path: "/api/health/sync")
                    if let copiedHint {
                        Text(copiedHint)
                            .font(.caption)
                            .foregroundStyle(IOSTheme.statusOK)
                    }
                }

                if !phoneNode.activityLog.isEmpty {
                    Section("Journal MCP en direct") {
                        ForEach(phoneNode.activityLog) { entry in
                            HStack(spacing: 8) {
                                Image(systemName: entry.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(entry.ok ? IOSTheme.statusOK : IOSTheme.statusError)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.tool)
                                        .font(.caption.weight(.semibold).monospaced())
                                    Text(entry.summary)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer()
                                Text(entry.timestamp, style: .time)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Nœud iPhone (MCP)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("OK") { dismiss() }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    phoneNode.capabilities.refreshPermissionStates()
                    phoneNode.sendHello()
                    Task { await refreshNotifPermission() }
                }
            }
            .task {
                await refreshNotifPermission()
            }
        }
    }

    private var notificationPermissionState: PhonePermissionState {
        switch notifAuthStatus {
        case .authorized, .provisional, .ephemeral: return .authorized
        case .denied: return .denied
        default: return .notDetermined
        }
    }

    private func refreshNotifPermission() async {
        let status = await Self.fetchNotifStatus()
        notifAuthStatus = status
    }

    nonisolated private static func fetchNotifStatus() async -> UNAuthorizationStatus {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
    }

    private func permRow(_ title: String, state: PhonePermissionState, action: @escaping () -> Void) -> some View {
        HStack {
            Text(title)
            Spacer()
            switch state {
            case .authorized:
                Label("Autorisé", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(IOSTheme.statusOK)
            case .notDetermined:
                Button("Autoriser", action: action)
                    .font(.caption.weight(.semibold))
            case .denied:
                Button {
                    phoneNode.capabilities.openAppSettings()
                } label: {
                    Label("Refusé · Réglages", systemImage: "arrow.up.forward.app")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(IOSTheme.statusWarn)
                }
            }
        }
    }

    private func copyEndpointRow(title: String, path: String) -> some View {
        let full = connection.baseURL.isEmpty ? path : connection.baseURL + path
        return Button {
            UIPasteboard.general.string = full
            copiedHint = "Copié : \(full)"
            IOSHaptics.light()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                    Text(full).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "doc.on.doc").font(.caption)
            }
        }
    }
}
