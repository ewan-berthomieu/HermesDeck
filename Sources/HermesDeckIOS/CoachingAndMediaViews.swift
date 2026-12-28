import HermesDeckCore
import PhotosUI
import SwiftUI
import UIKit

// MARK: - Coaching & Vie (KPI Dashboard, scannable en 2 secondes)

struct CoachingHubSheet: View {
    @EnvironmentObject private var theme: IOSThemeStore
    @ObservedObject var connection: ConnectionManager
    var embedded: Bool = false
    var onAskHermes: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var summary = CoachingSummaryDTO()
    @State private var isLoading = false
    @State private var showAllInvoices = false
    @State private var copiedHint: String?

    var body: some View {
        if embedded {
            coachingScroll
                .task { await load() }
                .refreshable { await load() }
        } else {
            NavigationStack {
                ZStack {
                    IOSAmbientBackdrop()
                    coachingScroll
                }
                .navigationTitle("Coaching & Vie")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Fermer") { dismiss() }
                    }
                }
                .task { await load() }
                .refreshable { await load() }
            }
        }
    }

    private var coachingScroll: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    kpiCard("Activité", value: "\(summary.healthEntries.count)", icon: "figure.walk", color: theme.accent)
                    kpiCard("Factures", value: "\(summary.invoices.count)", icon: "doc.text.fill", color: theme.secondaryAccent)
                    kpiCard("Veille", value: "\(summary.wishlistItems.count)", icon: "tag.fill", color: theme.accent)
                }

                if let copiedHint {
                    Label(copiedHint, systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .iosGlassPill(tint: theme.accent)
                }

                Button {
                    onAskHermes("Fais-moi un bilan court et concret (bullet points) de mon activité récente, de mes factures/budget et de ma veille wishlist.")
                    if !embedded { dismiss() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                        Text("Bilan express avec Nova")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Image(systemName: "arrow.right")
                            .font(.caption.weight(.bold))
                    }
                    .foregroundStyle(theme.onAccent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader("Santé & Activité", icon: "heart.fill", color: theme.accent)

                    if summary.healthEntries.isEmpty {
                        HStack(spacing: 10) {
                            Image(systemName: "figure.run.circle")
                                .font(.title2)
                                .foregroundStyle(theme.accent.opacity(0.6))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Aucune donnée récente")
                                    .font(.subheadline.weight(.semibold))
                                Text("Active le Raccourci Apple Santé pour synchroniser pas, sommeil et BPM.")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        ForEach(summary.healthEntries.prefix(3)) { m in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.subject).font(.caption.weight(.semibold)).lineLimit(1)
                                Text(m.content).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(9)
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }

                    Button {
                        UIPasteboard.general.string = "\(connection.baseURL)/api/health/sync"
                        copiedHint = "Lien Apple Santé copié"
                        IOSHaptics.light()
                        Task {
                            try? await Task.sleep(for: .seconds(2.2))
                            if copiedHint == "Lien Apple Santé copié" { copiedHint = nil }
                        }
                    } label: {
                        Label("Raccourci Apple Santé", systemImage: "doc.on.doc")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.accent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .iosGlassPill(tint: theme.accent)
                    }
                    .buttonStyle(.plain)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .iosGlassCard()

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        sectionHeader("Factures & Budget", icon: "doc.text.fill", color: theme.secondaryAccent)
                        Spacer()
                        if summary.invoices.count > 4 {
                            Button(showAllInvoices ? "Réduire" : "Tout voir (\(summary.invoices.count))") {
                                withAnimation(.easeInOut(duration: 0.18)) { showAllInvoices.toggle() }
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(theme.secondaryAccent)
                        }
                    }

                    if summary.invoices.isEmpty && summary.budgetNotes.isEmpty {
                        Text("Aucune facture récente trouvée.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        let visible = showAllInvoices ? summary.invoices : Array(summary.invoices.prefix(4))
                        ForEach(visible, id: \.self) { file in
                            let fmt = Humanizer.formatInvoiceFilename(file)
                            HStack(spacing: 10) {
                                Text(fmt.ext)
                                    .font(.caption2.weight(.bold).monospaced())
                                    .foregroundStyle(theme.secondaryAccent)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 4)
                                    .background(theme.secondaryAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                Text(fmt.title).font(.caption.weight(.medium)).lineLimit(1)
                                Spacer()
                                if !fmt.dateLabel.isEmpty {
                                    Text(fmt.dateLabel).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .iosGlassCard()

                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader("Wishlist & Veille", icon: "tag.fill", color: theme.accent)

                    if summary.wishlistItems.isEmpty && summary.wishlistAlerts.isEmpty {
                        Text("Aucun produit surveillé actuellement.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(summary.wishlistItems.prefix(6), id: \.self) { item in
                            let parsed = Humanizer.formatWishlistEntry(item)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(parsed.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                                Text(parsed.status)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(theme.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .iosGlassPill(tint: theme.accent)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        ForEach(summary.wishlistAlerts.prefix(3)) { alert in
                            HStack(spacing: 8) {
                                Image(systemName: "bell.badge.fill").font(.caption).foregroundStyle(theme.accent)
                                Text(alert.title).font(.caption.weight(.medium)).lineLimit(1)
                                Spacer()
                            }
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .iosGlassCard()
            }
            .padding(16)
        }
    }

    private func kpiCard(_ label: String, value: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: icon).font(.caption.weight(.semibold)).foregroundStyle(color)
            Text(value).font(.title2.weight(.bold).monospacedDigit())
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .iosGlassCard(cornerRadius: 15)
    }

    private func sectionHeader(_ title: String, icon: String, color: Color) -> some View {
        Label(title, systemImage: icon).font(.subheadline.weight(.semibold)).foregroundStyle(color)
    }

    private func load() async {
        guard let client = connection.client else { return }
        isLoading = true
        defer { isLoading = false }
        if let res = try? await client.fetchCoachingSummary() {
            summary = res
        }
    }
}

// MARK: - Studio Média (Créer + Retoucher + Mode Ultra Libre Auto-Swap)

struct MediaStudioSheet: View {
    @EnvironmentObject private var theme: IOSThemeStore
    @ObservedObject var connection: ConnectionManager
    var onAttachImage: ((UIImage) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var status = MediaStatusDTO()
    @State private var mode = "generate" // "generate" | "edit"
    @State private var tier = "fast"     // "fast" | "ultra"
    @State private var prompt = ""
    @State private var selectedRatio = "square"
    @State private var selectedSteps = 6
    @State private var editStrength: Double = 0.60
    @State private var sourceImage: UIImage?
    @State private var showPhotoPicker = false
    @State private var showCamera = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var generating = false
    @State private var restoringLLM = false
    @State private var generatedImage: UIImage?
    @State private var message: String?
    @State private var savedToPhotos = false
    @FocusState private var isPromptFocused: Bool

    private let createStyles = [
        ("Photoréaliste", "photorealistic, ultra detailed, natural lighting"),
        ("Cinématique", "cinematic film still, moody lighting, 35mm"),
        ("Minimaliste", "minimalist aesthetic, clean composition, studio"),
        ("Illustration", "digital illustration, crisp lines, vibrant colors"),
    ]

    private let editChips = [
        "Enlève l'arrière-plan",
        "Lumière coucher de soleil",
        "Style cinéma de nuit",
        "Améliore la netteté",
    ]

    private var dimensions: (Int, Int) {
        switch selectedRatio {
        case "portrait": return (576, 896)
        case "landscape": return (896, 576)
        case "fast": return (512, 512)
        default: return (768, 768)
        }
    }

    private var canRun: Bool {
        let hasPrompt = !prompt.trimmingCharacters(in: .whitespaces).isEmpty
        let hasEngine = (tier == "ultra") ? status.ultraAvailable : status.available
        let hasSource = (mode == "generate") || (sourceImage != nil)
        return hasEngine && hasPrompt && hasSource && !generating
    }

    private var tierLabelUltra: String {
        status.ultraAvailable ? "Ultra Libre" : "Ultra (indispo)"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                IOSAmbientBackdrop()

                ScrollView {
                    VStack(spacing: 13) {
                        HStack(spacing: 6) {
                            Image(systemName: "clock.badge.xmark")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(theme.accent)
                            Text("Outil ponctuel · Aucun historique enregistré")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .iosGlassPill(tint: theme.accent)

                        Picker("Mode", selection: $mode) {
                            Text("Créer").tag("generate")
                            Text("Retoucher").tag("edit")
                        }
                        .pickerStyle(.segmented)

                        Picker("Puissance", selection: $tier) {
                            Text("Rapide (5 s)").tag("fast")
                            Text(tierLabelUltra).tag("ultra")
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: tier) { _, val in
                            selectedSteps = (val == "ultra") ? 8 : 6
                        }

                        if status.glimmerPaused {
                            glimmerPausedBanner
                        } else if tier == "ultra" {
                            ultraInfoBanner
                        }

                        if mode == "edit" {
                            sourceImageCard
                        }

                        promptCard

                        Picker("Format", selection: $selectedRatio) {
                            Text("Carré").tag("square")
                            Text("Portrait").tag("portrait")
                            Text("Paysage").tag("landscape")
                            Text("Rapide").tag("fast")
                        }
                        .pickerStyle(.segmented)
                        .padding(10)
                        .iosGlassCard(cornerRadius: 14)

                        generateActionButton

                        if let message {
                            Text(message)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }

                        if let generatedImage {
                            resultCard(generatedImage)
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Studio Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer & effacer") {
                        generatedImage = nil
                        sourceImage = nil
                        prompt = ""
                        message = nil
                        dismiss()
                    }
                }
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItem, matching: .images)
            .onChange(of: selectedPhotoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        sourceImage = img
                    }
                    selectedPhotoItem = nil
                }
            }
            .sheet(isPresented: $showCamera) {
                ImageCameraPicker { img in
                    sourceImage = img
                }
                .ignoresSafeArea()
            }
            .task {
                await refreshStatus()
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(4))
                    if status.glimmerPaused {
                        await refreshStatus()
                    }
                }
            }
        }
    }

    private var glimmerPausedBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "pause.circle.fill")
                .foregroundStyle(IOSTheme.statusWarn)
            VStack(alignment: .leading, spacing: 1) {
                Text("Muse Glimmer en pause")
                    .font(.caption.weight(.semibold))
                Text("Reprise auto dans \(status.graceSecondsRemaining) s")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                Task { await restoreGlimmer() }
            } label: {
                if restoringLLM {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Relancer")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(IOSTheme.statusWarn)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .iosGlassPill(tint: IOSTheme.statusWarn)
                }
            }
            .buttonStyle(.plain)
            .disabled(restoringLLM)
        }
        .padding(11)
        .iosGlassCard(cornerRadius: 14, tint: IOSTheme.statusWarn)
    }

    private var ultraInfoBanner: some View {
        HStack(spacing: 9) {
            Image(systemName: "flame.fill").foregroundStyle(theme.secondaryAccent)
            Text(status.ultraAvailable
                 ? "Qwen-Image-2.1 8-bit libre · décharge puis relance Glimmer automatiquement"
                 : "Modèle Ultra non encore téléchargé sur le Mac.")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(10)
        .iosGlassCard(cornerRadius: 14, tint: theme.secondaryAccent)
    }

    private var sourceImageCard: some View {
        VStack(spacing: 10) {
            if let src = sourceImage {
                ZStack(alignment: .topTrailing) {
                    Image(uiImage: src)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 200)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Button {
                        sourceImage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.white)
                            .shadow(radius: 4)
                            .padding(8)
                    }
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "photo.badge.plus")
                        .font(.largeTitle)
                        .foregroundStyle(theme.accent.opacity(0.75))
                    Text("Choisis une photo à retoucher")
                        .font(.caption.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            }

            HStack(spacing: 8) {
                Button { showPhotoPicker = true } label: {
                    Label("Photos", systemImage: "photo")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .iosGlassPill(tint: theme.secondaryAccent)

                Button { showCamera = true } label: {
                    Label("Caméra", systemImage: "camera")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .iosGlassPill(tint: theme.accent)
            }

            if tier == "fast" {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Intensité de transformation")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int(editStrength * 100))%")
                            .font(.caption2.monospacedDigit().weight(.bold))
                    }
                    Slider(value: $editStrength, in: 0.25...0.90, step: 0.05)
                        .tint(theme.accent)
                }
            }
        }
        .padding(12)
        .iosGlassCard(cornerRadius: 16)
    }

    private var promptCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(mode == "edit" ? "Que veux-tu modifier ?" : "Description")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if isPromptFocused {
                    Button {
                        isPromptFocused = false
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            TextField(
                mode == "edit"
                    ? "Ex : enlève la personne derrière, lumière dorée…"
                    : "Décris librement l'image à créer…",
                text: $prompt,
                axis: .vertical
            )
            .focused($isPromptFocused)
            .lineLimit(3...6)
            .textFieldStyle(.plain)
            .font(.body)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    if mode == "edit" {
                        ForEach(editChips, id: \.self) { chip in
                            Button {
                                prompt = chip
                                IOSHaptics.light()
                            } label: {
                                Text(chip)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .iosGlassPill(tint: theme.secondaryAccent)
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        ForEach(createStyles, id: \.0) { label, suffix in
                            Button {
                                if prompt.trimmingCharacters(in: .whitespaces).isEmpty {
                                    prompt = suffix
                                } else if !prompt.lowercased().contains(label.lowercased()) {
                                    prompt += ", \(suffix)"
                                }
                                IOSHaptics.light()
                            } label: {
                                Text(label)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .iosGlassPill(tint: theme.secondaryAccent)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(14)
        .iosGlassCard(cornerRadius: 18)
    }

    private var generateActionButton: some View {
        let tintColor = canRun ? (tier == "ultra" ? theme.secondaryAccent : theme.accent) : Color.secondary.opacity(0.6)
        let title = generating
            ? (tier == "ultra" ? "Mode Ultra sur M5 Pro…" : "Création sur M5 Pro…")
            : (mode == "edit" ? "Retoucher la photo" : "Générer l'image")
        return Button {
            isPromptFocused = false
            Task { await generate() }
        } label: {
            HStack(spacing: 8) {
                if generating {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: mode == "edit" ? "slider.horizontal.below.rectangle" : "wand.and.stars")
                }
                Text(title).font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .foregroundStyle(.white)
            .background(tintColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!canRun)
    }

    private func resultCard(_ image: UIImage) -> some View {
        VStack(spacing: 10) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            HStack(spacing: 7) {
                Button {
                    UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                    savedToPhotos = true
                    IOSHaptics.success()
                } label: {
                    Label(savedToPhotos ? "OK" : "Photos", systemImage: savedToPhotos ? "checkmark" : "square.and.arrow.down")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .iosGlassPill(tint: IOSTheme.statusOK)

                Button {
                    sourceImage = image
                    mode = "edit"
                    IOSHaptics.light()
                } label: {
                    Label("Retoucher", systemImage: "wand.and.stars")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .iosGlassPill(tint: theme.secondaryAccent)

                Button {
                    generatedImage = nil
                    sourceImage = nil
                    prompt = ""
                    message = nil
                    dismiss()
                } label: {
                    Image(systemName: "trash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(IOSTheme.statusError)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .iosGlassPill(tint: IOSTheme.statusError)
                .accessibilityLabel("Effacer et fermer")

                ShareLink(item: Image(uiImage: image), preview: SharePreview("Image Nova", image: Image(uiImage: image))) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                }
                .iosGlassPill(tint: theme.secondaryAccent)

                if let onAttachImage {
                    Button {
                        onAttachImage(image)
                        dismiss()
                    } label: {
                        Image(systemName: "paperplane.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(theme.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .iosGlassCard(cornerRadius: 18)
    }

    private func refreshStatus() async {
        if let st = try? await connection.client?.fetchMediaStatus() {
            status = st
        }
    }

    private func restoreGlimmer() async {
        guard let client = connection.client else { return }
        restoringLLM = true
        defer { restoringLLM = false }
        if let res = try? await client.restoreMediaLLM() {
            message = res.message
            await refreshStatus()
            IOSHaptics.success()
        }
    }

    private func encodeForEdit(_ image: UIImage) -> String? {
        let maxDim: CGFloat = 1024
        let size = image.size
        let scale = min(1.0, maxDim / max(size.width, size.height))
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: target)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.85)?.base64EncodedString()
    }

    private func generate() async {
        guard let client = connection.client else { return }
        generating = true
        savedToPhotos = false
        message = nil
        defer { generating = false }

        let (w, h) = dimensions
        let encodedSrc = (mode == "edit") ? sourceImage.flatMap { encodeForEdit($0) } : nil
        do {
            let res = try await client.generateMedia(MediaGenerateRequest(
                prompt: prompt,
                width: w,
                height: h,
                steps: selectedSteps,
                mode: mode,
                tier: tier,
                inputImageBase64: encodedSrc,
                imageStrength: mode == "edit" ? editStrength : nil
            ))
            message = res.message
            await refreshStatus()
            if let b64 = res.imageBase64, let data = Data(base64Encoded: b64), let img = UIImage(data: data) {
                generatedImage = img
                IOSHaptics.success()
            } else if let art = res.artifact {
                let data = try await client.downloadArtifactData(name: art.name)
                generatedImage = UIImage(data: data)
                IOSHaptics.success()
            } else {
                IOSHaptics.error()
            }
        } catch {
            message = error.localizedDescription
            await refreshStatus()
            IOSHaptics.error()
        }
    }
}

// MARK: - Create Routine Sheet (Crons en langage naturel)

struct CreateRoutineSheet: View {
    var onCreate: (RoutineCreateRequest) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var selectedPreset = "0 8 * * *"
    @State private var customSchedule = "0 8 * * *"
    @State private var prompt = ""

    private let presets: [(label: String, expr: String)] = [
        ("Matin 8h", "0 8 * * *"),
        ("Soir 20h", "0 20 * * *"),
        ("Dimanche 19h", "0 19 * * 0"),
        ("Toutes les heures", "every 60m"),
        ("Personnalisé", "custom"),
    ]

    var body: some View {
        NavigationStack {
            Form {
                TextField("Nom (ex: Point ESGI dimanche)", text: $name)

                Picker("Fréquence", selection: $selectedPreset) {
                    ForEach(presets, id: \.expr) { p in
                        Text(p.label).tag(p.expr)
                    }
                }
                .onChange(of: selectedPreset) { _, val in
                    if val != "custom" { customSchedule = val }
                }

                if selectedPreset == "custom" {
                    TextField("Cron (ex: 30 7 * * 1-5 ou every 30m)", text: $customSchedule)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }

                Section("Consigne à Hermes") {
                    TextEditor(text: $prompt)
                        .frame(minHeight: 110)
                }
            }
            .navigationTitle("Nouvelle Routine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Créer") {
                        onCreate(RoutineCreateRequest(
                            name: name,
                            schedule: customSchedule,
                            prompt: prompt,
                            enabled: true
                        ))
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || prompt.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
