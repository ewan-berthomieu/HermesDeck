import SwiftUI

@main
struct HermesDeckIOSApp: App {
    @StateObject private var connection = ConnectionManager()
    @StateObject private var chatVM = ChatViewModel()
    @StateObject private var voice = VoiceController()
    @State private var selectedTab = 0

    var body: some Scene {
        WindowGroup {
            TabView(selection: $selectedTab) {
                ChatView(chatVM: chatVM, connection: connection, voice: voice)
                    .tabItem {
                        Label("Agent", systemImage: "sparkles")
                    }
                    .tag(0)

                RunsView(chatVM: chatVM, connection: connection) {
                    selectedTab = 0
                }
                .tabItem {
                    Label("Runs", systemImage: "waveform.path.ecg")
                }
                .badge(chatVM.pendingApproval != nil ? 1 : 0)
                .tag(1)

                MacDeckView(connection: connection)
                    .tabItem {
                        Label("Mac Deck", systemImage: "desktopcomputer")
                    }
                    .tag(2)

                BrainCronsView(connection: connection)
                    .tabItem {
                        Label("Cerveau", systemImage: "brain.head.profile")
                    }
                    .tag(3)
            }
            .tint(IOSTheme.accent)
            .onAppear {
                chatVM.bind(connection: connection)
            }
            .sheet(isPresented: $connection.showPairingSheet) {
                QRScannerSheet(connection: connection)
                    .interactiveDismissDisabled(!connection.isPaired)
            }
            .onOpenURL { url in
                handleDeepLink(url)
            }
        }
    }

    private func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "hermesdeck" else { return }
        let host = (url.host ?? "").lowercased()
        let parts = url.pathComponents.filter { $0 != "/" }

        switch host {
        case "run":
            selectedTab = 1
            if let runId = parts.first, !runId.isEmpty {
                chatVM.reconnectRun(runId: runId)
                selectedTab = 0
            }
        case "chat":
            selectedTab = 0
            if let sessionId = parts.first, !sessionId.isEmpty {
                Task { await chatVM.openSessionById(sessionId) }
            }
        case "deck":
            selectedTab = 2
        case "brain", "crons":
            selectedTab = 3
        default:
            break
        }
    }
}
