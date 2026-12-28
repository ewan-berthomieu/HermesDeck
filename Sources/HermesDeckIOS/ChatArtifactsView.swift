import HermesDeckCore
import QuickLook
import SwiftUI
import UIKit

// MARK: - Rich Markdown Renderer (Prose, Code Blocks, Scrollable Tables & Artifact Cards)

struct MarkdownMessageView: View {
    @EnvironmentObject private var theme: IOSThemeStore
    let text: String
    var onCopy: ((String) -> Void)? = nil
    var onOpenArtifact: ((String) -> Void)? = nil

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
