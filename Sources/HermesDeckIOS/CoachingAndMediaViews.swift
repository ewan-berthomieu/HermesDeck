import HermesDeckCore
import SwiftUI
import UIKit

// MARK: - Coaching & Vie (KPI Dashboard, scannable en 2 secondes)

struct CoachingHubSheet: View {
    @ObservedObject var connection: ConnectionManager
    var onAskHermes: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var summary = CoachingSummaryDTO()
    @State private var isLoading = false
    @State private var showAllInvoices = false
    @State private var copiedHint: String?

    var body: some View {
        NavigationStack {
            ZStack {
                IOSAmbientBackdrop()

                ScrollView {
                    VStack(spacing: 14) {
                        // Top 3 KPI strip
                        HStack(spacing: 10) {
                            kpiCard("Activité", value: "\(summary.healthEntries.count)", icon: "figure.walk", color: IOSTheme.statusOK)
                            kpiCard("Factures", value: "\(summary.invoices.count)", icon: "doc.text.fill", color: IOSTheme.secondaryAccent)
                            kpiCard("Veille", value: "\(summary.wishlistItems.count)", icon: "tag.fill", color: .pink)
                        }

                        if let copiedHint {
                            Label(copiedHint, systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(IOSTheme.statusOK)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .iosGlassPill(tint: IOSTheme.statusOK)
                        }

                        // Primary CTA straight into Agent chat
                        Button {
                            onAskHermes("Fais-moi un bilan court et concret (bullet points) de mon activité récente, de mes factures/budget et de ma veille wishlist.")
                            dismiss()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "sparkles")
                                Text("Bilan express avec Hermes")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Image(systemName: "arrow.right")
                                    .font(.caption.weight(.bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 13)
                            .background(IOSTheme.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)

                        // Santé & Activité card
                        VStack(alignment: .leading, spacing: 10) {
                            sectionHeader("Santé & Activité", icon: "heart.fill", color: IOSTheme.statusOK)

                            if summary.healthEntries.isEmpty {
                                HStack(spacing: 10) {
                                    Image(systemName: "figure.run.circle")
                                        .font(.title2)
                                        .foregroundStyle(IOSTheme.statusOK.opacity(0.6))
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
                                        Text(m.subject)
                                            .font(.caption.weight(.semibold))
                                            .lineLimit(1)
                                        Text(m.content)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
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
                                    .foregroundStyle(IOSTheme.statusOK)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .iosGlassPill(tint: IOSTheme.statusOK)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .iosGlassCard()

                        // Factures récentes card
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                sectionHeader("Factures & Budget", icon: "doc.text.fill", color: IOSTheme.secondaryAccent)
                                Spacer()
                                if summary.invoices.count > 4 {
                                    Button(showAllInvoices ? "Réduire" : "Tout voir (\(summary.invoices.count))") {
                                        withAnimation(.easeInOut(duration: 0.18)) {
                                            showAllInvoices.toggle()
                                        }
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(IOSTheme.secondaryAccent)
                                }
                            }

                            if summary.invoices.isEmpty && summary.budgetNotes.isEmpty {
                                Text("Aucune facture récente trouvée.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                let visible = showAllInvoices ? summary.invoices : Array(summary.invoices.prefix(4))
                                ForEach(visible, id: \.self) { file in
                                    let fmt = Humanizer.formatInvoiceFilename(file)
                                    HStack(spacing: 10) {
                                        Text(fmt.ext)
                                            .font(.caption2.weight(.bold).monospaced())
                                            .foregroundStyle(IOSTheme.secondaryAccent)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 4)
                                            .background(IOSTheme.secondaryAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                        Text(fmt.title)
                                            .font(.caption.weight(.medium))
                                            .lineLimit(1)
                                        Spacer()
                                        if !fmt.dateLabel.isEmpty {
                                            Text(fmt.dateLabel)
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .iosGlassCard()

                        // Wishlist & Bons Plans card
                        VStack(alignment: .leading, spacing: 10) {
                            sectionHeader("Wishlist & Veille", icon: "tag.fill", color: .pink)

                            if summary.wishlistItems.isEmpty && summary.wishlistAlerts.isEmpty {
                                Text("Aucun produit surveillé actuellement.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(summary.wishlistItems.prefix(6), id: \.self) { item in
                                    let parsed = Humanizer.formatWishlistEntry(item)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(parsed.title)
                                            .font(.subheadline.weight(.semibold))
                                            .lineLimit(2)
                                        Text(parsed.status)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.pink)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 2)
                                            .iosGlassPill(tint: .pink)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                ForEach(summary.wishlistAlerts.prefix(3)) { alert in
                                    HStack(spacing: 8) {
                                        Image(systemName: "bell.badge.fill").font(.caption).foregroundStyle(.pink)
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

    private func kpiCard(_ label: String, value: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
            Text(value)
                .font(.title2.weight(.bold).monospacedDigit())
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .iosGlassCard(cornerRadius: 15)
    }

    private func sectionHeader(_ title: String, icon: String, color: Color) -> some View {
        Label(title, systemImage: icon)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(color)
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

// MARK: - Local Media Studio (Z-Image-Turbo Q4, non censuré, MLX M5 Pro)

struct MediaStudioSheet: View {
    @ObservedObject var connection: ConnectionManager
    var onAttachImage: ((UIImage) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var status = MediaStatusDTO()
    @State private var prompt = ""
    @State private var selectedRatio = "square"
    @State private var selectedSteps = 8
    @State private var generating = false
    @State private var generatedImage: UIImage?
    @State private var message: String?
    @State private var savedToPhotos = false
    @FocusState private var isPromptFocused: Bool

    private let styles = [
        ("Photoréaliste", "photorealistic, ultra detailed, natural lighting"),
        ("Cinématique", "cinematic film still, moody lighting, 35mm"),
        ("Minimaliste", "minimalist aesthetic, clean composition, studio"),
        ("Illustration", "digital illustration, crisp lines, vibrant colors"),
    ]

    private var dimensions: (Int, Int) {
        switch selectedRatio {
        case "portrait": return (576, 896)
        case "landscape": return (896, 576)
        case "fast": return (512, 512)
        default: return (768, 768)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                IOSAmbientBackdrop()

                ScrollView {
                    VStack(spacing: 14) {
                        // Engine badge
                        HStack(spacing: 10) {
                            Image(systemName: status.available ? "bolt.circle.fill" : "info.circle.fill")
                                .font(.title3)
                                .foregroundStyle(status.available ? IOSTheme.statusOK : IOSTheme.statusWarn)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(status.available ? "Moteur local actif" : "Moteur en attente")
                                    .font(.subheadline.weight(.semibold))
                                Text(status.detail)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if status.available {
                                Text("Local")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(IOSTheme.statusOK)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .iosGlassPill(tint: IOSTheme.statusOK)
                            }
                        }
                        .padding(12)
                        .iosGlassCard(cornerRadius: 16)

                        // Prompt card
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Description")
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

                            TextField("Décris librement l'image à créer…", text: $prompt, axis: .vertical)
                                .focused($isPromptFocused)
                                .lineLimit(3...6)
                                .textFieldStyle(.plain)
                                .font(.body)

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 7) {
                                    ForEach(styles, id: \.0) { label, suffix in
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
                                                .iosGlassPill(tint: IOSTheme.gpuColor)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .iosGlassCard(cornerRadius: 18)

                        // Format & steps controls
                        VStack(spacing: 10) {
                            Picker("Format", selection: $selectedRatio) {
                                Text("Carré").tag("square")
                                Text("Portrait").tag("portrait")
                                Text("Paysage").tag("landscape")
                                Text("Rapide").tag("fast")
                            }
                            .pickerStyle(.segmented)

                            Picker("Qualité", selection: $selectedSteps) {
                                Text("Express (6)").tag(6)
                                Text("Équilibré (8)").tag(8)
                                Text("Fin (12)").tag(12)
                            }
                            .pickerStyle(.segmented)
                        }
                        .padding(12)
                        .iosGlassCard(cornerRadius: 16)

                        Button {
                            isPromptFocused = false
                            Task { await generate() }
                        } label: {
                            HStack(spacing: 8) {
                                if generating {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: "wand.and.stars")
                                }
                                Text(generating ? "Création sur M5 Pro…" : "Générer l'image")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .foregroundStyle(.white)
                            .background(status.available ? IOSTheme.gpuColor : Color.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(!status.available || generating || prompt.trimmingCharacters(in: .whitespaces).isEmpty)

                        if let message {
                            Text(message)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }

                        if let generatedImage {
                            VStack(spacing: 12) {
                                Image(uiImage: generatedImage)
                                    .resizable()
                                    .scaledToFit()
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                                HStack(spacing: 8) {
                                    Button {
                                        UIImageWriteToSavedPhotosAlbum(generatedImage, nil, nil, nil)
                                        savedToPhotos = true
                                        IOSHaptics.success()
                                    } label: {
                                        Label(savedToPhotos ? "Enregistré" : "Photos", systemImage: savedToPhotos ? "checkmark" : "square.and.arrow.down")
                                            .font(.caption.weight(.semibold))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 9)
                                    }
                                    .buttonStyle(.plain)
                                    .iosGlassPill(tint: IOSTheme.statusOK)

                                    ShareLink(item: Image(uiImage: generatedImage), preview: SharePreview("Image HermesDeck", image: Image(uiImage: generatedImage))) {
                                        Label("Partager", systemImage: "square.and.arrow.up")
                                            .font(.caption.weight(.semibold))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 9)
                                    }
                                    .iosGlassPill(tint: IOSTheme.secondaryAccent)

                                    if let onAttachImage {
                                        Button {
                                            onAttachImage(generatedImage)
                                            dismiss()
                                        } label: {
                                            Label("Chat", systemImage: "paperplane.fill")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.white)
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 9)
                                                .background(IOSTheme.accent, in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(12)
                            .iosGlassCard(cornerRadius: 18)
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Studio Média")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { dismiss() }
                }
            }
            .task {
                if let st = try? await connection.client?.fetchMediaStatus() {
                    status = st
                }
            }
        }
    }

    private func generate() async {
        guard let client = connection.client else { return }
        generating = true
        savedToPhotos = false
        message = nil
        defer { generating = false }
        let (w, h) = dimensions
        do {
            let res = try await client.generateMedia(MediaGenerateRequest(prompt: prompt, width: w, height: h, steps: selectedSteps))
            message = res.message
            if let art = res.artifact {
                let data = try await client.downloadArtifactData(name: art.name)
                generatedImage = UIImage(data: data)
                IOSHaptics.success()
            } else {
                IOSHaptics.error()
            }
        } catch {
            message = error.localizedDescription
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
