import HermesDeckCore
import SwiftUI

struct SentinelSheet: View {
    @EnvironmentObject private var theme: IOSThemeStore
    @ObservedObject var connection: ConnectionManager
    var embedded: Bool = false
    @Environment(\.dismiss) private var dismiss

    @State private var selectedSection = 0 // 0 = Règles, 1 = Journal
    @State private var policyFilter: String? = nil // nil = all, "auto", "ask", "deny"
    @State private var showTechnicalPatterns = false
    @State private var rules: [SentinelRuleDTO] = []
    @State private var audit: [SentinelAuditEntryDTO] = []
    @State private var showAddRule = false
    @State private var newPattern = ""
    @State private var newLevel = "external"
    @State private var newPolicy = "ask"
    @State private var newNote = ""
    @State private var errorMsg: String?

    private var autoCount: Int { rules.filter { $0.policy == "auto" }.count }
    private var askCount: Int { rules.filter { $0.policy == "ask" }.count }
    private var denyCount: Int { rules.filter { $0.policy == "deny" }.count }

    private var filteredRules: [SentinelRuleDTO] {
        guard let pf = policyFilter else { return rules }
        return rules.filter { $0.policy == pf }
    }

    var body: some View {
        if embedded {
            sentinelBody
                .task { await reload() }
                .refreshable { await reload() }
                .sheet(isPresented: $showAddRule) { addRuleSheet.environmentObject(theme) }
        } else {
            NavigationStack {
                ZStack {
                    IOSAmbientBackdrop()
                    sentinelBody
                }
                .navigationTitle("Sécurité Sentinel")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Fermer") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        HStack(spacing: 10) {
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    showTechnicalPatterns.toggle()
                                }
                                IOSHaptics.light()
                            } label: {
                                Image(systemName: showTechnicalPatterns ? "chevron.left.forwardslash.chevron.right" : "eye")
                                    .foregroundStyle(showTechnicalPatterns ? theme.accent : .secondary)
                            }
                            .accessibilityLabel(showTechnicalPatterns ? "Masquer les codes techniques" : "Afficher les codes techniques")

                            Button {
                                showAddRule = true
                            } label: {
                                Image(systemName: "plus")
                            }
                            .accessibilityLabel("Ajouter une règle")
                        }
                    }
                }
                .task { await reload() }
                .refreshable { await reload() }
                .sheet(isPresented: $showAddRule) { addRuleSheet.environmentObject(theme) }
            }
        }
    }

    private var sentinelBody: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Picker("Sentinel", selection: $selectedSection) {
                    Text("Règles (\(rules.count))").tag(0)
                    Text("Journal (\(audit.count))").tag(1)
                }
                .pickerStyle(.segmented)

                if embedded {
                    Button {
                        showAddRule = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.accent)
                            .frame(width: 34, height: 34)
                            .iosGlassPill(tint: theme.accent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Ajouter une règle")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, embedded ? 0 : 8)

            if let errorMsg {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(IOSTheme.statusError)
                    Text(errorMsg).font(.caption).lineLimit(2)
                    Spacer()
                }
                .padding(10)
                .iosGlassCard(cornerRadius: 12, tint: IOSTheme.statusError)
                .padding(.horizontal, 16)
            }

            if selectedSection == 0 {
                kpiFilterBar
                rulesScrollView
            } else {
                auditScrollView
            }
        }
    }

    private var kpiFilterBar: some View {
        HStack(spacing: 8) {
            kpiPill("Auto", count: autoCount, value: "auto", color: IOSTheme.statusOK)
            kpiPill("Demander", count: askCount, value: "ask", color: IOSTheme.statusWarn)
            kpiPill("Bloqué", count: denyCount, value: "deny", color: IOSTheme.statusError)
        }
        .padding(.horizontal, 16)
    }

    private func kpiPill(_ title: String, count: Int, value: String, color: Color) -> some View {
        let active = policyFilter == value
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                policyFilter = active ? nil : value
            }
            IOSHaptics.light()
        } label: {
            VStack(spacing: 2) {
                Text("\(count)")
                    .font(.headline.weight(.bold).monospacedDigit())
                    .foregroundStyle(color)
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(active ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .iosGlassCard(cornerRadius: 14, tint: active ? color : nil)
            .overlay {
                if active {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(color.opacity(0.65), lineWidth: 1.2)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var rulesScrollView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(["read", "write", "external"], id: \.self) { level in
                    let group = filteredRules.filter { $0.accessLevel == level }
                    if !group.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Image(systemName: iconForLevel(level))
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.secondary)
                                Text(sectionTitle(level).uppercased())
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 4)

                            ForEach(group) { rule in
                                ruleCard(rule)
                            }
                        }
                    }
                }

                if filteredRules.isEmpty {
                    ContentUnavailableView(
                        "Aucune règle",
                        systemImage: "shield.checkered",
                        description: Text("Aucune règle ne correspond à ce filtre.")
                    )
                    .padding(.top, 24)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
    }

    private func ruleCard(_ rule: SentinelRuleDTO) -> some View {
        let info = ToolHumanizer.describe(pattern: rule.toolPattern, fallbackNote: rule.note)
        let color = colorForPolicy(rule.policy)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 11) {
                Image(systemName: info.icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(color)
                    .frame(width: 34, height: 34)
                    .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(info.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(info.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if showTechnicalPatterns {
                        Text(rule.toolPattern)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                    }
                }

                Spacer(minLength: 4)

                Text(Humanizer.policyLabel(rule.policy))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .iosGlassPill(tint: color)
            }

            HStack(spacing: 6) {
                policyChip("Auto", value: "auto", current: rule.policy, color: IOSTheme.statusOK) {
                    Task { await updatePolicy(rule, newPolicy: "auto") }
                }
                policyChip("Demander", value: "ask", current: rule.policy, color: IOSTheme.statusWarn) {
                    Task { await updatePolicy(rule, newPolicy: "ask") }
                }
                policyChip("Bloqué", value: "deny", current: rule.policy, color: IOSTheme.statusError) {
                    Task { await updatePolicy(rule, newPolicy: "deny") }
                }
            }
        }
        .padding(12)
        .iosGlassCard(cornerRadius: 16)
        .contextMenu {
            Button(role: .destructive) {
                Task { await deleteRule(rule.toolPattern) }
            } label: {
                Label("Supprimer la règle", systemImage: "trash")
            }
        }
    }

    private func policyChip(_ label: String, value: String, current: String, color: Color, action: @escaping () -> Void) -> some View {
        let selected = current == value
        return Button(action: action) {
            Text(label)
                .font(.caption2.weight(selected ? .bold : .medium))
                .foregroundStyle(selected ? .white : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .background(
                    selected ? color.opacity(0.88) : Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
        }
        .buttonStyle(.plain)
    }

    private var auditScrollView: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                if audit.isEmpty {
                    ContentUnavailableView(
                        "Aucune activité",
                        systemImage: "shield.checkered",
                        description: Text("Chaque action sensible de Hermes apparaîtra ici en clair, sans jamais afficher tes mots de passe.")
                    )
                    .padding(.top, 36)
                } else {
                    ForEach(audit) { entry in
                        let info = ToolHumanizer.describe(pattern: entry.tool)
                        let color = colorForDecision(entry.decision)

                        HStack(spacing: 11) {
                            Image(systemName: iconForDecision(entry.decision))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(color)
                                .frame(width: 32, height: 32)
                                .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(info.title)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(entry.createdAt, style: .relative)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                if !entry.summary.isEmpty {
                                    Text(entry.summary)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                HStack(spacing: 6) {
                                    Text(Humanizer.auditDecisionLabel(entry.decision))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(color)
                                    if showTechnicalPatterns {
                                        Text("· \(entry.tool)")
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.tertiary)
                                    }
                                    if let sn = entry.secretName {
                                        Label(sn, systemImage: "key.fill")
                                            .font(.caption2)
                                            .foregroundStyle(IOSTheme.statusWarn)
                                    }
                                }
                            }
                        }
                        .padding(12)
                        .iosGlassCard(cornerRadius: 14)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
    }

    private var addRuleSheet: some View {
        NavigationStack {
            Form {
                Section("Raccourcis rapides") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            presetChip("E-mails", pattern: "mail_send", level: "external", policy: "ask")
                            presetChip("Terminal Mac", pattern: "terminal", level: "external", policy: "ask")
                            presetChip("Serveurs", pattern: "infra_reboot*", level: "external", policy: "deny")
                            presetChip("Paiements", pattern: "payment_*", level: "external", policy: "deny")
                        }
                    }
                }

                Section("Règle personnalisée") {
                    TextField("Nom ou motif (ex: mail_send, infra_*)", text: $newPattern)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Picker("Niveau", selection: $newLevel) {
                        Text("Lecture").tag("read")
                        Text("Écriture").tag("write")
                        Text("Externe / Sensible").tag("external")
                    }
                    Picker("Action", selection: $newPolicy) {
                        Text("Auto").tag("auto")
                        Text("Demander").tag("ask")
                        Text("Bloqué").tag("deny")
                    }
                    TextField("Description courte", text: $newNote)
                }
            }
            .navigationTitle("Nouvelle règle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { showAddRule = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ajouter") {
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

    private func presetChip(_ title: String, pattern: String, level: String, policy: String) -> some View {
        Button {
            newPattern = pattern
            newLevel = level
            newPolicy = policy
            newNote = title
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .iosGlassPill(tint: theme.accent)
        }
        .buttonStyle(.plain)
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
        case "read": return "Lecture seule"
        case "write": return "Écriture locale"
        default: return "Actions sensibles & externes"
        }
    }

    private func iconForLevel(_ level: String) -> String {
        switch level {
        case "read": return "eye"
        case "write": return "pencil"
        default: return "shield.lefthalf.filled"
        }
    }

    private func colorForPolicy(_ policy: String) -> Color {
        switch policy {
        case "auto": return IOSTheme.statusOK
        case "deny": return IOSTheme.statusError
        default: return IOSTheme.statusWarn
        }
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
