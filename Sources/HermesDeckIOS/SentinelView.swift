import HermesDeckCore
import SwiftUI

struct SentinelSheet: View {
    @ObservedObject var connection: ConnectionManager
    @Environment(\.dismiss) private var dismiss

    @State private var selectedSection = 0 // 0 = Règles, 1 = Audit
    @State private var rules: [SentinelRuleDTO] = []
    @State private var audit: [SentinelAuditEntryDTO] = []
    @State private var showAddRule = false
    @State private var newPattern = ""
    @State private var newLevel = "external"
    @State private var newPolicy = "ask"
    @State private var newNote = ""
    @State private var errorMsg: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Picker("Sentinel", selection: $selectedSection) {
                    Text("Règles (\(rules.count))").tag(0)
                    Text("Audit (\(audit.count))").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)

                if let errorMsg {
                    Text(errorMsg)
                        .font(.caption)
                        .foregroundStyle(IOSTheme.statusError)
                        .padding(.horizontal, 16)
                }

                if selectedSection == 0 {
                    rulesList
                } else {
                    auditList
                }
            }
            .navigationTitle("Sentinel (Sécurité)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showAddRule = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .task { await reload() }
            .refreshable { await reload() }
            .sheet(isPresented: $showAddRule) { addRuleSheet }
        }
    }

    private var rulesList: some View {
        List {
            ForEach(["read", "write", "external"], id: \.self) { level in
                let group = rules.filter { $0.accessLevel == level }
                if !group.isEmpty {
                    Section(sectionTitle(level)) {
                        ForEach(group) { rule in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(rule.toolPattern)
                                        .font(.subheadline.weight(.semibold).monospaced())
                                    Spacer()
                                    policyBadge(rule.policy)
                                }
                                if !rule.note.isEmpty {
                                    Text(rule.note)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Picker("Politique", selection: Binding(
                                    get: { rule.policy },
                                    set: { val in Task { await updatePolicy(rule, newPolicy: val) } }
                                )) {
                                    Text("Auto").tag("auto")
                                    Text("Demander").tag("ask")
                                    Text("Bloqué").tag("deny")
                                }
                                .pickerStyle(.segmented)
                            }
                            .padding(.vertical, 4)
                            .swipeActions {
                                Button(role: .destructive) {
                                    Task { await deleteRule(rule.toolPattern) }
                                } label: {
                                    Label("Supprimer", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var auditList: some View {
        List {
            if audit.isEmpty {
                ContentUnavailableView(
                    "Aucun événement",
                    systemImage: "shield.checkered",
                    description: Text("Chaque appel MCP, action iPhone ou navigation Live Browser est journalisé ici (sans jamais exposer la valeur des secrets).")
                )
            } else {
                ForEach(audit) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Image(systemName: iconForDecision(entry.decision))
                                .foregroundStyle(colorForDecision(entry.decision))
                            Text(entry.tool)
                                .font(.caption.weight(.semibold).monospaced())
                            Spacer()
                            Text(entry.createdAt, style: .relative)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if !entry.summary.isEmpty {
                            Text(entry.summary)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        HStack(spacing: 8) {
                            Text(entry.source).font(.caption2.monospaced()).foregroundStyle(.tertiary)
                            if let sn = entry.secretName {
                                Label(sn, systemImage: "key.fill").font(.caption2).foregroundStyle(IOSTheme.statusWarn)
                            }
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var addRuleSheet: some View {
        NavigationStack {
            Form {
                TextField("Motif outil (ex: mail_send, infra_*)", text: $newPattern)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Picker("Niveau", selection: $newLevel) {
                    Text("Lecture").tag("read")
                    Text("Écriture").tag("write")
                    Text("Externe / Sensible").tag("external")
                }
                Picker("Politique", selection: $newPolicy) {
                    Text("Auto").tag("auto")
                    Text("Demander").tag("ask")
                    Text("Bloqué").tag("deny")
                }
                TextField("Note (optionnel)", text: $newNote)
            }
            .navigationTitle("Nouvelle règle Sentinel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { showAddRule = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        Task {
                            guard let client = connection.client else { return }
                            _ = try? await client.upsertSentinelRule(SentinelRuleUpsertRequest(
                                toolPattern: newPattern,
                                accessLevel: newLevel,
                                policy: newPolicy,
                                note: newNote
                            ))
                            newPattern = ""
                            newNote = ""
                            showAddRule = false
                            await reload()
                        }
                    }
                    .disabled(newPattern.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func reload() async {
        guard let client = connection.client else { return }
        do {
            async let r = client.fetchSentinelRules()
            async let a = client.fetchSentinelAudit(limit: 80)
            rules = try await r
            audit = try await a
            errorMsg = nil
        } catch {
            if !ChatViewModel.isCancellationError(error) {
                errorMsg = error.localizedDescription
            }
        }
    }

    private func updatePolicy(_ rule: SentinelRuleDTO, newPolicy: String) async {
        guard let client = connection.client else { return }
        if let updated = try? await client.upsertSentinelRule(SentinelRuleUpsertRequest(
            toolPattern: rule.toolPattern,
            accessLevel: rule.accessLevel,
            policy: newPolicy,
            note: rule.note
        )) {
            if let idx = rules.firstIndex(where: { $0.toolPattern == updated.toolPattern }) {
                rules[idx] = updated
            }
            IOSHaptics.light()
        }
    }

    private func deleteRule(_ pattern: String) async {
        guard let client = connection.client else { return }
        _ = try? await client.deleteSentinelRule(pattern: pattern)
        rules.removeAll { $0.toolPattern == pattern }
    }

    private func sectionTitle(_ level: String) -> String {
        switch level {
        case "read": return "Lecture"
        case "write": return "Écriture locale"
        default: return "Actions externes & sensibles"
        }
    }

    private func policyBadge(_ policy: String) -> some View {
        let (label, color): (String, Color) = {
            switch policy {
            case "auto": return ("Auto", IOSTheme.statusOK)
            case "deny": return ("Bloqué", IOSTheme.statusError)
            default: return ("Demander", IOSTheme.statusWarn)
            }
        }()
        return Text(label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .iosGlassPill(tint: color)
    }

    private func iconForDecision(_ d: String) -> String {
        switch d {
        case "allowed": return "checkmark.shield.fill"
        case "denied": return "xmark.shield.fill"
        case "error": return "exclamationmark.triangle.fill"
        default: return "hand.raised.fill"
        }
    }

    private func colorForDecision(_ d: String) -> Color {
        switch d {
        case "allowed": return IOSTheme.statusOK
        case "denied": return IOSTheme.statusError
        default: return IOSTheme.statusWarn
        }
    }
}
