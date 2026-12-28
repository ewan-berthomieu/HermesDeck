import SwiftUI
import UIKit

final class HermesAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        NotificationInboxManager.registerBackgroundRefresh()
        return true
    }
}

@main
struct HermesDeckIOSApp: App {
    @UIApplicationDelegateAdaptor(HermesAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var connection = ConnectionManager()
    @StateObject private var chatVM = ChatViewModel()
    @StateObject private var voice = VoiceController()
    @StateObject private var phoneNode = PhoneNodeClient(capabilities: PhoneCapabilities())
    @StateObject private var inbox = NotificationInboxManager()
    @StateObject private var themeStore = IOSThemeStore()

    @State private var selectedTab = 0          // 0 = Direct, 1 = Suivi, 2 = Outils
    @State private var activitySubTab = 0       // 0 = Activité, 1 = Sécurité, 2 = Routines
    @State private var openLifeToken = 0        // Deep-link trigger to open Vie & Mémoire
    @State private var openMacToken = 0         // Deep-link trigger to open Mon Mac
    @State private var isKeyboardVisible = false

    private var unreadBadge: Int {
        inbox.unreadCount + (chatVM.pendingApproval != nil ? 1 : 0)
    }

    var body: some Scene {
        WindowGroup {
            ZStack(alignment: .top) {
                TabView(selection: $selectedTab) {
                    ChatView(chatVM: chatVM, connection: connection, voice: voice)
                        .toolbar(.hidden, for: .tabBar)
                        .tag(0)

                    ActivityHubView(
                        selectedSection: $activitySubTab,
                        chatVM: chatVM,
                        connection: connection,
                        inbox: inbox,
                        phoneNode: phoneNode,
                        onOpenChat: { selectedTab = 0 }
                    )
                    .toolbar(.hidden, for: .tabBar)
                    .tag(1)

                    ToolsHubView(
                        connection: connection,
                        phoneNode: phoneNode,
                        voice: voice,
                        openLifeToken: openLifeToken,
                        openMacToken: openMacToken,
                        onAskNova: { prompt in
                            chatVM.draftText = prompt
                            selectedTab = 0
                            chatVM.sendMessage(voice: voice)
                        }
                    )
                    .toolbar(.hidden, for: .tabBar)
                    .tag(2)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !isKeyboardVisible {
                        NovaFloatingTabBar(selectedTab: $selectedTab, badgeCount: unreadBadge)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .tint(themeStore.accent)

                if chatVM.isStreaming && selectedTab != 0 {
                    Button {
                        selectedTab = 0
                    } label: {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.mini).tint(themeStore.accent)
                            Text(chatVM.commentary.isEmpty ? "Nova travaille en direct…" : chatVM.commentary)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(themeStore.accent)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .iosGlassPill(tint: themeStore.accent)
                        .padding(.horizontal, 16)
                        .padding(.top, 6)
                    }
                    .buttonStyle(.plain)
                    .transition(.move(edge: .top).combined(with: .opacity))
                } else if let banner = inbox.activeBanner {
                    Button {
                        inbox.dismissBanner()
                        chatVM.openNotificationForReply(banner)
                        selectedTab = 0
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "bell.badge.fill")
                                .foregroundStyle(themeStore.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(banner.title)
                                    .font(.caption.weight(.bold))
                                    .lineLimit(1)
                                Text(banner.message)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Button {
                                inbox.dismissBanner()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(6)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .iosGlassCard(cornerRadius: 16)
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                    }
                    .buttonStyle(.plain)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: inbox.activeBanner?.id)
            .animation(.easeInOut(duration: 0.2), value: isKeyboardVisible)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                isKeyboardVisible = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isKeyboardVisible = false
            }
            .onAppear {
                chatVM.bind(connection: connection, inbox: inbox)
                phoneNode.onNotificationReceived = { notif in
                    inbox.handleLiveNotification(notif)
                }
                inbox.onActionReply = { notif, userText in
                    chatVM.replyToNotification(notif, userText: userText)
                    selectedTab = 0
                }
                inbox.onActionDeepDive = { notif in
                    chatVM.deepDiveNotification(notif)
                    selectedTab = 0
                }
                inbox.onActionOpen = { notif in
                    chatVM.openNotificationForReply(notif)
                    selectedTab = 0
                }
                inbox.onActionArchive = { notif in
                    inbox.archive(notif, using: connection)
                }
                inbox.configureAndRequestAuthorization()
                phoneNode.updateConnection(baseURL: connection.baseURL, token: connection.token, isPaired: connection.isPaired)
                Task {
                    await phoneNode.syncContextToBrain(using: connection, force: false)
                    await inbox.refresh(using: connection)
                    await chatVM.loadSessionsIfNeeded()
                }
            }
            .onChange(of: connection.activeProfile) { _, _ in
                if connection.isPaired {
                    chatVM.resetForProfileSwitch()
                    Task { await chatVM.loadSessions() }
                }
            }
            .onChange(of: connection.baseURL) { _, newURL in
                phoneNode.updateConnection(baseURL: newURL, token: connection.token, isPaired: connection.isPaired)
                if connection.isPaired && !newURL.isEmpty {
                    Task {
                        await chatVM.loadSessionsIfNeeded()
                        await inbox.refresh(using: connection)
                    }
                }
            }
            .onChange(of: connection.isPaired) { _, paired in
                phoneNode.updateConnection(baseURL: connection.baseURL, token: connection.token, isPaired: paired)
                if paired {
                    Task {
                        await phoneNode.syncContextToBrain(using: connection, force: false)
                        await inbox.refresh(using: connection)
                        await chatVM.loadSessionsIfNeeded()
                    }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    inbox.refreshAuthStatus()
                    Task {
                        await connection.checkHealth()
                        await phoneNode.syncContextToBrain(using: connection, force: false)
                        await inbox.refresh(using: connection)
                    }
                    phoneNode.reconnectIfNeeded()
                } else if phase == .background {
                    inbox.scheduleBackgroundRefresh()
                }
            }
            .sheet(isPresented: $connection.showPairingSheet) {
                QRScannerSheet(connection: connection)
                    .environmentObject(themeStore)
                    .interactiveDismissDisabled(!connection.isPaired)
            }
            .onOpenURL { url in
                handleDeepLink(url)
            }
            .environmentObject(themeStore)
            .preferredColorScheme(themeStore.colorScheme)
        }
    }

    private func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "hermesdeck" else { return }
        let host = (url.host ?? "").lowercased()
        let parts = url.pathComponents.filter { $0 != "/" }

        switch host {
        case "run":
            selectedTab = 1
            activitySubTab = 0
            if let runId = parts.first, !runId.isEmpty {
                chatVM.reconnectRun(runId: runId)
                selectedTab = 0
            }
        case "inbox", "alerts", "notifications":
            selectedTab = 1
            activitySubTab = 0
            if let idStr = parts.first, let id = Int(idStr), let found = inbox.findNotification(id: id) {
                chatVM.openNotificationForReply(found)
                selectedTab = 0
            }
        case "chat":
            selectedTab = 0
            if let sessionId = parts.first, !sessionId.isEmpty {
                Task { await chatVM.openSessionById(sessionId) }
            }
        case "deck":
            selectedTab = 2
            openMacToken &+= 1
        case "brain":
            selectedTab = 2
            openLifeToken &+= 1
        case "crons":
            selectedTab = 1
            activitySubTab = 2
        default:
            break
        }
    }
}
