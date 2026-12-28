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
    @State private var showLiveBrowser = false
    @State private var showArtifacts = false
    @State private var showMediaStudio = false
    @State private var showFileImporter = false
    @State private var previewArtifactURL: URL?
    @FocusState private var isComposerFocused: Bool
    @FocusState private var isSteerFocused: Bool

    private let efforts = ["low", "medium", "high", "xhigh"]

    private var activePlanSteps: [AgentPlanStepDTO] {
        guard let last = chatVM.messages.last, last.role == "assistant", !last.toolCalls.isEmpty else {
            return []
        }
        return last.toolCalls.map { tc in
            let status: String
            switch tc.status {
            case .running: status = "running"
            case .completed: status = "done"
            case .failed: status = "failed"
            }
            return AgentPlanStepDTO(id: tc.id, title: tc.name, status: status)
        }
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
                    }

                    if let toast = chatVM.toastMessage {
                        Text(toast)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .iosGlassPill(tint: IOSTheme.statusOK)
                            .padding(.top, 6)
                    }

                    if let ap = chatVM.pendingApproval {
                        ApprovalBannerCard(approval: ap) { choice in
                            chatVM.respondApproval(ap, choice: choice)
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                    }

                    if !activePlanSteps.isEmpty {
                        AgentPlanStrip(steps: activePlanSteps)
                    }

                    messagesScroll

                    if !chatVM.commentary.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(chatVM.commentary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                    }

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
            .navigationTitle(chatVM.activeSession?.title ?? "Nova")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSessions = true
                    } label: {
                        Image(systemName: "line.3.horizontal")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 8) {
                        profileMenu
                        Menu {
                            Button { showLiveVoice = true } label: {
                                Label("Mode Voix Live", systemImage: "waveform.circle.fill")
                            }
                            Button { showLiveBrowser = true } label: {
                                Label("Live Browser (isolé)", systemImage: "globe")
                            }
                            Button { showArtifacts = true } label: {
                                Label("Artifacts & QuickLook", systemImage: "doc.richtext")
                            }
                            Button { showMediaStudio = true } label: {
                                Label("Studio Média", systemImage: "wand.and.stars")
                            }
                            Divider()
                            Button { showFileImporter = true } label: {
                                Label("Importer un document", systemImage: "paperclip")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        Button {
                            Task { await chatVM.createNewSession() }
                        } label: {
                            Image(systemName: "square.and.pencil")
                        }
                    }
                }
            }
            .sheet(isPresented: $showSessions) {
                sessionsSheet
            }
            .sheet(isPresented: $showLiveVoice) {
                LiveVoiceSheet(voice: voice, chatVM: chatVM, connection: connection)
            }
            .sheet(isPresented: $showLiveBrowser) {
                LiveBrowserSheet(connection: connection)
            }
            .sheet(isPresented: $showArtifacts) {
                ArtifactsVaultSheet(connection: connection)
            }
            .sheet(isPresented: $showMediaStudio) {
                MediaStudioSheet(connection: connection) { img in
                    chatVM.attachedImage = img
                }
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

    private var profileMenu: some View {
        Menu {
            ForEach(connection.availableProfiles, id: \.self) { prof in
                Button {
                    connection.setProfile(prof)
                } label: {
                    if prof == connection.activeProfile {
                        Label(prof, systemImage: "checkmark")
                    } else {
                        Text(prof)
                    }
                }
            }
        } label: {
            Text(connection.activeProfile == "default" ? "Mac" : connection.activeProfile)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .iosGlassPill(tint: connection.isOnline ? theme.accent : IOSTheme.statusWarn)
        }
    }

    private var messagesScroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if chatVM.messages.isEmpty {
                        VStack(spacing: 16) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 38))
                                .foregroundStyle(theme.accent)
                            Text("Prêt sur \(connection.hostName.isEmpty ? "ton Mac" : connection.hostName)")
                                .font(.title3.weight(.semibold))
                            Text("Pose une question, parle à voix haute ou lance une action rapide.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)

                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                                suggestionChip("Bilan du jour", icon: "sun.max.fill", color: IOSTheme.statusWarn) {
                                    chatVM.draftText = "Fais-moi un bilan rapide de ma journée, mes rappels et mes priorités."
                                    chatVM.sendMessage(voice: voice)
                                }
                                suggestionChip("Mes factures", icon: "doc.text.fill", color: theme.secondaryAccent) {
                                    chatVM.draftText = "Résume mes dernières factures et dépenses importantes."
                                    chatVM.sendMessage(voice: voice)
                                }
                                suggestionChip("Live Browser", icon: "globe", color: theme.accent) {
                                    showLiveBrowser = true
                                }
                                suggestionChip("Créer une image", icon: "wand.and.stars", color: theme.secondaryAccent) {
                                    showMediaStudio = true
                                }
                            }
                            .padding(.top, 6)
                        }
                        .padding(.horizontal, 22)
                        .padding(.top, 56)
                    } else {
                        ForEach(chatVM.messages) { msg in
                            MessageBubbleView(
                                message: msg,
                                isStreaming: chatVM.isStreaming && msg.id == chatVM.messages.last?.id,
                                onSaveToBrain: { content in chatVM.saveMessageToBrain(content) },
                                onCopied: { msg in chatVM.showToast(msg) },
                                onOpenArtifact: { name in Task { await openArtifactByName(name) } }
                            )
                            .id(msg.id)
                        }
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

                    Button {
                        chatVM.stopActiveRun()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(IOSTheme.statusError)
                            .padding(9)
                    }
                    .iosGlassPill(tint: IOSTheme.statusError)
                }
                .padding(.horizontal, 12)
            }

            if let img = chatVM.attachedImage {
                HStack {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    Text("Image jointe (Muse Vision)")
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

            VStack(spacing: 8) {
                TextField("Message à Hermes…", text: $chatVM.draftText, axis: .vertical)
                    .focused($isComposerFocused)
                    .lineLimit(1...6)
                    .textFieldStyle(.plain)
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .padding(.top, 4)

                HStack(spacing: 10) {
                    Menu {
                        Button { showPhotoPicker = true } label: {
                            Label("Photo depuis la galerie", systemImage: "photo")
                        }
                        Button { showCamera = true } label: {
                            Label("Prendre une photo", systemImage: "camera")
                        }
                        Button { showFileImporter = true } label: {
                            Label("Importer un document", systemImage: "paperclip")
                        }
                        Divider()
                        Button { showMediaStudio = true } label: {
                            Label("Créer une image (Studio Média)", systemImage: "wand.and.stars")
                        }
                        Button { showLiveBrowser = true } label: {
                            Label("Live Browser isolé", systemImage: "globe")
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 32, height: 32)
                            .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                    }
                    .accessibilityLabel("Ajouter")

                    Menu {
                        Picker("Effort", selection: $chatVM.reasoningEffort) {
                            ForEach(efforts, id: \.self) { eff in
                                Text(eff.uppercased()).tag(eff)
                            }
                        }
                    } label: {
                        Text(chatVM.reasoningEffort.uppercased())
                            .font(.caption2.weight(.bold).monospaced())
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(theme.accent.opacity(0.16), in: Capsule())
                            .foregroundStyle(theme.accent)
                    }

                    Button {
                        voice.toggleRecording { text in
                            chatVM.draftText = (chatVM.draftText.isEmpty ? "" : chatVM.draftText + " ") + text
                        }
                    } label: {
                        Image(systemName: voice.isRecording ? "mic.fill" : "mic")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(voice.isRecording ? .white : .secondary)
                            .frame(width: 32, height: 32)
                            .background(voice.isRecording ? IOSTheme.statusError : Color(uiColor: .tertiarySystemFill), in: Circle())
                    }
                    .accessibilityLabel("Dicter")

                    Button {
                        isComposerFocused = false
                        showLiveVoice = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "waveform")
                            Text("Live")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(theme.accent.opacity(0.14), in: Capsule())
                    }
                    .accessibilityLabel("Mode Voix Live")

                    Spacer()

                    if isComposerFocused {
                        Button {
                            isComposerFocused = false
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

                    Button {
                        isComposerFocused = false
                        chatVM.sendMessage(voice: voice)
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 31))
                            .foregroundStyle(theme.accent)
                    }
                    .disabled(chatVM.isStreaming || (chatVM.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && chatVM.attachedImage == nil))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(.ultraThinMaterial)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(theme.borderColor(for: .dark), lineWidth: 0.8)
            }
            .animation(nil, value: chatVM.draftText)
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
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
            chatVM.showToast("Fichier non disponible dans Artifacts")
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
            chatVM.showToast("Artifact importé : \(uploaded.name)")
            IOSHaptics.success()
        } catch {
            chatVM.errorMessage = error.localizedDescription
            IOSHaptics.error()
        }
    }

    private func suggestionChip(_ title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(width: 26, height: 26)
                    .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(10)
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
            .navigationTitle("Sessions Nova")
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
    var onSaveToBrain: ((String) -> Void)? = nil
    var onCopied: ((String) -> Void)? = nil
    var onOpenArtifact: ((String) -> Void)? = nil
    @State private var showThinking = false

    private var isUser: Bool { message.role == "user" }

    var body: some View {
        HStack {
            if isUser { Spacer(minLength: 42) }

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
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .iosGlassCard(cornerRadius: 12)
                }

                if !isUser && !message.toolCalls.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(message.toolCalls) { tool in
                            ToolCallRow(tool: tool)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if isUser {
                    VStack(alignment: .trailing, spacing: 4) {
                        if message.hasImage {
                            Label("Image jointe", systemImage: "photo")
                                .font(.caption2)
                                .foregroundStyle(theme.onAccent.opacity(0.85))
                        }
                        Text(message.content)
                            .font(.body)
                            .foregroundStyle(theme.onAccent)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                } else {
                    if message.content.isEmpty && isStreaming {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Génération…").font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .iosGlassCard(cornerRadius: 16)
                    } else if !message.content.isEmpty {
                        MarkdownMessageView(
                            text: message.content,
                            onCopy: { msg in onCopied?(msg) },
                            onOpenArtifact: onOpenArtifact
                        )
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .iosGlassCard(cornerRadius: 18)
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
                                Label("Sauver dans le Cerveau", systemImage: "brain.head.profile")
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)

            if !isUser { Spacer(minLength: 24) }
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
