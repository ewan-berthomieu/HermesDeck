import AVKit
import HermesDeckCore
import QuickLook
import SwiftUI
import UIKit

// MARK: - Rich Markdown Renderer (Prose, Code Blocks, Scrollable Tables, Immich Gallery & Artifact Cards)

struct MarkdownMessageView: View {
    @EnvironmentObject private var theme: IOSThemeStore
    let text: String
    var baseURL: String = ""
    var authToken: String = ""
    var onCopy: ((String) -> Void)? = nil
    var onOpenArtifact: ((String) -> Void)? = nil
    @State private var selectedImmichCard: ImmichMediaCardDTO?

    private var blocks: [MarkdownBlock] { MarkdownBlockParser.parse(text) }
    private var referencedArtifacts: [String] {
        MarkdownBlockParser.extractArtifactNames(from: text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .prose(let p):
                    Text(inlineMarkdown(p))
                        .font(.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)

                case .code(let lang, let code):
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(lang.isEmpty ? "code" : lang.lowercased())
                                .font(.caption2.weight(.semibold).monospaced())
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                UIPasteboard.general.string = code
                                IOSHaptics.light()
                                onCopy?("Code copié")
                            } label: {
                                Label("Copier", systemImage: "doc.on.doc")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(theme.accent)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.06))

                        ScrollView(.horizontal, showsIndicators: true) {
                            Text(code)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(theme.borderColor(for: .dark), lineWidth: 0.6)
                    )

                case .table(let headers, let rows):
                    ScrollView(.horizontal, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 0) {
                                ForEach(Array(headers.enumerated()), id: \.offset) { _, h in
                                    Text(h)
                                        .font(.caption.weight(.bold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .frame(minWidth: 96, alignment: .leading)
                                }
                            }
                            .background(theme.accent.opacity(0.14))

                            ForEach(Array(rows.enumerated()), id: \.offset) { rIdx, row in
                                Divider().opacity(0.3)
                                HStack(spacing: 0) {
                                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                        Text(cell)
                                            .font(.caption)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .frame(minWidth: 96, alignment: .leading)
                                    }
                                }
                                .background(rIdx % 2 == 1 ? Color.primary.opacity(0.025) : Color.clear)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(theme.borderColor(for: .dark), lineWidth: 0.6)
                        )
                    }

                case .immichGallery(let cards):
                    ImmichGalleryGridView(
                        cards: cards,
                        baseURL: baseURL,
                        authToken: authToken
                    ) { card in
                        selectedImmichCard = card
                    }
                }
            }

            if !referencedArtifacts.isEmpty, let onOpenArtifact {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(referencedArtifacts.prefix(4), id: \.self) { name in
                        Button {
                            onOpenArtifact(name)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: iconForFile(name))
                                    .foregroundStyle(theme.accent)
                                Text(name)
                                    .font(.caption.weight(.semibold).monospaced())
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "eye")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .sheet(item: $selectedImmichCard) { card in
            ImmichMediaSheet(card: card, baseURL: baseURL, authToken: authToken)
                .environmentObject(theme)
        }
    }

    private func inlineMarkdown(_ raw: String) -> AttributedString {
        (try? AttributedString(markdown: raw, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(raw)
    }

    private func iconForFile(_ name: String) -> String {
        switch URL(fileURLWithPath: name).pathExtension.lowercased() {
        case "pdf": return "doc.richtext.fill"
        case "png", "jpg", "jpeg", "webp": return "photo.fill"
        case "csv": return "tablecells.fill"
        case "mp3", "m4a", "wav": return "waveform"
        case "swift", "py", "json": return "chevron.left.forwardslash.chevron.right"
        default: return "doc.text.fill"
        }
    }
}

// MARK: - Live Multi-Step Agent Plan Strip

struct AgentPlanStrip: View {
    @EnvironmentObject private var theme: IOSThemeStore
    let steps: [AgentPlanStepDTO]
    @State private var expanded = false

    private var doneCount: Int { steps.filter { $0.status == "done" }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checklist")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accent)
                    Text("Plan d'action · \(doneCount)/\(steps.count)")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    ProgressView(value: Double(doneCount), total: Double(max(1, steps.count)))
                        .tint(theme.accent)
                        .frame(width: 60)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(steps) { step in
                        HStack(spacing: 8) {
                            stepIcon(step.status)
                            Text(ToolHumanizer.describe(pattern: step.title).title)
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                            Spacer()
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .iosGlassCard(cornerRadius: 14)
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    @ViewBuilder
    private func stepIcon(_ status: String) -> some View {
        switch status {
        case "done":
            Image(systemName: "checkmark.circle.fill").font(.caption2).foregroundStyle(IOSTheme.statusOK)
        case "failed":
            Image(systemName: "xmark.circle.fill").font(.caption2).foregroundStyle(IOSTheme.statusError)
        case "running":
            ProgressView().controlSize(.mini)
        default:
            Circle().strokeBorder(.secondary, lineWidth: 1).frame(width: 10, height: 10)
        }
    }
}

// MARK: - Artifacts Vault Sheet + Native QuickLook Preview

struct ArtifactsVaultSheet: View {
    @EnvironmentObject private var theme: IOSThemeStore
    @ObservedObject var connection: ConnectionManager
    @Environment(\.dismiss) private var dismiss

    @State private var artifacts: [ArtifactDTO] = []
    @State private var previewURL: URL?
    @State private var errorMsg: String?
    @State private var isLoading = false

    var body: some View {
        NavigationStack {
            List {
                if let errorMsg {
                    Text(errorMsg).font(.caption).foregroundStyle(IOSTheme.statusError)
                }
                if artifacts.isEmpty && !isLoading {
                    ContentUnavailableView(
                        "Aucun artifact",
                        systemImage: "doc.richtext",
                        description: Text("Les fichiers envoyés depuis l'iPhone ou générés sur le Mac apparaîtront ici avec aperçu QuickLook.")
                    )
                } else {
                    ForEach(artifacts) { item in
                        Button {
                            Task { await openPreview(item) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "doc.fill")
                                    .foregroundStyle(theme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("\(ByteCountFormatter.string(fromByteCount: Int64(item.sizeBytes), countStyle: .file)) · \(item.modifiedAt.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "eye")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Artifacts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task { await load() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task { await load() }
            .refreshable { await load() }
            .sheet(item: Binding(
                get: { previewURL.map { IdentifiableURL(url: $0) } },
                set: { if $0 == nil { previewURL = nil } }
            )) { item in
                QuickLookSheet(url: item.url)
            }
        }
    }

    private func load() async {
        guard let client = connection.client else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            artifacts = try await client.fetchArtifacts()
            errorMsg = nil
        } catch {
            if !ChatViewModel.isCancellationError(error) {
                errorMsg = error.localizedDescription
            }
        }
    }

    private func openPreview(_ item: ArtifactDTO) async {
        guard let client = connection.client else { return }
        do {
            let data = try await client.downloadArtifactData(name: item.name)
            let local = FileManager.default.temporaryDirectory.appendingPathComponent(item.name)
            try data.write(to: local, options: .atomic)
            previewURL = local
        } catch {
            errorMsg = error.localizedDescription
        }
    }
}

struct IdentifiableURL: Identifiable {
    let id = UUID()
    let url: URL
}

struct QuickLookSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UINavigationController {
        let ql = QLPreviewController()
        ql.dataSource = context.coordinator
        return UINavigationController(rootViewController: ql)
    }

    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

// MARK: - Immich Gallery Grid & Lightbox Video Player

@MainActor
private final class ImmichThumbMemoryCache {
    static let shared = NSCache<NSString, UIImage>()
}

private func formatImmichTimecode(_ seconds: Double?) -> String {
    guard let s = seconds, s.isFinite, s >= 0 else { return "" }
    let total = Int(s)
    return String(format: "%02d:%02d", total / 60, total % 60)
}

struct ImmichGalleryGridView: View {
    @EnvironmentObject private var theme: IOSThemeStore
    let cards: [ImmichMediaCardDTO]
    let baseURL: String
    let authToken: String
    let onSelect: (ImmichMediaCardDTO) -> Void

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(cards) { card in
                Button {
                    IOSHaptics.light()
                    onSelect(card)
                } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        ZStack(alignment: .topTrailing) {
                            ImmichAuthThumbView(
                                assetId: card.id,
                                baseURL: baseURL,
                                authToken: authToken
                            )
                            .frame(height: 112)
                            .frame(maxWidth: .infinity)
                            .clipped()

                            if card.isVideo {
                                let tc = formatImmichTimecode(card.timecode)
                                HStack(spacing: 3) {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 8))
                                    Text(tc.isEmpty ? "VIDEO" : tc)
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color.black.opacity(0.72), in: Capsule())
                                .padding(6)
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            let meta = [card.date, card.city].filter { !$0.isEmpty }.joined(separator: " · ")
                            if !meta.isEmpty {
                                Text(meta)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            if !card.caption.isEmpty {
                                Text(card.caption)
                                    .font(.caption2)
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        .padding(7)
                    }
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(theme.borderColor(for: .dark), lineWidth: 0.6)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }
}

struct ImmichAuthThumbView: View {
    let assetId: String
    let baseURL: String
    let authToken: String
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Color(uiColor: .tertiarySystemGroupedBackground)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if failed {
                Image(systemName: "photo")
                    .foregroundStyle(.tertiary)
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .task(id: assetId) {
            if let cached = ImmichThumbMemoryCache.shared.object(forKey: assetId as NSString) {
                image = cached
                return
            }
            let cleanBase = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !cleanBase.isEmpty,
                  let url = URL(string: "\(cleanBase)/api/immich/thumb/\(assetId)") else {
                failed = true
                return
            }
            var req = URLRequest(url: url)
            if !authToken.isEmpty {
                req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
            }
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                if let http = resp as? HTTPURLResponse, http.statusCode == 200,
                   let ui = UIImage(data: data) {
                    ImmichThumbMemoryCache.shared.setObject(ui, forKey: assetId as NSString)
                    image = ui
                } else {
                    failed = true
                }
            } catch {
                failed = true
            }
        }
    }
}

struct ImmichMediaSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var theme: IOSThemeStore
    let card: ImmichMediaCardDTO
    let baseURL: String
    let authToken: String
    @State private var player: AVPlayer?
    @State private var videoError: String?
    @State private var reloadToken = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                ZStack {
                    Color.black
                    if card.isVideo {
                        if let player {
                            VideoPlayer(player: player)
                        } else if let videoError {
                            VStack(spacing: 10) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.title2)
                                    .foregroundStyle(.orange)
                                Text(videoError)
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.9))
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 20)
                                Button("Réessayer") {
                                    self.videoError = nil
                                    reloadToken += 1
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(theme.accent)
                            }
                        } else {
                            ProgressView().tint(.white)
                        }
                    } else {
                        ImmichAuthThumbView(
                            assetId: card.id,
                            baseURL: baseURL,
                            authToken: authToken
                        )
                        .aspectRatio(contentMode: .fit)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 12)

                VStack(alignment: .leading, spacing: 6) {
                    let meta = [card.date, card.city].filter { !$0.isEmpty }.joined(separator: " · ")
                    let tc = card.isVideo ? formatImmichTimecode(card.timecode) : ""
                    if !meta.isEmpty || !tc.isEmpty {
                        Text([meta, tc.isEmpty ? "" : "Vidéo à \(tc)"].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    if !card.caption.isEmpty {
                        Text(card.caption)
                            .font(.subheadline)
                    }
                    if !card.snippet.isEmpty {
                        Text(card.snippet)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let url = URL(string: card.immichUrl), !card.immichUrl.isEmpty {
                        Button {
                            openURL(url)
                        } label: {
                            Label("Ouvrir dans Immich", systemImage: "arrow.up.right.square")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(theme.accent)
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .navigationTitle(card.isVideo ? "Souvenir vidéo" : "Souvenir photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fermer") { dismiss() }
                }
            }
        }
        .task(id: "\(card.id)-\(reloadToken)") {
            guard card.isVideo else { return }
            await loadVideoWithTicket()
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
    }

    @MainActor
    private func loadVideoWithTicket() async {
        videoError = nil
        let cleanBase = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanBase.isEmpty,
              let ticketURL = URL(string: "\(cleanBase)/api/immich/ticket/\(card.id)") else {
            videoError = "Adresse du serveur MOX invalide."
            return
        }
        var req = URLRequest(url: ticketURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        if !authToken.isEmpty {
            req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        }
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                videoError = "Réponse invalide du serveur."
                return
            }
            guard http.statusCode == 200 else {
                videoError = "Impossible d'autoriser la vidéo (HTTP \(http.statusCode))."
                return
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let ticket = json["ticket"] as? String, !ticket.isEmpty,
                  let videoURL = URL(string: "\(cleanBase)/api/immich/video/\(card.id).mp4?ticket=\(ticket)") else {
                videoError = "Ticket vidéo invalide."
                return
            }
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            let p = AVPlayer(url: videoURL)
            player = p
            if let tc = card.timecode, tc.isFinite, tc > 0 {
                await p.seek(
                    to: CMTime(seconds: tc, preferredTimescale: 600),
                    toleranceBefore: .zero,
                    toleranceAfter: .zero
                )
            }
            p.play()
        } catch is CancellationError {
            return
        } catch {
            if !ChatViewModel.isCancellationError(error) {
                videoError = "Lecture vidéo impossible : \(error.localizedDescription)"
            }
        }
    }
}
