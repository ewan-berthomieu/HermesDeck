import HermesDeckCore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ChatView: View {
    @EnvironmentObject private var theme: IOSThemeStore
    @ObservedObject var chatVM: ChatViewModel
    @ObservedObject var connection: ConnectionManager
    @ObservedObject var voice: VoiceController

    @State private var showSessions = false
    @State private var showPhotoPicker = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showLiveVoice = false
    @State private var showFileImporter = false
    @State private var previewArtifactURL: URL?
    @State private var streamingStartedAt: Date?
    @FocusState private var isComposerFocused: Bool
    @FocusState private var isSteerFocused: Bool

    private var liveStatusLabel: String {
        if let lastAssistant = chatVM.messages.last(where: { $0.role == "assistant" }) {
            if let runningTool = lastAssistant.toolCalls.last(where: { $0.status == .running }) {
                return "En cours : \(ToolHumanizer.describe(pattern: runningTool.name).title)…"
            }
            if !chatVM.commentary.isEmpty {
                return chatVM.commentary
            }
            if !lastAssistant.content.isEmpty {
                return "MOX rédige…"
            }
        } else if !chatVM.commentary.isEmpty {
            return chatVM.commentary
        }
        return "MOX réfléchit…"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                IOSAmbientBackdrop()

                VStack(spacing: 0) {
                    if let error = chatVM.errorMessage ?? voice.errorMessage {
                        errorBanner(error) {
                            chatVM.errorMessage = nil
                            voice.errorMessage = nil
                        }
                    } else if let ap = chatVM.pendingApproval {
                        ApprovalBannerCard(approval: ap) { choice in
                            chatVM.respondApproval(ap, choice: choice)
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 8)
                    } else if let toast = chatVM.toastMessage {
                        Text(toast)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .iosGlassPill(tint: IOSTheme.statusOK)
                            .padding(.top, 6)
                    }

                    messagesScroll

                    if let ctx = chatVM.pendingReplyContext {
                        HStack(spacing: 10) {
                            Image(systemName: "arrowshape.turn.up.left.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ctx.title)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Text(ctx.message)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button {
                                chatVM.pendingReplyContext = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .iosGlassCard(cornerRadius: 14)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 6)
                    }

                    composerArea
                }
            }
            .navigationTitle(chatVM.activeSession?.title ?? "MOX")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSessions = true
                    } label: {
                        Image(systemName: "line.3.horizontal")
                    }
                    .accessibilityLabel("Conversations")
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(chatVM.activeSession?.title ?? "MOX")
                            .font(.headline)
                            .lineLimit(1)
                        if chatVM.isStreaming {
                            HStack(spacing: 5) {
                                ProgressView()
                                    .controlSize(.mini)
                                    .tint(theme.accent)
                                Text("MOX travaille…")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(theme.accent)
                            }
                            .transition(.opacity)
                        }
                    }
                    .animation(.easeInOut(duration: 0.2), value: chatVM.isStreaming)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await chatVM.createNewSession() }
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("Nouvelle conversation")
                }
            }
            .onChange(of: chatVM.isStreaming) { _, streaming in
                if streaming {
                    streamingStartedAt = Date()
                } else {
                    streamingStartedAt = nil
                    IOSHaptics.light()
                }
            }
            .onAppear {
                if chatVM.isStreaming && streamingStartedAt == nil {
                    streamingStartedAt = Date()
                }
            }
            .sheet(isPresented: $showSessions) {
                sessionsSheet
            }
            .sheet(isPresented: $showLiveVoice) {
                LiveVoiceSheet(voice: voice, chatVM: chatVM, connection: connection)
            }
            .sheet(item: Binding(
                get: { previewArtifactURL.map { IdentifiableURL(url: $0) } },
                set: { if $0 == nil { previewArtifactURL = nil } }
            )) { item in
                QuickLookSheet(url: item.url)
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.pdf, .plainText, .commaSeparatedText, .json, .image],
                allowsMultipleSelection: false
            ) { result in
                guard case .success(let urls) = result, let url = urls.first else { return }
                Task { await uploadDocument(url) }
            }
            .sheet(isPresented: $showCamera) {
                ImageCameraPicker { image in
                    chatVM.attachedImage = image
                }
                .ignoresSafeArea()
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhoto, matching: .images)
            .onChange(of: selectedPhoto) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        chatVM.attachedImage = img
                    }
                    selectedPhoto = nil
                }
            }
        }
    }

    private var messagesScroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    if chatVM.messages.isEmpty {
                        VStack(spacing: 18) {
                            Spacer(minLength: 48)

                            VStack(spacing: 8) {
                                Text("MOX")
                                    .font(.system(size: 38, weight: .bold, design: .rounded))
                                    .tracking(2)
                                    .foregroundStyle(.primary)

                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(connection.isOnline ? IOSTheme.statusOK : IOSTheme.statusWarn)
                                        .frame(width: 7, height: 7)
                                    Text(connection.isOnline
                                         ? (connection.hostName.isEmpty ? "Connecté à ton Mac" : connection.hostName)
                                         : "Hors ligne")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                }
                            }

                            VStack(spacing: 8) {
                                suggestionPill("Bilan de ma journée") {
                                    chatVM.draftText = "Fais-moi un bilan rapide de ma journée, mes rappels et mes priorités."
                                    chatVM.sendMessage(voice: voice)
                                }
                                suggestionPill("Mes dernières factures") {
                                    chatVM.draftText = "Résume mes dernières factures et dépenses importantes."
                                    chatVM.sendMessage(voice: voice)
                                }
                                suggestionPill("Mails importants") {
                                    chatVM.draftText = "Quels sont mes mails urgents ou importants à traiter ?"
                                    chatVM.sendMessage(voice: voice)
                                }
                            }
                            .padding(.top, 12)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 28)
                        .padding(.top, 36)
                    } else {
                        ForEach(chatVM.messages) { msg in
                            MessageBubbleView(
                                message: msg,
                                isStreaming: chatVM.isStreaming && msg.id == chatVM.messages.last?.id,
                                baseURL: connection.baseURL,
                                authToken: connection.token,
                                onSaveToBrain: { content in chatVM.saveMessageToBrain(content) },
                                onCopied: { msg in chatVM.showToast(msg) },
                                onOpenArtifact: { name in Task { await openArtifactByName(name) } }
                            )
                            .id(msg.id)
                        }
                    }
                    if chatVM.isStreaming {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                                .tint(theme.accent)
                            Text(liveStatusLabel)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            if let start = streamingStartedAt {
                                Text(start, style: .timer)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .iosGlassCard(cornerRadius: 14, tint: theme.accent)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("chat_bottom_anchor")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .contentShape(Rectangle())
            .onTapGesture {
                isComposerFocused = false
                isSteerFocused = false
            }
            .onChange(of: chatVM.messages.last?.content) { _, _ in
                proxy.scrollTo("chat_bottom_anchor", anchor: .bottom)
            }
            .onChange(of: chatVM.messages.last?.reasoning.count) { _, _ in
                proxy.scrollTo("chat_bottom_anchor", anchor: .bottom)
            }
            .onChange(of: chatVM.messages.last?.toolCalls.count) { _, _ in
                proxy.scrollTo("chat_bottom_anchor", anchor: .bottom)
            }
            .onChange(of: chatVM.messages.count) { _, _ in
                proxy.scrollTo("chat_bottom_anchor", anchor: .bottom)
            }
            .onChange(of: chatVM.isStreaming) { _, streaming in
                if streaming {
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo("chat_bottom_anchor", anchor: .bottom)
                    }
                }
            }
        }
    }

    private var composerArea: some View {
        VStack(spacing: 8) {
            if chatVM.isStreaming {
                HStack(spacing: 8) {
                    TextField("Réorienter l'agent (steer)…", text: $chatVM.steerText)
                        .focused($isSteerFocused)
                        .textFieldStyle(.plain)
                        .font(.subheadline)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                        .onSubmit { chatVM.steerActiveRun() }

                    Button {
                        chatVM.steerActiveRun()
                    } label: {
                        Image(systemName: "arrow.turn.up.right")
                            .font(.subheadline.weight(.semibold))
                            .padding(9)
                    }
                    .iosGlassPill(tint: theme.secondaryAccent)
                    .disabled(chatVM.steerText.trimmingCharacters(in: .whitespaces).isEmpty)

                    if isSteerFocused {
                        Button {
                            isSteerFocused = false
                        } label: {
                            Image(systemName: "keyboard.chevron.compact.down")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 32, height: 32)
                                .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Fermer le clavier")
                    }
                }
                .padding(.horizontal, 12)
            }

            if let img = chatVM.attachedImage {
                HStack {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    Text("Photo jointe")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        chatVM.attachedImage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)
            }

            if voice.isRecording {
                HStack(spacing: 8) {
                    Circle().fill(IOSTheme.statusError).frame(width: 8, height: 8)
                    Text(voice.transcript.isEmpty ? "Écoute en français…" : voice.transcript)
                        .font(.caption)
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 14)
            }

            let hasContent = !chatVM.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || chatVM.attachedImage != nil

            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    Button { showPhotoPicker = true } label: {
                        Label("Photo", systemImage: "photo")
                    }
                    Button { showCamera = true } label: {
                        Label("Caméra", systemImage: "camera")
                    }
                    Button { showFileImporter = true } label: {
                        Label("Importer un document", systemImage: "paperclip")
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                        .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                }
                .accessibilityLabel("Ajouter")

                HStack(alignment: .bottom, spacing: 6) {
                    TextField("Écrire à MOX…", text: $chatVM.draftText, axis: .vertical)
                        .focused($isComposerFocused)
                        .lineLimit(1...6)
                        .textFieldStyle(.plain)
                        .font(.body)
                        .padding(.leading, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                        voice.toggleRecording { text in
                            chatVM.draftText = (chatVM.draftText.isEmpty ? "" : chatVM.draftText + " ") + text
                        }
                    } label: {
                        Image(systemName: voice.isRecording ? "mic.fill" : "mic")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(voice.isRecording ? IOSTheme.statusError : .secondary)
                            .frame(width: 30, height: 30)
                    }
                    .padding(.trailing, 4)
                    .padding(.bottom, 3)
                    .accessibilityLabel("Dicter")
                }
                .background {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(.ultraThinMaterial)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7)
                }
                .animation(nil, value: chatVM.draftText)

                if isComposerFocused && hasContent {
                    Button {
                        isComposerFocused = false
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 34, height: 34)
                            .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Fermer le clavier")
                }

                if chatVM.isStreaming {
                    Button {
                        isComposerFocused = false
                        isSteerFocused = false
                        chatVM.stopActiveRun()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(IOSTheme.statusError, in: Circle())
                    }
                    .accessibilityLabel("Arrêter")
                } else if hasContent {
                    Button {
                        isComposerFocused = false
                        chatVM.sendMessage(voice: voice)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(theme.onAccent)
                            .frame(width: 34, height: 34)
                            .background(theme.accent, in: Circle())
                    }
                    .accessibilityLabel("Envoyer")
                } else {
                    Button {
                        isComposerFocused = false
                        showLiveVoice = true
                    } label: {
                        Image(systemName: "waveform")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(theme.onAccent)
                            .frame(width: 34, height: 34)
                            .background(theme.accent, in: Circle())
                    }
                    .accessibilityLabel("Mode Voix Live")
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .padding(.top, 2)
        }
        .background(.clear)
    }

    private func openArtifactByName(_ name: String) async {
        guard let client = connection.client else { return }
        do {
            let data = try await client.downloadArtifactData(name: name)
            let local = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try data.write(to: local, options: .atomic)
            previewArtifactURL = local
        } catch {
            chatVM.showToast("Fichier non disponible")
        }
    }

    private func uploadDocument(_ url: URL) async {
        guard let client = connection.client else { return }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let uploaded = try await client.uploadArtifact(filename: url.lastPathComponent, data: data)
            chatVM.draftText = (chatVM.draftText.isEmpty ? "" : chatVM.draftText + "\n") + "Analyse le fichier \(uploaded.name)"
            chatVM.showToast("Document importé : \(uploaded.name)")
            IOSHaptics.success()
        } catch {
            chatVM.errorMessage = error.localizedDescription
            IOSHaptics.error()
        }
    }

    private func suggestionPill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .iosGlassCard(cornerRadius: 14)
        }
        .buttonStyle(.plain)
    }

    private func errorBanner(_ text: String, onDismiss: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(IOSTheme.statusError)
            Text(text)
                .font(.caption)
                .lineLimit(2)
            Spacer()
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .iosGlassCard(cornerRadius: 12, tint: IOSTheme.statusError)
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private var sessionsSheet: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Lire les réponses à voix haute", isOn: $voice.speakReplies)
                }
                Section("Conversations partagées") {
                    ForEach(chatVM.sessions) { session in
                        Button {
                            Task {
                                await chatVM.selectSession(session)
                                showSessions = false
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(session.title)
                                        .font(.subheadline.weight(session.id == chatVM.activeSession?.id ? .semibold : .regular))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("\(session.source) · \(session.messageCount) msg")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if session.id == chatVM.activeSession?.id {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(theme.accent)
                                }
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                Task { await chatVM.deleteSession(session) }
                            } label: {
                                Label("Supprimer", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Conversations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { showSessions = false }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task {
                            await chatVM.createNewSession()
                            showSessions = false
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .refreshable {
                await chatVM.loadSessions()
            }
        }
    }
}

// MARK: - Message Bubble, Thinking Disclosure & Tool Timeline

struct MessageBubbleView: View {
    @EnvironmentObject private var theme: IOSThemeStore
    let message: HermesMessageDTO
    let isStreaming: Bool
    var baseURL: String = ""
    var authToken: String = ""
    var onSaveToBrain: ((String) -> Void)? = nil
    var onCopied: ((String) -> Void)? = nil
    var onOpenArtifact: ((String) -> Void)? = nil
    @State private var showThinking = false
    @State private var showCompletedTools = false

    private var isUser: Bool { message.role == "user" }

    private var shouldGroupTools: Bool {
        !isStreaming && message.toolCalls.count > 1 && message.toolCalls.allSatisfy { $0.status == .completed }
    }

    var body: some View {
        HStack {
            if isUser { Spacer(minLength: 48) }

            VStack(alignment: isUser ? .trailing : .leading, spacing: 8) {
                if !isUser && !message.reasoning.isEmpty {
                    DisclosureGroup(isExpanded: $showThinking) {
                        Text(message.reasoning)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 4)
                    } label: {
                        Label("Réflexion", systemImage: "brain.head.profile")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }

                if !isUser && !message.toolCalls.isEmpty {
                    if shouldGroupTools {
                        DisclosureGroup(isExpanded: $showCompletedTools) {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(message.toolCalls) { tool in
                                    ToolCallRow(tool: tool)
                                }
                            }
                            .padding(.top, 4)
                        } label: {
                            Label("\(message.toolCalls.count) actions effectuées", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        .tint(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(message.toolCalls) { tool in
                                ToolCallRow(tool: tool)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                if isUser {
                    VStack(alignment: .trailing, spacing: 4) {
                        if message.hasImage {
                            Label("Photo jointe", systemImage: "photo")
                                .font(.caption2)
                                .foregroundStyle(theme.onAccent.opacity(0.85))
                        }
                        Text(message.content)
                            .font(.body)
                            .foregroundStyle(theme.onAccent)
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 10)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                } else {
                    if !message.content.isEmpty {
                        MarkdownMessageView(
                            text: message.content,
                            baseURL: baseURL,
                            authToken: authToken,
                            onCopy: { msg in onCopied?(msg) },
                            onOpenArtifact: onOpenArtifact
                        )
                        .padding(.vertical, 2)
                        .contextMenu {
                            Button {
                                UIPasteboard.general.string = message.content
                                IOSHaptics.light()
                                onCopied?("Réponse copiée")
                            } label: {
                                Label("Copier la réponse", systemImage: "doc.on.doc")
                            }
                            Button {
                                onSaveToBrain?(message.content)
                            } label: {
                                Label("Mémoriser", systemImage: "brain.head.profile")
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)

            if !isUser { Spacer(minLength: 18) }
        }
    }

    private func markdownAttributed(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

struct ToolCallRow: View {
    let tool: HermesToolCallDTO
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) { expanded.toggle() }
            } label: {
                let info = ToolHumanizer.describe(pattern: tool.name)
                HStack(spacing: 8) {
                    statusIcon
                    Text(info.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 6)
                    Text(statusLabel)
                        .font(.caption2)
                        .foregroundStyle(statusColor)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(tool.name)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                        if !tool.argsPreview.isEmpty {
                            Text(tool.argsPreview)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        if !tool.resultPreview.isEmpty {
                            if !tool.argsPreview.isEmpty {
                                Divider().opacity(0.3)
                            }
                            Text(tool.resultPreview)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.primary.opacity(0.85))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        if tool.argsPreview.isEmpty && tool.resultPreview.isEmpty {
                            Text("Aucun détail disponible.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 180)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .iosGlassCard(cornerRadius: 12, tint: tool.status == .failed ? IOSTheme.statusError : nil)
    }

    private var statusLabel: String {
        switch tool.status {
        case .running: return "En cours"
        case .completed: return "OK"
        case .failed: return "Erreur"
        }
    }

    private var statusColor: Color {
        switch tool.status {
        case .running: return .secondary
        case .completed: return IOSTheme.statusOK
        case .failed: return IOSTheme.statusError
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch tool.status {
        case .running:
            ProgressView().controlSize(.mini)
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(IOSTheme.statusOK)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.caption)
                .foregroundStyle(IOSTheme.statusError)
        }
    }
}

struct ApprovalBannerCard: View {
    @EnvironmentObject private var theme: IOSThemeStore
    let approval: HermesApprovalDTO
    var onChoose: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Approbation requise", systemImage: "hand.raised.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(IOSTheme.statusWarn)

            if !approval.command.isEmpty {
                Text(approval.command)
                    .font(.caption.monospaced())
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
            }
            if !approval.description.isEmpty {
                Text(approval.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                ForEach(approval.choices, id: \.self) { choice in
                    Button {
                        onChoose(choice)
                    } label: {
                        Text(label(for: choice))
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                    }
                    .iosGlassPill(tint: choice == "deny" ? IOSTheme.statusError : theme.accent)
                }
            }
        }
        .padding(14)
        .iosGlassCard(cornerRadius: 16, tint: IOSTheme.statusWarn)
    }

    private func label(for choice: String) -> String {
        switch choice {
        case "once": return "Autoriser 1×"
        case "session": return "Session"
        case "deny": return "Refuser"
        default: return choice
        }
    }
}

// MARK: - Camera Image Picker

struct ImageCameraPicker: UIViewControllerRepresentable {
    var onCapture: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let parent: ImageCameraPicker
        init(parent: ImageCameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage {
                parent.onCapture(img)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
