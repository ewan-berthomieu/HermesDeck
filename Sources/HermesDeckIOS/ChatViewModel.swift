import Foundation
import HermesDeckCore
import UIKit

@MainActor
final class ChatViewModel: ObservableObject {
    @Published var sessions: [HermesSessionDTO] = []
    @Published var activeSession: HermesSessionDTO?
    @Published var messages: [HermesMessageDTO] = []
    @Published var runs: [HermesRunDTO] = []

    @Published var draftText: String = ""
    @Published var steerText: String = ""
    @Published var reasoningEffort: String = "low"
    @Published var attachedImage: UIImage?
    @Published var isStreaming: Bool = false
    @Published var activeRunId: String?
    @Published var pendingApproval: HermesApprovalDTO?
    @Published var pendingReplyContext: AgentNotificationDTO?
    @Published var commentary: String = ""
    @Published var errorMessage: String?
    @Published var toastMessage: String?

    private var streamTask: Task<Void, Never>?
    private var sessionLoadTask: Task<Void, Never>?
    private var activeRunSessionId: String?
    private var activeAssistantMessageId: String?
    private var lastEventId: String?
    private var pausedForBackground = false
    private weak var connection: ConnectionManager?
    private weak var inbox: NotificationInboxManager?
    private let runsStorageKey = "hd_recent_runs"

    static func isCancellationError(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlErr = error as? URLError, urlErr.code == .cancelled { return true }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
    }

    static func isTransientNetworkError(_ error: Error) -> Bool {
        if let urlErr = error as? URLError {
            switch urlErr.code {
            case .timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost, .dataNotAllowed:
                return true
            default:
                return false
            }
        }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            return [NSURLErrorTimedOut, NSURLErrorNetworkConnectionLost, NSURLErrorNotConnectedToInternet, NSURLErrorCannotConnectToHost, NSURLErrorDataNotAllowed].contains(ns.code)
        }
        return false
    }

    init() {
        loadPersistedRuns()
    }

    func bind(connection: ConnectionManager, inbox: NotificationInboxManager? = nil) {
        self.connection = connection
        if let inbox {
            self.inbox = inbox
        }
    }

    func resetForProfileSwitch() {
        streamTask?.cancel()
        sessionLoadTask?.cancel()
        isStreaming = false
        activeRunId = nil
        activeRunSessionId = nil
        activeAssistantMessageId = nil
        lastEventId = nil
        pausedForBackground = false
        activeSession = nil
        messages = []
        pendingApproval = nil
        pendingReplyContext = nil
        commentary = ""
        errorMessage = nil
    }

    // MARK: - Background / Foreground Seamless Resume

    func handleAppDidEnterBackground() {
        guard isStreaming, activeRunId != nil else { return }
        pausedForBackground = true
        streamTask?.cancel()
        streamTask = nil
        commentary = "MOX continue en arrière-plan…"
    }

    func handleAppDidBecomeActive() async {
        guard let conn = connection, let client = conn.client else { return }

        if let rid = activeRunId {
            pausedForBackground = false
            errorMessage = nil
            let sid = activeRunSessionId ?? activeSession?.id
            let profile = conn.activeProfile
            let assistantId = activeAssistantMessageId ?? {
                if let last = messages.last, last.role == "assistant" { return last.id }
                let created = UUID().uuidString
                messages.append(HermesMessageDTO(id: created, role: "assistant", content: ""))
                return created
            }()

            do {
                let st = try await client.fetchRunStatus(runId: rid, profile: profile)
                let norm = st.status.lowercased()
                let effectiveSid = sid ?? st.sessionId
                switch norm {
                case "completed":
                    if let effectiveSid, !effectiveSid.isEmpty,
                       let refreshed = try? await client.fetchSessionMessages(sessionId: effectiveSid, profile: profile),
                       !refreshed.isEmpty {
                        messages = refreshed
                    } else if let fin = st.finalResponse, !fin.isEmpty,
                              let idx = messages.firstIndex(where: { $0.id == assistantId }),
                              messages[idx].content.isEmpty {
                        messages[idx].content = fin
                    }
                    finishStreaming(runId: rid, status: "completed")
                    await loadSessions()
                case "cancelled", "interrupted", "stopped":
                    if let effectiveSid, !effectiveSid.isEmpty,
                       let refreshed = try? await client.fetchSessionMessages(sessionId: effectiveSid, profile: profile),
                       !refreshed.isEmpty {
                        messages = refreshed
                    }
                    finishStreaming(runId: rid, status: "cancelled")
                case "failed":
                    if let effectiveSid, !effectiveSid.isEmpty,
                       let refreshed = try? await client.fetchSessionMessages(sessionId: effectiveSid, profile: profile),
                       !refreshed.isEmpty {
                        messages = refreshed
                    }
                    errorMessage = st.error ?? "Exécution échouée"
                    finishStreaming(runId: rid, status: "failed")
                default:
                    // Still running / queued / waiting_for_approval -> resume SSE from lastEventId
                    isStreaming = true
                    commentary = "Reprise de la réponse…"
                    activeRunSessionId = effectiveSid
                    activeAssistantMessageId = assistantId
                    startResilientStream(
                        runId: rid,
                        sessionId: effectiveSid,
                        assistantId: assistantId,
                        profile: profile,
                        voice: nil
                    )
                }
            } catch let RemoteClientError.httpStatus(code, _) where code == 404 {
                if let sid, !sid.isEmpty,
                   let refreshed = try? await client.fetchSessionMessages(sessionId: sid, profile: profile),
                   !refreshed.isEmpty {
                    messages = refreshed
                }
                finishStreaming(runId: rid, status: "completed")
                await loadSessions()
            } catch {
                // Network may still be waking up; retry silently once via resilient stream
                if Self.isTransientNetworkError(error) {
                    isStreaming = true
                    commentary = "Reconnexion…"
                    startResilientStream(
                        runId: rid,
                        sessionId: sid,
                        assistantId: assistantId,
                        profile: profile,
                        voice: nil
                    )
                }
            }
            return
        }

        pausedForBackground = false
        guard let sess = activeSession, !isStreaming else { return }
        if let refreshed = try? await client.fetchSessionMessages(sessionId: sess.id, profile: conn.activeProfile),
           !refreshed.isEmpty,
           activeSession?.id == sess.id,
           !isStreaming {
            let prevSig = messages.map { "\($0.role):\($0.content.count):\($0.toolCalls.count)" }
            let nextSig = refreshed.map { "\($0.role):\($0.content.count):\($0.toolCalls.count)" }
            if prevSig != nextSig {
                messages = refreshed
                errorMessage = nil
            }
        }
    }

    private func startResilientStream(
        runId: String,
        sessionId: String?,
        assistantId: String,
        profile: String,
        voice: VoiceController?
    ) {
        streamTask?.cancel()
        activeRunId = runId
        activeRunSessionId = sessionId
        activeAssistantMessageId = assistantId
        isStreaming = true

        streamTask = Task { [weak self] in
            guard let self else { return }
            await self.consumeRunStream(
                runId: runId,
                sessionId: sessionId,
                assistantId: assistantId,
                profile: profile,
                voice: voice
            )
        }
    }

    private func consumeRunStream(
        runId: String,
        sessionId: String?,
        assistantId: String,
        profile: String,
        voice: VoiceController?
    ) async {
        guard let client = connection?.client else { return }
        var sawTerminal = false

        for attempt in 0..<4 {
            if Task.isCancelled || pausedForBackground { return }

            if attempt > 0 {
                try? await Task.sleep(for: .milliseconds(900 * attempt))
                if Task.isCancelled || pausedForBackground { return }

                // Check authoritative status before reconnecting SSE
                do {
                    let st = try await client.fetchRunStatus(runId: runId, profile: profile)
                    let norm = st.status.lowercased()
                    let effSid = sessionId ?? st.sessionId
                    if norm == "completed" {
                        if let effSid, !effSid.isEmpty,
                           let refreshed = try? await client.fetchSessionMessages(sessionId: effSid, profile: profile),
                           !refreshed.isEmpty {
                            messages = refreshed
                        } else if let fin = st.finalResponse, !fin.isEmpty,
                                  let idx = messages.firstIndex(where: { $0.id == assistantId }),
                                  messages[idx].content.isEmpty {
                            messages[idx].content = fin
                        }
                        finishStreaming(runId: runId, status: "completed")
                        IOSHaptics.success()
                        return
                    } else if ["cancelled", "interrupted", "stopped"].contains(norm) {
                        if let effSid, !effSid.isEmpty,
                           let refreshed = try? await client.fetchSessionMessages(sessionId: effSid, profile: profile),
                           !refreshed.isEmpty {
                            messages = refreshed
                        }
                        finishStreaming(runId: runId, status: "cancelled")
                        return
                    } else if norm == "failed" {
                        errorMessage = st.error ?? "Exécution échouée"
                        finishStreaming(runId: runId, status: "failed")
                        IOSHaptics.error()
                        return
                    }
                } catch let RemoteClientError.httpStatus(code, _) where code == 404 {
                    if let sessionId, !sessionId.isEmpty,
                       let refreshed = try? await client.fetchSessionMessages(sessionId: sessionId, profile: profile),
                       !refreshed.isEmpty {
                        messages = refreshed
                    }
                    finishStreaming(runId: runId, status: "completed")
                    return
                } catch {
                    // Continue to next retry if transient
                    if attempt == 3 {
                        if !pausedForBackground && UIApplication.shared.applicationState == .active {
                            errorMessage = error.localizedDescription
                            finishStreaming(runId: runId, status: "failed")
                            IOSHaptics.error()
                        }
                        return
                    }
                    continue
                }
            }

            do {
                let stream = await client.streamRunEventsWithIDs(
                    runId: runId,
                    profile: profile,
                    lastEventId: lastEventId
                )
                for try await item in stream {
                    if Task.isCancelled || pausedForBackground { return }
                    if let eid = item.eventId, !eid.isEmpty {
                        lastEventId = eid
                    }
                    if case .runCompleted = item.event { sawTerminal = true }
                    if case .runFailed = item.event { sawTerminal = true }
                    if case .runCancelled = item.event { sawTerminal = true }
                    self.handleEvent(item.event, assistantId: assistantId, runId: runId, voice: voice)
                }

                if Task.isCancelled || pausedForBackground { return }
                if sawTerminal { return }

                // Stream closed cleanly without terminal event -> verify status on next iteration
                continue
            } catch {
                if Task.isCancelled || Self.isCancellationError(error) || pausedForBackground { return }
                if UIApplication.shared.applicationState != .active {
                    pausedForBackground = true
                    commentary = "MOX continue en arrière-plan…"
                    return
                }
                if Self.isTransientNetworkError(error) && attempt < 3 {
                    commentary = "Reconnexion…"
                    continue
                }
                // Non-transient or retries exhausted: try one final message reload before failing
                if let sessionId, !sessionId.isEmpty,
                   let refreshed = try? await client.fetchSessionMessages(sessionId: sessionId, profile: profile),
                   !refreshed.isEmpty {
                    messages = refreshed
                }
                errorMessage = error.localizedDescription
                finishStreaming(runId: runId, status: "failed")
                IOSHaptics.error()
                return
            }
        }
    }

    func saveMessageToBrain(_ content: String) {
        let cleaned = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let client = connection?.client else { return }
        let title = activeSession?.title ?? "Note MOX"
        Task {
            do {
                let res = try await client.addBrainMemory(BrainMemoryCreateRequest(
                    kind: "fact",
                    subject: String(title.prefix(60)),
                    content: String(cleaned.prefix(2000)),
                    tags: "iphone,chat",
                    importance: 6
                ))
                showToast(res.message)
                IOSHaptics.success()
            } catch {
                errorMessage = error.localizedDescription
                IOSHaptics.error()
            }
        }
    }

    func showToast(_ msg: String) {
        toastMessage = msg
        Task {
            try? await Task.sleep(for: .seconds(2.4))
            if toastMessage == msg { toastMessage = nil }
        }
    }

    // MARK: - Sessions

    func loadSessionsIfNeeded() async {
        guard !isStreaming, pendingReplyContext == nil else { return }
        if sessions.isEmpty {
            await loadSessions()
        }
    }

    func loadSessions() async {
        guard let conn = connection, let client = conn.client else { return }
        do {
            let list = try await client.listSessions(profile: conn.activeProfile, limit: 50)
            sessions = list
            if activeSession == nil, !isStreaming, pendingReplyContext == nil, let first = list.first {
                await selectSession(first)
            }
            errorMessage = nil
        } catch {
            if !Self.isCancellationError(error) && !Task.isCancelled {
                errorMessage = error.localizedDescription
            }
        }
    }

    func selectSession(_ session: HermesSessionDTO) async {
        activeSession = session
        commentary = ""
        pendingApproval = nil
        guard let conn = connection, let client = conn.client else { return }
        do {
            messages = try await client.fetchSessionMessages(sessionId: session.id, profile: conn.activeProfile)
            errorMessage = nil
        } catch {
            if !Self.isCancellationError(error) && !Task.isCancelled {
                errorMessage = error.localizedDescription
            }
        }
    }

    func createNewSession(title: String? = nil) async {
        guard let conn = connection, let client = conn.client else { return }
        do {
            let created = try await client.createSession(title: title, profile: conn.activeProfile)
            sessions.insert(created, at: 0)
            activeSession = created
            messages = []
            commentary = ""
            pendingApproval = nil
            errorMessage = nil
            IOSHaptics.light()
        } catch {
            if !Self.isCancellationError(error) && !Task.isCancelled {
                errorMessage = error.localizedDescription
            }
        }
    }

    func deleteSession(_ session: HermesSessionDTO) async {
        guard let conn = connection, let client = conn.client else { return }
        do {
            try await client.deleteSession(sessionId: session.id, profile: conn.activeProfile)
            sessions.removeAll { $0.id == session.id }
            if activeSession?.id == session.id {
                activeSession = sessions.first
                if let next = activeSession {
                    await selectSession(next)
                } else {
                    messages = []
                }
            }
        } catch {
            if !Self.isCancellationError(error) && !Task.isCancelled {
                errorMessage = error.localizedDescription
            }
        }
    }

    func openSessionById(_ sessionId: String) async {
        if let found = sessions.first(where: { $0.id == sessionId }) {
            await selectSession(found)
        } else {
            let temp = HermesSessionDTO(id: sessionId, title: "Session \(sessionId.prefix(8))", profile: connection?.activeProfile ?? "default")
            await selectSession(temp)
        }
    }

    func openNotificationForReply(_ notif: AgentNotificationDTO) {
        errorMessage = nil
        sessionLoadTask?.cancel()
        if let sid = notif.sessionId, !sid.isEmpty {
            pendingReplyContext = nil
            sessionLoadTask = Task { [weak self] in
                await self?.openSessionById(sid)
            }
        } else {
            activeSession = nil
            messages = []
            pendingApproval = nil
            commentary = ""
            pendingReplyContext = notif
        }
        if let conn = connection {
            inbox?.markRead(notif, using: conn)
        }
    }

    func replyToNotification(_ notif: AgentNotificationDTO, userText: String, voice: VoiceController? = nil) {
        let cleaned = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let conn = connection, let client = conn.client else { return }

        pendingReplyContext = nil
        draftText = ""
        errorMessage = nil
        commentary = ""
        let promptToSend = (notif.sessionId == nil) ? notif.makeReplyPrompt(userReply: cleaned) : cleaned
        let userDisplayText = cleaned

        streamTask?.cancel()
        isStreaming = true
        IOSHaptics.light()

        streamTask = Task { [weak self] in
            guard let self else { return }
            do {
                let targetSessionId: String
                if let existingId = notif.sessionId, !existingId.isEmpty {
                    await self.openSessionById(existingId)
                    targetSessionId = existingId
                } else {
                    let title = "☤ \(String(notif.title.prefix(36)))"
                    let created = try await client.createSession(title: title, profile: conn.activeProfile)
                    self.sessions.insert(created, at: 0)
                    self.activeSession = created
                    self.messages = []
                    targetSessionId = created.id
                    self.inbox?.linkSession(notificationId: notif.id, sessionId: created.id, status: "replied", using: conn)
                }

                self.messages.append(HermesMessageDTO(role: "user", content: userDisplayText))
                let assistantId = UUID().uuidString
                self.messages.append(HermesMessageDTO(id: assistantId, role: "assistant", content: ""))

                let runId = try await client.startRun(
                    sessionId: targetSessionId,
                    input: promptToSend,
                    imageDataURL: nil,
                    reasoningEffort: self.reasoningEffort,
                    profile: conn.activeProfile
                )
                self.activeRunId = runId
                self.activeRunSessionId = targetSessionId
                self.activeAssistantMessageId = assistantId
                self.lastEventId = nil
                self.pausedForBackground = false
                self.upsertRun(HermesRunDTO(
                    runId: runId,
                    sessionId: targetSessionId,
                    status: "running",
                    model: "",
                    profile: conn.activeProfile,
                    lastEvent: "run.started",
                    startedAt: Date()
                ))

                await self.consumeRunStream(
                    runId: runId,
                    sessionId: targetSessionId,
                    assistantId: assistantId,
                    profile: conn.activeProfile,
                    voice: voice
                )
            } catch {
                if !Task.isCancelled && !Self.isCancellationError(error) && !self.pausedForBackground {
                    self.errorMessage = error.localizedDescription
                    self.isStreaming = false
                    IOSHaptics.error()
                }
            }
        }
    }

    func deepDiveNotification(_ notif: AgentNotificationDTO) {
        guard let conn = connection, let client = conn.client else { return }
        pendingReplyContext = nil
        draftText = ""
        errorMessage = nil
        commentary = ""
        sessionLoadTask?.cancel()

        streamTask?.cancel()
        isStreaming = true
        IOSHaptics.light()

        streamTask = Task { [weak self] in
            guard let self else { return }
            do {
                let targetSessionId: String
                if let existingId = notif.sessionId, !existingId.isEmpty {
                    await self.openSessionById(existingId)
                    targetSessionId = existingId
                } else {
                    let title = "☤ \(String(notif.title.prefix(36)))"
                    let created = try await client.createSession(title: title, profile: conn.activeProfile)
                    self.sessions.insert(created, at: 0)
                    self.activeSession = created
                    self.messages = []
                    targetSessionId = created.id
                    self.inbox?.linkSession(notificationId: notif.id, sessionId: created.id, status: "replied", using: conn)
                }

                self.messages.append(HermesMessageDTO(role: "user", content: "Approfondis : \(notif.title)"))
                let assistantId = UUID().uuidString
                self.messages.append(HermesMessageDTO(id: assistantId, role: "assistant", content: ""))

                let runId = try await client.startRun(
                    sessionId: targetSessionId,
                    input: notif.makeDeepDivePrompt(),
                    imageDataURL: nil,
                    reasoningEffort: self.reasoningEffort,
                    profile: conn.activeProfile
                )
                self.activeRunId = runId
                self.activeRunSessionId = targetSessionId
                self.activeAssistantMessageId = assistantId
                self.lastEventId = nil
                self.pausedForBackground = false
                self.upsertRun(HermesRunDTO(
                    runId: runId,
                    sessionId: targetSessionId,
                    status: "running",
                    model: "",
                    profile: conn.activeProfile,
                    lastEvent: "run.started",
                    startedAt: Date()
                ))

                await self.consumeRunStream(
                    runId: runId,
                    sessionId: targetSessionId,
                    assistantId: assistantId,
                    profile: conn.activeProfile,
                    voice: nil
                )
            } catch {
                if !Task.isCancelled && !Self.isCancellationError(error) && !self.pausedForBackground {
                    self.errorMessage = error.localizedDescription
                    self.isStreaming = false
                    IOSHaptics.error()
                }
            }
        }
    }

    // MARK: - Send & Stream Durable Run

    func sendVoiceMessage(_ text: String, voice: VoiceController) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        draftText = cleaned
        sendMessage(voice: voice)
    }

    func sendMessage(voice: VoiceController? = nil) {
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        let img = attachedImage
        guard !text.isEmpty || img != nil else { return }
        if img == nil, let replyCtx = pendingReplyContext {
            replyToNotification(replyCtx, userText: text, voice: voice)
            return
        }
        guard let conn = connection, let client = conn.client else { return }

        let previousRunId = activeRunId
        draftText = ""
        attachedImage = nil
        errorMessage = nil
        commentary = ""

        let imageDataURL = img.flatMap { Self.encodeImageForVision($0) }
        let userMsg = HermesMessageDTO(role: "user", content: text.isEmpty ? "Analyse cette image." : text, hasImage: imageDataURL != nil)
        messages.append(userMsg)

        let assistantId = UUID().uuidString
        messages.append(HermesMessageDTO(id: assistantId, role: "assistant", content: ""))

        streamTask?.cancel()
        isStreaming = true
        IOSHaptics.light()

        streamTask = Task { [weak self] in
            guard let self else { return }
            do {
                if let oldRun = previousRunId {
                    try? await client.stopRun(runId: oldRun, profile: conn.activeProfile)
                    self.updateRunStatus(oldRun, status: "cancelled", lastEvent: "stopped")
                }

                if self.activeSession == nil {
                    let created = try await client.createSession(title: String(text.prefix(40)), profile: conn.activeProfile)
                    self.sessions.insert(created, at: 0)
                    self.activeSession = created
                }
                guard let sessionId = self.activeSession?.id else { return }

                let runId: String
                let effectiveSessionId: String
                do {
                    runId = try await client.startRun(
                        sessionId: sessionId,
                        input: text,
                        imageDataURL: imageDataURL,
                        reasoningEffort: self.reasoningEffort,
                        profile: conn.activeProfile
                    )
                    effectiveSessionId = sessionId
                } catch let RemoteClientError.httpStatus(code, _) where code == 409 {
                    // Active run already owns this session — open a clean sibling session transparently
                    let freshTitle = "☤ \(String(text.prefix(34)))"
                    let fresh = try await client.createSession(title: freshTitle, profile: conn.activeProfile)
                    self.sessions.insert(fresh, at: 0)
                    self.activeSession = fresh
                    effectiveSessionId = fresh.id
                    self.showToast("Nouvelle conversation ouverte")
                    runId = try await client.startRun(
                        sessionId: fresh.id,
                        input: text,
                        imageDataURL: imageDataURL,
                        reasoningEffort: self.reasoningEffort,
                        profile: conn.activeProfile
                    )
                }

                self.activeRunId = runId
                self.activeRunSessionId = effectiveSessionId
                self.activeAssistantMessageId = assistantId
                self.lastEventId = nil
                self.pausedForBackground = false
                self.upsertRun(HermesRunDTO(
                    runId: runId,
                    sessionId: effectiveSessionId,
                    status: "running",
                    model: "",
                    profile: conn.activeProfile,
                    lastEvent: "run.started",
                    startedAt: Date()
                ))

                await self.consumeRunStream(
                    runId: runId,
                    sessionId: effectiveSessionId,
                    assistantId: assistantId,
                    profile: conn.activeProfile,
                    voice: voice
                )
            } catch {
                if !Task.isCancelled && !Self.isCancellationError(error) && !self.pausedForBackground {
                    self.errorMessage = error.localizedDescription
                    if let rid = self.activeRunId {
                        self.finishStreaming(runId: rid, status: "failed")
                    } else {
                        self.isStreaming = false
                    }
                    IOSHaptics.error()
                }
            }
        }
    }

    func reconnectRun(runId: String) {
        guard let conn = connection else { return }
        streamTask?.cancel()
        isStreaming = true
        activeRunId = runId
        pausedForBackground = false
        errorMessage = nil
        let assistantId: String
        if let last = messages.last, last.role == "assistant", activeAssistantMessageId == last.id {
            assistantId = last.id
        } else {
            assistantId = UUID().uuidString
            messages.append(HermesMessageDTO(id: assistantId, role: "assistant", content: ""))
        }
        startResilientStream(
            runId: runId,
            sessionId: activeSession?.id,
            assistantId: assistantId,
            profile: conn.activeProfile,
            voice: nil
        )
    }

    func steerActiveRun() {
        let msg = steerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !msg.isEmpty, let runId = activeRunId, let conn = connection, let client = conn.client else { return }
        steerText = ""
        Task {
            do {
                try await client.steerRun(runId: runId, message: msg, profile: conn.activeProfile)
                IOSHaptics.success()
            } catch {
                errorMessage = error.localizedDescription
                IOSHaptics.error()
            }
        }
    }

    func respondApproval(_ approval: HermesApprovalDTO, choice: String) {
        guard let conn = connection, let client = conn.client else { return }
        Task {
            do {
                try await client.respondApproval(runId: approval.runId, requestId: approval.requestId, choice: choice, profile: conn.activeProfile)
                pendingApproval = nil
                updateRunStatus(approval.runId, status: "running", approval: nil, lastEvent: "approval.responded")
                IOSHaptics.success()
            } catch {
                errorMessage = error.localizedDescription
                IOSHaptics.error()
            }
        }
    }

    func stopActiveRun() {
        guard let runId = activeRunId, let conn = connection, let client = conn.client else {
            streamTask?.cancel()
            isStreaming = false
            return
        }
        streamTask?.cancel()
        Task {
            try? await client.stopRun(runId: runId, profile: conn.activeProfile)
            finishStreaming(runId: runId, status: "cancelled")
            IOSHaptics.warning()
        }
    }

    // MARK: - Event Handling

    private func handleEvent(_ event: HermesRunEventDTO, assistantId: String, runId: String, voice: VoiceController?) {
        guard let idx = messages.firstIndex(where: { $0.id == assistantId }) else { return }

        switch event {
        case .runStarted:
            updateRunStatus(runId, status: "running", lastEvent: "run.started")

        case .messageDelta(let delta):
            messages[idx].content += delta

        case .thinkingDelta(let delta):
            messages[idx].reasoning += delta

        case .commentary(let text):
            commentary = text

        case .toolStarted(let id, let name, let args, let preview):
            let matchIdx: Int? = {
                if !id.isEmpty, let exact = messages[idx].toolCalls.firstIndex(where: { $0.id == id }) {
                    return exact
                }
                return messages[idx].toolCalls.lastIndex(where: { $0.name == name && $0.status == .running })
            }()
            if let ti = matchIdx {
                messages[idx].toolCalls[ti].status = .running
                if !args.isEmpty { messages[idx].toolCalls[ti].argsPreview = args }
                if !preview.isEmpty { messages[idx].toolCalls[ti].resultPreview = preview }
            } else {
                let uniqueId = id.isEmpty ? UUID().uuidString : id
                messages[idx].toolCalls.append(HermesToolCallDTO(id: uniqueId, name: name, argsPreview: args, resultPreview: preview, status: .running))
            }
            updateRunStatus(runId, status: "running", lastEvent: "tool: \(name)")

        case .toolCompleted(let id, let name, let preview):
            let matchIdx: Int? = {
                if !id.isEmpty, let exact = messages[idx].toolCalls.firstIndex(where: { $0.id == id }) {
                    return exact
                }
                return messages[idx].toolCalls.lastIndex(where: { $0.name == name && $0.status == .running })
            }()
            if let ti = matchIdx {
                messages[idx].toolCalls[ti].status = .completed
                if !preview.isEmpty { messages[idx].toolCalls[ti].resultPreview = preview }
            } else {
                let uniqueId = id.isEmpty ? UUID().uuidString : id
                messages[idx].toolCalls.append(HermesToolCallDTO(id: uniqueId, name: name, resultPreview: preview, status: .completed))
            }

        case .toolFailed(let id, let name, let preview):
            let matchIdx: Int? = {
                if !id.isEmpty, let exact = messages[idx].toolCalls.firstIndex(where: { $0.id == id }) {
                    return exact
                }
                return messages[idx].toolCalls.lastIndex(where: { $0.name == name && $0.status == .running })
            }()
            if let ti = matchIdx {
                messages[idx].toolCalls[ti].status = .failed
                if !preview.isEmpty { messages[idx].toolCalls[ti].resultPreview = preview }
            } else {
                let uniqueId = id.isEmpty ? UUID().uuidString : id
                messages[idx].toolCalls.append(HermesToolCallDTO(id: uniqueId, name: name, resultPreview: preview, status: .failed))
            }

        case .subagentStart(let name):
            commentary = "Sous-agent : \(name)"

        case .subagentComplete:
            commentary = ""

        case .approvalRequest(var ap):
            if ap.runId.isEmpty { ap.runId = runId }
            pendingApproval = ap
            updateRunStatus(runId, status: "waiting_approval", approval: ap, lastEvent: "approval.request")
            IOSHaptics.warning()

        case .approvalResponded:
            pendingApproval = nil

        case .runCompleted(let finalResp, _):
            if let finalResp, !finalResp.isEmpty, messages[idx].content.isEmpty {
                messages[idx].content = finalResp
            }
            voice?.speakIfEnabled(messages[idx].content)
            finishStreaming(runId: runId, status: "completed")
            IOSHaptics.success()

        case .runFailed(let msg):
            if messages[idx].content.isEmpty {
                messages[idx].content = "⚠️ Erreur : \(msg)"
            }
            errorMessage = msg
            finishStreaming(runId: runId, status: "failed")
            IOSHaptics.error()

        case .runCancelled:
            finishStreaming(runId: runId, status: "cancelled")

        default:
            break
        }
    }

    private func finishStreaming(runId: String, status: String) {
        isStreaming = false
        commentary = ""
        pausedForBackground = false
        if activeRunId == runId {
            activeRunId = nil
            activeRunSessionId = nil
            activeAssistantMessageId = nil
            lastEventId = nil
        }
        updateRunStatus(runId, status: status, lastEvent: status)
    }

    private func upsertRun(_ run: HermesRunDTO) {
        if let idx = runs.firstIndex(where: { $0.runId == run.runId }) {
            runs[idx] = run
        } else {
            runs.insert(run, at: 0)
            if runs.count > 20 { runs.removeLast(runs.count - 20) }
        }
        persistRuns()
    }

    private func updateRunStatus(_ runId: String, status: String, approval: HermesApprovalDTO? = nil, lastEvent: String) {
        if let idx = runs.firstIndex(where: { $0.runId == runId }) {
            runs[idx].status = status
            runs[idx].lastEvent = lastEvent
            if status != "waiting_approval" {
                runs[idx].pendingApproval = nil
            } else if let approval {
                runs[idx].pendingApproval = approval
            }
            persistRuns()
        }
    }

    private func persistRuns() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(Array(runs.prefix(20))) {
            UserDefaults.standard.set(data, forKey: runsStorageKey)
        }
    }

    private func loadPersistedRuns() {
        guard let data = UserDefaults.standard.data(forKey: runsStorageKey) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let list = try? dec.decode([HermesRunDTO].self, from: data) {
            runs = list.map { run in
                var copy = run
                if copy.status == "running" { copy.status = "interrupted" }
                return copy
            }
        }
    }

    // MARK: - Vision JPEG Resize (<= 1280px)

    private static func encodeImageForVision(_ image: UIImage) -> String? {
        let maxDim: CGFloat = 1280
        let size = image.size
        let scale = min(1.0, maxDim / max(size.width, size.height))
        let target = CGSize(width: size.width * scale, height: size.height * scale)

        let renderer = UIGraphicsImageRenderer(size: target)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let jpeg = resized.jpegData(compressionQuality: 0.78) else { return nil }
        return "data:image/jpeg;base64,\(jpeg.base64EncodedString())"
    }
}
