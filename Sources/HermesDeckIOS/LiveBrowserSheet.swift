import HermesDeckCore
import SwiftUI
import UIKit

struct LiveBrowserSheet: View {
    @EnvironmentObject private var theme: IOSThemeStore
    @ObservedObject var connection: ConnectionManager
    @Environment(\.dismiss) private var dismiss

    @State private var urlInput = "https://example.com"
    @State private var status = LiveBrowserStatusDTO()
    @State private var screenshot: UIImage?
    @State private var isLoading = false
    @State private var errorMsg: String?
    @FocusState private var isURLFocused: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                IOSAmbientBackdrop()

                VStack(spacing: 12) {
                    HStack(spacing: 8) {
                        TextField("URL (ex: https://example.com)", text: $urlInput)
                            .focused($isURLFocused)
                            .textFieldStyle(.plain)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .iosGlassCard(cornerRadius: 12)
                            .onSubmit {
                                isURLFocused = false
                                Task { await navigate() }
                            }

                        if isURLFocused {
                            Button {
                                isURLFocused = false
                            } label: {
                                Image(systemName: "keyboard.chevron.compact.down")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 34, height: 34)
                                    .iosGlassCard(cornerRadius: 17)
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            isURLFocused = false
                            Task { await navigate() }
                        } label: {
                            Image(systemName: "arrow.right.circle.fill")
                                .font(.title2)
                                .foregroundStyle(theme.accent)
                        }
                        .disabled(isLoading)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 8)

                if status.running {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(status.pausedForUser ? IOSTheme.statusWarn : IOSTheme.statusOK)
                            .frame(width: 8, height: 8)
                        Text(status.title.isEmpty ? status.url : status.title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Spacer()
                        Text(status.pausedForUser ? "Main utilisateur" : "Agent actif")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(status.pausedForUser ? IOSTheme.statusWarn : IOSTheme.statusOK)
                    }
                    .padding(.horizontal, 16)
                }

                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemGroupedBackground))

                    if let screenshot {
                        Image(uiImage: screenshot)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    } else if isLoading {
                        VStack(spacing: 10) {
                            ProgressView()
                            Text("Chargement dans Chromium isolé…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "globe")
                                .font(.system(size: 40))
                                .foregroundStyle(theme.accent.opacity(0.75))
                            Text("Navigateur isolé sur le Mac")
                                .font(.headline)
                            Text("Saisis une URL pour observer en direct le rendu sandboxé sans toucher à ton navigateur personnel.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 28)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 14)

                if let errorMsg {
                    Text(errorMsg)
                        .font(.caption)
                        .foregroundStyle(IOSTheme.statusError)
                        .padding(.horizontal, 16)
                }

                HStack(spacing: 10) {
                    controlBtn("arrow.left", label: "Retour") { await runAction("back") }
                    controlBtn("arrow.clockwise", label: "Recharger") { await runAction("reload") }
                    controlBtn(
                        status.pausedForUser ? "play.fill" : "hand.raised.fill",
                        label: status.pausedForUser ? "Reprendre" : "Prendre la main",
                        tint: IOSTheme.statusWarn
                    ) {
                        await runAction(status.pausedForUser ? "resume" : "pause")
                    }
                    controlBtn("xmark.circle", label: "Fermer", tint: IOSTheme.statusError) {
                        await runAction("close")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
                }
            }
            .navigationTitle("Live Browser")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { dismiss() }
                }
            }
            .task {
                await refreshStatusAndFrame()
            }
        }
    }

    private func controlBtn(_ icon: String, label: String, tint: Color? = nil, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.subheadline.weight(.semibold))
                Text(label).font(.caption2).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .foregroundStyle(tint ?? .primary)
        }
        .buttonStyle(.plain)
        .iosGlassCard(cornerRadius: 12, tint: tint)
    }

    private func navigate() async {
        guard let client = connection.client else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            status = try await client.navigateBrowser(url: urlInput)
            if status.hasScreenshot {
                let data = try await client.fetchBrowserScreenshot()
                screenshot = UIImage(data: data)
            }
            errorMsg = nil
        } catch {
            if !ChatViewModel.isCancellationError(error) {
                errorMsg = error.localizedDescription
            }
        }
    }

    private func runAction(_ name: String) async {
        guard let client = connection.client else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            status = try await client.browserAction(LiveBrowserActionRequest(action: name))
            if name == "close" {
                screenshot = nil
            } else if status.hasScreenshot {
                let data = try await client.fetchBrowserScreenshot()
                screenshot = UIImage(data: data)
            }
            errorMsg = nil
        } catch {
            if !ChatViewModel.isCancellationError(error) {
                errorMsg = error.localizedDescription
            }
        }
    }

    private func refreshStatusAndFrame() async {
        guard let client = connection.client else { return }
        if let st = try? await client.fetchBrowserStatus() {
            status = st
            if !st.url.isEmpty { urlInput = st.url }
            if st.hasScreenshot, let d = try? await client.fetchBrowserScreenshot() {
                screenshot = UIImage(data: d)
            }
        }
    }
}
