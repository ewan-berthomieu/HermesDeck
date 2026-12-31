import HermesDeckCore
import SwiftUI

struct BrainCronsView: View {
    @EnvironmentObject private var theme: IOSThemeStore
    @ObservedObject var connection: ConnectionManager
    @ObservedObject var phoneNode: PhoneNodeClient
    var initialSegment: Int = 0
    var embeddedBrainOnly: Bool = false
    var embeddedCronsOnly: Bool = false
    var onAskMox: ((String) -> Void)? = nil

    @State private var segment = 0
    @State private var brainSubTab = 0 // 0 = Souvenirs, 1 = Relations, 2 = Questions & Idées
    @State private var stats = BrainStatsDTO()
    @State private var memories: [BrainMemoryDTO] = []
    @State private var brainGraph = BrainGraphDTO()
    @State private var questions: [BrainQuestionDTO] = []
    @State private var proposals: [ProactiveProposalDTO] = []
    @State private var questionAnswers: [Int: String] = [:]
    @State private var crons: [CronJobDTO] = []
    @State private var query = ""
    @State private var selectedKind = "all"
    @State private var showAddSheet = false
    @State private var showCreateRoutine = false
    @State private var showForgetTopicAlert = false
    @State private var forgetTopicQuery = ""
    @State private var exportedMarkdown: String = ""
    @State private var selectedMemory: BrainMemoryDTO?
    @State private var ingesting = false
    @State private var toast: String?
    @State private var errorMsg: String?

    private let kinds = ["all", "fact", "infra", "procedure", "preference", "decision", "error_fix"]

    private var effectiveSegment: Int {
        if embeddedBrainOnly { return 0 }
        if embeddedCronsOnly { return 1 }
        return segment
    }

    var body: some View {
        if embeddedBrainOnly || embeddedCronsOnly {
            brainOrCronsBody
                .onAppear { segment = initialSegment }
                .alert("Oublier un sujet", isPresented: $showForgetTopicAlert) {
                    TextField("Mot-clé (ex: ancien budget, test)", text: $forgetTopicQuery)
                    Button("Oublier", role: .destructive) {
                        let q = forgetTopicQuery
                        Task { await forgetTopic(q) }
                    }
                    Button("Annuler", role: .cancel) {}
                } message: {
                    Text("Archive tous les souvenirs actifs contenant ce mot-clé (non destructif).")
                }
                .sheet(isPresented: $showCreateRoutine) {
                    CreateRoutineSheet { req in
                        Task { await createRoutine(req) }
                    }
                    .environmentObject(theme)
                }
                .sheet(isPresented: Binding(
                    get: { !exportedMarkdown.isEmpty },
                    set: { if !$0 { exportedMarkdown = "" } }
                )) {
                    exportMarkdownSheet
                }
                .sheet(isPresented: $showAddSheet) {
                    AddMemorySheet { req in
                        Task { await addMemory(req) }
                    }
                    .environmentObject(theme)
                }
                .sheet(item: $selectedMemory) { mem in
                    MemoryDetailSheet(memory: mem) {
                        Task { await archiveMemory(mem.id) }
                    } onUpdate: { req in
                        Task { await updateMemory(mem.id, req: req) }
                    } onCopied: {
                        showToast("Souvenir copié")
                    }
                    .environmentObject(theme)
                }
                .task(id: query) {
                    guard connection.isPaired else { return }
                    try? await Task.sleep(for: .milliseconds(300))
                    if !Task.isCancelled {
                        await loadMemories()
                    }
                }
                .task(id: connection.isPaired) {
                    if connection.isPaired {
                        await reloadAll()
                    }
                }
        } else {
            NavigationStack {
                ZStack {
                    IOSAmbientBackdrop()
                    brainOrCronsBody
                }
                .navigationTitle(segment == 0 ? "Cerveau" : "Automatisations")
                .toolbar {
                    if segment == 0 {
                        ToolbarItem(placement: .topBarLeading) {
                            Button {
                                Task { await triggerIngest() }
                            } label: {
                                if ingesting {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                }
                            }
                            .accessibilityLabel("Ingérer conversations")
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            HStack(spacing: 8) {
                                Menu {
                                    Button {
                                        forgetTopicQuery = ""
                                        showForgetTopicAlert = true
                                    } label: {
                                        Label("Oublier un sujet…", systemImage: "eraser.fill")
                                    }
                                    Button {
                                        Task { await prepareExportMarkdown() }
                                    } label: {
                                        Label("Exporter Markdown", systemImage: "square.and.arrow.up")
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                }
                                Button {
                                    showAddSheet = true
                                } label: {
                                    Image(systemName: "plus")
                                }
                            }
                        }
                    } else {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                showCreateRoutine = true
                            } label: {
                                Image(systemName: "plus")
                            }
                            .accessibilityLabel("Nouvelle routine")
                        }
                    }
                }
                .alert("Oublier un sujet", isPresented: $showForgetTopicAlert) {
                    TextField("Mot-clé (ex: ancien budget, test)", text: $forgetTopicQuery)
                    Button("Oublier", role: .destructive) {
                        let q = forgetTopicQuery
                        Task { await forgetTopic(q) }
                    }
                    Button("Annuler", role: .cancel) {}
                } message: {
                    Text("Archive tous les souvenirs actifs contenant ce mot-clé (non destructif).")
                }
                .sheet(isPresented: $showCreateRoutine) {
                    CreateRoutineSheet { req in
                        Task { await createRoutine(req) }
                    }
                    .environmentObject(theme)
                }
                .sheet(isPresented: Binding(
                    get: { !exportedMarkdown.isEmpty },
                    set: { if !$0 { exportedMarkdown = "" } }
                )) {
                    exportMarkdownSheet
                }
                .sheet(isPresented: $showAddSheet) {
                    AddMemorySheet { req in
                        Task { await addMemory(req) }
                    }
                    .environmentObject(theme)
                }
                .sheet(item: $selectedMemory) { mem in
                    MemoryDetailSheet(memory: mem) {
                        Task { await archiveMemory(mem.id) }
                    } onUpdate: { req in
                        Task { await updateMemory(mem.id, req: req) }
                    } onCopied: {
                        showToast("Souvenir copié")
                    }
                    .environmentObject(theme)
                }
                .task(id: query) {
                    guard connection.isPaired else { return }
                    try? await Task.sleep(for: .milliseconds(300))
                    if !Task.isCancelled {
                        await loadMemories()
                    }
                }
                .task(id: connection.isPaired) {
                    if connection.isPaired {
                        await reloadAll()
                    }
                }
            }
        }
    }

    private var exportMarkdownSheet: some View {
        NavigationStack {
            ScrollView {
                Text(exportedMarkdown)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Export Cerveau")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") { exportedMarkdown = "" }
                }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: exportedMarkdown)
                }
            }
        }
    }

    private var brainOrCronsBody: some View {
        VStack(spacing: 10) {
            if !embeddedBrainOnly && !embeddedCronsOnly {
                Picker("Section", selection: $segment) {
                    Text("Cerveau (\(stats.active))").tag(0)
                    Text("Crons (\(crons.count))").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 4)
            } else if embeddedBrainOnly {
                HStack(spacing: 8) {
                    Text("\(stats.active) souvenirs actifs")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        Task { await triggerIngest() }
                    } label: {
                        if ingesting {
                            ProgressView().controlSize(.mini)
                        } else {
                            Label("Sync", systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption.weight(.semibold))
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .iosGlassPill(tint: theme.accent)

                    Menu {
                        Button {
                            forgetTopicQuery = ""
                            showForgetTopicAlert = true
                        } label: {
                            Label("Oublier un sujet…", systemImage: "eraser.fill")
                        }
                        Button {
                            Task { await prepareExportMarkdown() }
                        } label: {
                            Label("Exporter Markdown", systemImage: "square.and.arrow.up")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.subheadline)
                            .foregroundStyle(theme.accent)
                    }

                    Button {
                        showAddSheet = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.onAccent)
                            .frame(width: 28, height: 28)
                            .background(theme.accent, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 2)
            } else {
                HStack(spacing: 8) {
                    Text("\(crons.count) routines configurées")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        showCreateRoutine = true
                    } label: {
                        Label("Nouvelle", systemImage: "plus")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.onAccent)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(theme.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 2)
            }

            if let toast {
                Text(toast)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .iosGlassPill(tint: theme.accent)
            }

            if let errorMsg {
                Text(errorMsg)
                    .font(.caption)
                    .foregroundStyle(IOSTheme.statusError)
                    .padding(.horizontal, 16)
            }

            if effectiveSegment == 0 {
                brainContent
            } else {
                cronsContent
            }
        }
    }

    private var brainContent: some View {
        let qCount = questions.count + proposals.count
        return VStack(spacing: 8) {
            Picker("Section cerveau", selection: $brainSubTab) {
                Text("Souvenirs").tag(0)
                Text("Relations").tag(1)
                Text(qCount > 0 ? "Idées (\(qCount))" : "Idées").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)

            if brainSubTab == 1 {
                brainGraphContent
            } else if brainSubTab == 2 {
                brainProactiveContent
            } else {
                brainMemoriesContent
            }
        }
    }

    private var brainGraphContent: some View {
        List {
            Section {
                Button {
                    Task { await triggerDeepLink() }
                } label: {
                    HStack {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .foregroundStyle(theme.accent)
                        Text("Enrichir les liens du graphe")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                    }
                }
            }

            if !brainGraph.memoryLinks.isEmpty {
                Section("Liens entre souvenirs (\(brainGraph.memoryLinks.count))") {
                    ForEach(brainGraph.memoryLinks) { link in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(link.srcSubject.isEmpty ? "#\(link.srcId)" : link.srcSubject)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Text(link.rel)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .iosGlassPill(tint: theme.accent)
                                Text(link.dstSubject.isEmpty ? "#\(link.dstId)" : link.dstSubject)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                            }
                            if let rat = link.rationale, !rat.isEmpty {
                                Text(rat)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
            }

            Section("Relations d'entités (\(brainGraph.edges.count))") {
                if brainGraph.edges.isEmpty {
                    Text("Aucune relation enregistrée.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(brainGraph.edges) { edge in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(edge.src)
                                    .font(.caption.weight(.semibold))
                                Text(edge.rel)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .iosGlassPill(tint: theme.secondaryAccent)
                                Text(edge.dst)
                                    .font(.caption.weight(.semibold))
                            }
                            if let ev = edge.evidence, !ev.isEmpty {
                                Text(ev)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable {
            await loadBrainExtras()
        }
    }

    private var brainProactiveContent: some View {
        List {
            Section {
                Button {
                    Task { await triggerProactiveRun() }
                } label: {
                    HStack {
                        Image(systemName: "sparkles")
                            .foregroundStyle(theme.accent)
                        Text("Réfléchir maintenant (MOX)")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                    }
                }
            }

            Section("Questions de MOX (\(questions.count))") {
                if questions.isEmpty {
                    Text("Aucune question ouverte — MOX te demandera dès qu'il a un doute.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(questions) { q in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(q.category)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .iosGlassPill(tint: theme.accent)
                                Spacer()
                                Button("Ignorer", role: .destructive) {
                                    Task { await dismissQuestion(q.id) }
                                }
                                .font(.caption2)
                            }
                            Text(q.question)
                                .font(.subheadline.weight(.semibold))
                            if !q.context.isEmpty {
                                Text(q.context)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            if !q.suggestedOptions.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 6) {
                                        ForEach(q.suggestedOptions, id: \.self) { opt in
                                            Button {
                                                Task { await answerQuestion(q.id, answer: opt) }
                                            } label: {
                                                Text(opt)
                                                    .font(.caption.weight(.medium))
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 5)
                                            }
                                            .iosGlassPill(tint: theme.accent)
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                            HStack(spacing: 8) {
                                TextField("Ta réponse…", text: Binding(
                                    get: { questionAnswers[q.id] ?? "" },
                                    set: { questionAnswers[q.id] = $0 }
                                ))
                                .textFieldStyle(.roundedBorder)
                                .font(.caption)
                                Button("OK") {
                                    let ans = (questionAnswers[q.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                                    if !ans.isEmpty {
                                        Task { await answerQuestion(q.id, answer: ans) }
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .tint(theme.accent)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            Section("Propositions proactives (\(proposals.count))") {
                if proposals.isEmpty {
                    Text("Aucune proposition en attente.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(proposals) { p in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("\(p.category) · P\(p.priority)")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .iosGlassPill(tint: IOSTheme.statusOK)
                                Spacer()
                                Button("Ignorer", role: .destructive) {
                                    Task { await updateProposal(p.id, status: "dismissed") }
                                }
                                .font(.caption2)
                            }
                            Text(p.title)
                                .font(.subheadline.weight(.semibold))
                            Text(p.summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if !p.rationale.isEmpty {
                                Text(p.rationale)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            Button {
                                Task {
                                    await updateProposal(p.id, status: "accepted")
                                    let prompt = p.actionPlan.isEmpty ? "\(p.title) : \(p.summary)" : p.actionPlan
                                    onAskMox?(prompt)
                                }
                            } label: {
                                Label("Lancer avec MOX", systemImage: "play.fill")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .tint(theme.accent)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable {
            await loadBrainExtras()
        }
    }

    private var brainMemoriesContent: some View {
        VStack(spacing: 8) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Rechercher un souvenir…", text: $query)
                    .textFieldStyle(.plain)
                    .onSubmit { Task { await loadMemories() } }
                if !query.isEmpty {
                    Button {
                        query = ""
                        Task { await loadMemories() }
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .iosGlassCard(cornerRadius: 14)
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(kinds, id: \.self) { kind in
                        let count = kind == "all" ? stats.active : (stats.byKind[kind] ?? 0)
                        Button {
                            selectedKind = kind
                            Task { await loadMemories() }
                        } label: {
                            Text("\(Humanizer.memoryKindLabel(kind)) (\(count))")
                                .font(.caption.weight(selectedKind == kind ? .semibold : .regular))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                        }
                        .iosGlassPill(tint: selectedKind == kind ? theme.accent : nil)
                    }
                }
                .padding(.horizontal, 16)
            }

            List {
                Section {
                    Button {
                        Task {
                            await phoneNode.syncContextToBrain(using: connection, force: true)
                            if !phoneNode.lastBrainSyncSummary.isEmpty {
                                showToast(phoneNode.lastBrainSyncSummary)
                            }
                            await reloadAll()
                        }
                    } label: {
                        HStack {
                            Image(systemName: "iphone.and.arrow.forward")
                                .foregroundStyle(theme.secondaryAccent)
                            Text(phoneNode.isSyncingBrain ? "Sync iPhone en cours…" : "Synchroniser iPhone → Cerveau")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            if phoneNode.isSyncingBrain { ProgressView() }
                        }
                    }
                    .disabled(phoneNode.isSyncingBrain)

                    Button {
                        Task { await triggerIngest() }
                    } label: {
                        HStack {
                            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                                .foregroundStyle(theme.accent)
                            Text(ingesting ? "Ingestion lancée…" : "Ingérer conversations")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            if ingesting { ProgressView() }
                        }
                    }
                    .disabled(ingesting)
                }

                Section("Souvenirs") {
                    ForEach(memories) { mem in
                        Button {
                            selectedMemory = mem
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(Humanizer.memoryKindLabel(mem.kind))
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .iosGlassPill(tint: theme.accent)
                                    if let ev = mem.eventDate, !ev.isEmpty {
                                        Text(ev)
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                    if !mem.subject.isEmpty {
                                        Text(mem.subject)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                Text(mem.content)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(4)
                                    .multilineTextAlignment(.leading)
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button(role: .destructive) {
                                Task { await archiveMemory(mem.id) }
                            } label: {
                                Label("Archiver", systemImage: "archivebox")
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .refreshable {
                await reloadAll()
            }
        }
    }

    private var cronsContent: some View {
        List {
            ForEach(crons) { cron in
                HStack(spacing: 12) {
                    Circle()
                        .fill(cron.state == "error" ? IOSTheme.statusError : (cron.enabled ? IOSTheme.statusOK : .secondary))
                        .frame(width: 9, height: 9)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(cron.name)
                            .font(.subheadline.weight(.semibold))
                        Text(cron.schedule)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        if !cron.lastRun.isEmpty {
                            Text("Dernier : \(cron.lastRun) · \(cron.lastStatus)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Button {
                        Task { await toggleCron(cron) }
                    } label: {
                        Image(systemName: cron.enabled ? "pause.fill" : "play.circle")
                            .font(.caption.weight(.semibold))
                            .padding(9)
                    }
                    .iosGlassPill(tint: cron.enabled ? IOSTheme.statusWarn : IOSTheme.statusOK)
                    .buttonStyle(.plain)
                    .accessibilityLabel(cron.enabled ? "Mettre en pause" : "Activer")
                    Button {
                        Task { await runCron(cron.id) }
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.caption.weight(.semibold))
                            .padding(9)
                    }
                    .iosGlassPill(tint: theme.accent)
                    .buttonStyle(.plain)
                    .accessibilityLabel("Exécuter maintenant")
                }
                .padding(.vertical, 4)
                .swipeActions {
                    Button(role: .destructive) {
                        Task { await deleteRoutine(cron.id) }
                    } label: {
                        Label("Supprimer", systemImage: "trash")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable {
            await loadCrons()
        }
    }

    private func reloadAll() async {
        async let s: () = loadStats()
        async let m: () = loadMemories()
        async let e: () = loadBrainExtras()
        async let c: () = loadCrons()
        _ = await (s, m, e, c)
    }

    private func loadBrainExtras() async {
        guard let client = connection.client else { return }
        if let g = try? await client.fetchBrainGraph(limit: 80) { brainGraph = g }
        if let q = try? await client.fetchBrainQuestions(status: "open") { questions = q }
        if let p = try? await client.fetchBrainProposals(status: "open") { proposals = p }
    }

    private func answerQuestion(_ id: Int, answer: String) async {
        guard let client = connection.client else { return }
        do {
            let res = try await client.answerBrainQuestion(id: id, answer: answer)
            questionAnswers[id] = nil
            showToast(res.message)
            IOSHaptics.success()
            await reloadAll()
        } catch {
            errorMsg = error.localizedDescription
            IOSHaptics.error()
        }
    }

    private func dismissQuestion(_ id: Int) async {
        guard let client = connection.client else { return }
        _ = try? await client.dismissBrainQuestion(id: id)
        await loadBrainExtras()
    }

    private func updateProposal(_ id: Int, status: String) async {
        guard let client = connection.client else { return }
        _ = try? await client.updateBrainProposalStatus(id: id, status: status)
        await loadBrainExtras()
    }

    private func triggerDeepLink() async {
        guard let client = connection.client else { return }
        if let res = try? await client.triggerBrainDeepLink() {
            showToast(res.message)
            try? await Task.sleep(for: .seconds(4))
            await loadBrainExtras()
        }
    }

    private func triggerProactiveRun() async {
        guard let client = connection.client else { return }
        if let res = try? await client.triggerBrainProactiveRun() {
            showToast(res.message)
            try? await Task.sleep(for: .seconds(4))
            await loadBrainExtras()
        }
    }

    private func loadStats() async {
        guard let client = connection.client else { return }
        if let s = try? await client.fetchBrainStats() { stats = s }
    }

    private func loadMemories() async {
        guard let client = connection.client else { return }
        do {
            memories = try await client.fetchBrainMemories(
                kind: selectedKind == "all" ? nil : selectedKind,
                query: query,
                limit: 200
            )
            errorMsg = nil
        } catch {
            if !ChatViewModel.isCancellationError(error) && !Task.isCancelled {
                errorMsg = error.localizedDescription
            }
        }
    }

    private func loadCrons() async {
        guard let client = connection.client else { return }
        do {
            crons = try await client.fetchCrons()
        } catch {
            if !ChatViewModel.isCancellationError(error) && !Task.isCancelled {
                errorMsg = error.localizedDescription
            }
        }
    }

    private func addMemory(_ req: BrainMemoryCreateRequest) async {
        guard let client = connection.client else { return }
        do {
            let res = try await client.addBrainMemory(req)
            showToast(res.message)
            IOSHaptics.success()
            await reloadAll()
        } catch {
            errorMsg = error.localizedDescription
            IOSHaptics.error()
        }
    }

    private func archiveMemory(_ id: Int) async {
        guard let client = connection.client else { return }
        do {
            _ = try await client.deleteBrainMemory(id: id)
            memories.removeAll { $0.id == id }
            showToast("Souvenir archivé")
            await loadStats()
        } catch {
            errorMsg = error.localizedDescription
        }
    }

    private func updateMemory(_ id: Int, req: BrainMemoryUpdateRequest) async {
        guard let client = connection.client else { return }
        do {
            let res = try await client.updateBrainMemory(id: id, request: req)
            showToast(res.message)
            IOSHaptics.success()
            await reloadAll()
        } catch {
            errorMsg = error.localizedDescription
            IOSHaptics.error()
        }
    }

    private func forgetTopic(_ q: String) async {
        let trimmed = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let client = connection.client else { return }
        do {
            let res = try await client.forgetBrainTopic(trimmed)
            showToast(res.message)
            IOSHaptics.success()
            await reloadAll()
        } catch {
            errorMsg = error.localizedDescription
            IOSHaptics.error()
        }
    }

    private func prepareExportMarkdown() async {
        guard let client = connection.client else { return }
        do {
            exportedMarkdown = try await client.exportBrainMarkdown()
        } catch {
            errorMsg = error.localizedDescription
        }
    }

    private func createRoutine(_ req: RoutineCreateRequest) async {
        guard let client = connection.client else { return }
        do {
            let res = try await client.createCronRoutine(req)
            showToast(res.message)
            IOSHaptics.success()
            try? await Task.sleep(for: .milliseconds(300))
            await loadCrons()
        } catch {
            errorMsg = error.localizedDescription
            IOSHaptics.error()
        }
    }

    private func deleteRoutine(_ id: String) async {
        guard let client = connection.client else { return }
        do {
            let res = try await client.deleteCronRoutine(id: id)
            crons.removeAll { $0.id == id }
            showToast(res.message)
            IOSHaptics.light()
        } catch {
            errorMsg = error.localizedDescription
        }
    }

    private func triggerIngest() async {
        guard let client = connection.client else { return }
        ingesting = true
        defer { ingesting = false }
        do {
            let res = try await client.triggerBrainIngest()
            showToast(res.message)
            IOSHaptics.success()
            try? await Task.sleep(for: .seconds(2))
            await reloadAll()
        } catch {
            errorMsg = error.localizedDescription
            IOSHaptics.error()
        }
    }

    private func runCron(_ id: String) async {
        guard let client = connection.client else { return }
        do {
            let res = try await client.runCron(id: id)
            showToast(res.message)
            IOSHaptics.success()
        } catch {
            errorMsg = error.localizedDescription
            IOSHaptics.error()
        }
    }

    private func toggleCron(_ cron: CronJobDTO) async {
        guard let client = connection.client else { return }
        do {
            let res = try await client.toggleCron(id: cron.id, enabled: !cron.enabled)
            showToast(res.message)
            IOSHaptics.light()
            try? await Task.sleep(for: .milliseconds(400))
            await loadCrons()
        } catch {
            errorMsg = error.localizedDescription
            IOSHaptics.error()
        }
    }

    private func showToast(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(for: .seconds(2.8))
            if toast == text { toast = nil }
        }
    }
}

private struct MemoryDetailSheet: View {
    @EnvironmentObject private var theme: IOSThemeStore
    let memory: BrainMemoryDTO
    var onArchive: () -> Void
    var onUpdate: (BrainMemoryUpdateRequest) -> Void
    var onCopied: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var isEditing = false
    @State private var editSubject = ""
    @State private var editContent = ""
    @State private var editTags = ""
    @State private var editImportance = 5

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if isEditing {
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("Sujet", text: $editSubject)
                                .textFieldStyle(.roundedBorder)
                            TextField("Contenu", text: $editContent, axis: .vertical)
                                .lineLimit(4...10)
                                .textFieldStyle(.roundedBorder)
                            TextField("Tags", text: $editTags)
                                .textFieldStyle(.roundedBorder)
                            Stepper("Importance : \(editImportance)/10", value: $editImportance, in: 1...10)
                            Button {
                                onUpdate(BrainMemoryUpdateRequest(
                                    subject: editSubject,
                                    content: editContent,
                                    tags: editTags,
                                    importance: editImportance
                                ))
                                isEditing = false
                                dismiss()
                            } label: {
                                Label("Enregistrer les modifications", systemImage: "checkmark.circle.fill")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(theme.accent)
                        }
                    } else {
                        HStack(spacing: 8) {
                            Text(Humanizer.memoryKindLabel(memory.kind))
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .iosGlassPill(tint: theme.accent)
                            Text("Importance \(memory.importance)/10")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        if !memory.subject.isEmpty {
                            Text(memory.subject)
                                .font(.title3.weight(.bold))
                                .textSelection(.enabled)
                        }
                        Text(memory.content)
                            .font(.body)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .iosGlassCard(cornerRadius: 16)

                        VStack(alignment: .leading, spacing: 6) {
                            if !memory.tags.isEmpty {
                                Label(memory.tags, systemImage: "tag")
                            }
                            if !memory.source.isEmpty {
                                Label("Source : \(memory.source)", systemImage: "link")
                            }
                            if !memory.createdAt.isEmpty {
                                Label(memory.createdAt, systemImage: "clock")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            Button {
                                UIPasteboard.general.string = memory.content
                                IOSHaptics.light()
                                onCopied()
                            } label: {
                                Label("Copier", systemImage: "doc.on.doc")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .iosGlassCard(cornerRadius: 14, tint: theme.accent)

                            Button(role: .destructive) {
                                onArchive()
                                dismiss()
                            } label: {
                                Label("Archiver", systemImage: "archivebox")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .iosGlassCard(cornerRadius: 14, tint: IOSTheme.statusError)
                        }
                    }
                }
                .padding(18)
            }
            .navigationTitle("Souvenir #\(memory.id)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isEditing ? "Annuler" : "Éditer") {
                        if !isEditing {
                            editSubject = memory.subject
                            editContent = memory.content
                            editTags = memory.tags
                            editImportance = memory.importance
                        }
                        isEditing.toggle()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fermer") { dismiss() }
                }
            }
        }
    }
}

private struct AddMemorySheet: View {
    var onSave: (BrainMemoryCreateRequest) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var kind = "fact"
    @State private var subject = ""
    @State private var content = ""
    @State private var tags = ""
    @State private var importance = 6

    private let kinds = ["fact", "infra", "procedure", "preference", "decision", "error_fix"]

    var body: some View {
        NavigationStack {
            Form {
                Picker("Catégorie", selection: $kind) {
                    ForEach(kinds, id: \.self) { Text(Humanizer.memoryKindLabel($0)).tag($0) }
                }
                TextField("Sujet", text: $subject)
                TextField("Contenu du souvenir", text: $content, axis: .vertical)
                    .lineLimit(3...8)
                TextField("Tags (séparés par des virgules)", text: $tags)
                Stepper("Importance : \(importance)", value: $importance, in: 1...10)
            }
            .navigationTitle("Nouveau souvenir")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuler") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Enregistrer") {
                        onSave(BrainMemoryCreateRequest(
                            kind: kind,
                            subject: subject,
                            content: content,
                            tags: tags,
                            importance: importance
                        ))
                        dismiss()
                    }
                    .disabled(content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
