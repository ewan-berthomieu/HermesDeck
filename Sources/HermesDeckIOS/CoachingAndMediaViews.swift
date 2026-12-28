import HermesDeckCore
import SwiftUI
import UIKit

// MARK: - Coaching Hub (Santé / Budget & Factures / Wishlist)

struct CoachingHubSheet: View {
    @ObservedObject var connection: ConnectionManager
    var onAskHermes: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var summary = CoachingSummaryDTO()
    @State private var isLoading = false
    @State private var copiedHint: String?

    var body: some View {
        NavigationStack {
            List {
                if let copiedHint {
                    Text(copiedHint).font(.caption).foregroundStyle(IOSTheme.statusOK)
                }

                Section("Santé & Activité") {
                    if summary.healthEntries.isEmpty {
                        Text("Aucune entrée santé récente — active l'auto-sync CoreMotion ou le raccourci HealthKit ci-dessous.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(summary.healthEntries) { m in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.subject).font(.caption.weight(.semibold))
                                Text(m.content).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Button {
                        UIPasteboard.general.string = "\(connection.baseURL)/api/health/sync"
                        copiedHint = "Endpoint HealthKit copié !"
                        IOSHaptics.light()
                    } label: {
                        Label("Copier endpoint Raccourci HealthKit", systemImage: "heart.text.square.fill")
                            .font(.caption.weight(.semibold))
                    }
                }

                Section("Budget & Factures récentes") {
                    if summary.invoices.isEmpty && summary.budgetNotes.isEmpty {
                        Text("Aucune facture ou note budget détectée dans ~/Documents/Factures.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(summary.invoices, id: \.self) { file in
                            Label(file, systemImage: "doc.text")
                                .font(.caption)
                        }
                        ForEach(summary.budgetNotes.prefix(5)) { m in
                            Text(m.content).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                }

                Section("Wishlist & Bons Plans") {
                    if summary.wishlistItems.isEmpty && summary.wishlistAlerts.isEmpty {
                        Text("Aucun produit actif dans wishlist.md.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(summary.wishlistItems, id: \.self) { item in
                            Label(item, systemImage: "tag.fill")
                                .font(.caption)
                        }
                        ForEach(summary.wishlistAlerts) { alert in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(alert.title).font(.caption.weight(.semibold))
                                Text(alert.message).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    Button {
                        onAskHermes("Fais-moi un bilan court et concret de ma santé/activité, de mes factures/dépenses récentes et de mes suivis wishlist.")
                        dismiss()
                    } label: {
                        Label("Demander un bilan à Hermes", systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                    }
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

    private func load() async {
        guard let client = connection.client else { return }
        isLoading = true
        defer { isLoading = false }
        if let res = try? await client.fetchCoachingSummary() {
            summary = res
        }
    }
}

// MARK: - Local Media Studio (Images à la demande)

struct MediaStudioSheet: View {
    @ObservedObject var connection: ConnectionManager
    var onAttachImage: ((UIImage) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var status = MediaStatusDTO()
    @State private var prompt = ""
    @State private var generating = false
    @State private var generatedImage: UIImage?
    @State private var message: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    HStack {
                        Image(systemName: status.available ? "checkmark.circle.fill" : "info.circle.fill")
                            .foregroundStyle(status.available ? IOSTheme.statusOK : IOSTheme.statusWarn)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Backend : \(status.backend)")
                                .font(.caption.weight(.semibold))
                            Text(status.detail)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(12)
                    .iosGlassCard(cornerRadius: 14)

                    TextField("Décris l'image à générer localement…", text: $prompt, axis: .vertical)
                        .lineLimit(3...6)
                        .textFieldStyle(.roundedBorder)

                    Button {
                        Task { await generate() }
                    } label: {
                        HStack {
                            if generating { ProgressView().tint(.white) }
                            Text(generating ? "Génération sur M5 Pro…" : "Générer en local")
                                .font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .foregroundStyle(.white)
                        .background(status.available ? IOSTheme.accent : Color.secondary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!status.available || generating || prompt.trimmingCharacters(in: .whitespaces).isEmpty)

                    if let message {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if let generatedImage {
                        Image(uiImage: generatedImage)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                        if let onAttachImage {
                            Button("Joindre au Chat") {
                                onAttachImage(generatedImage)
                                dismiss()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(IOSTheme.accent)
                        }
                    }
                }
                .padding(16)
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
        defer { generating = false }
        do {
            let res = try await client.generateMedia(MediaGenerateRequest(prompt: prompt))
            message = res.message
            if let art = res.artifact {
                let data = try await client.downloadArtifactData(name: art.name)
                generatedImage = UIImage(data: data)
            }
        } catch {
            message = error.localizedDescription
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
