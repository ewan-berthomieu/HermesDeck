import SwiftUI

struct LiveVoiceSheet: View {
    @EnvironmentObject var theme: IOSThemeStore
    @ObservedObject var voice: VoiceController
    @ObservedObject var chatVM: ChatViewModel
    @ObservedObject var connection: ConnectionManager
    @Environment(\.dismiss) private var dismiss

    @State private var directMode = true
    @State private var continuousLoop = true

    private var activeUserText: String {
        if directMode {
            return voice.transcript
        }
        return voice.isRecording
            ? voice.transcript
            : (chatVM.messages.last(where: { $0.role == "user" })?.content ?? "")
    }

    private var activeAssistantText: String {
        if directMode {
            return voice.liveAssistantText
        }
        return chatVM.messages.last(where: { $0.role == "assistant" })?.content ?? ""
    }

    private var effectiveState: VoiceLiveState {
        if voice.isRecording { return .listening }
        if voice.isSpeaking { return .speaking }
        if (!directMode && chatVM.isStreaming) || voice.state == .thinking { return .thinking }
        return .idle
    }

    var body: some View {
        NavigationStack {
            ZStack {
                IOSAmbientBackdrop()

                VStack(spacing: 16) {
                    // Mode switcher: Direct ultra-rapide vs Agent outils
                    Picker("Mode", selection: $directMode) {
                        Text("Direct (~1,5 s)").tag(true)
                        Text("Agent (Outils)").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 18)
                    .padding(.top, 6)

                    // Live status badge
                    HStack(spacing: 7) {
                        Circle()
                            .fill(orbColor)
                            .frame(width: 8, height: 8)
                        Text(stateLabel)
                            .font(.caption.weight(.semibold))
                        if directMode {
                            Text("· \(engineShortLabel)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .iosGlassPill(tint: orbColor)

                    if let err = voice.errorMessage ?? (!directMode ? chatVM.errorMessage : nil) {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(IOSTheme.statusError)
                            Text(err)
                                .font(.caption)
                                .lineLimit(2)
                            Spacer()
                            Button {
                                voice.errorMessage = nil
                                chatVM.errorMessage = nil
                            } label: {
                                Image(systemName: "xmark").font(.caption2)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .iosGlassCard(cornerRadius: 12, tint: IOSTheme.statusError)
                        .padding(.horizontal, 18)
                    }

                    Spacer(minLength: 0)

                    // Fixed-frame reactive orb (ZERO jumping / ZERO frame animation)
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                        let t = context.date.timeIntervalSinceReferenceDate
                        let wave = (sin(t * 2.8) + 1.0) * 0.5
                        let level: Double = {
                            switch effectiveState {
                            case .listening: return max(0.10, voice.audioLevel)
                            case .speaking: return 0.42 + 0.30 * wave
                            case .thinking: return 0.24 + 0.18 * wave
                            case .idle: return 0.05 * wave
                            }
                        }()

                        ZStack {
                            Circle()
                                .fill(orbColor.opacity(0.12))
                                .frame(width: 190, height: 190)
                                .scaleEffect(1.0 + 0.12 * wave + 0.24 * level)

                            Circle()
                                .strokeBorder(orbColor.opacity(0.32), lineWidth: 1.5)
                                .frame(width: 162, height: 162)
                                .scaleEffect(1.0 + 0.07 * wave + 0.14 * level)

                            Circle()
                                .fill(
                                    RadialGradient(
                                        colors: [orbColor.opacity(0.95), orbColor.opacity(0.55), IOSTheme.secondaryAccent.opacity(0.32)],
                                        center: .topLeading,
                                        startRadius: 10,
                                        endRadius: 92
                                    )
                                )
                                .frame(width: 132, height: 132)
                                .overlay {
                                    Circle().strokeBorder(.white.opacity(0.30), lineWidth: 1)
                                }
                                .overlay {
                                    Image(systemName: orbIcon)
                                        .font(.system(size: 40, weight: .light))
                                        .foregroundStyle(.white)
                                }
                                .shadow(color: orbColor.opacity(0.45), radius: 22)
                                .scaleEffect(1.0 + 0.07 * level)
                        }
                        .frame(width: 240, height: 240)
                        .contentShape(Circle())
                        .onTapGesture { handleOrbTap() }
                    }

                    // Clean live conversation card
                    VStack(alignment: .leading, spacing: 10) {
                        if !activeUserText.isEmpty {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "person.wave.2.fill")
                                    .font(.caption)
                                    .foregroundStyle(voice.isRecording ? IOSTheme.statusError : .secondary)
                                    .padding(.top, 2)
                                Text(activeUserText)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(3)
                                Spacer(minLength: 0)
                            }
                        } else if voice.isRecording {
                            Text("Parle naturellement…")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }

                        if !activeUserText.isEmpty && (!activeAssistantText.isEmpty || effectiveState == .thinking) {
                            Divider().opacity(0.25)
                        }

                        if effectiveState == .thinking && activeAssistantText.isEmpty {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Je réfléchis…")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        } else if !activeAssistantText.isEmpty {
                            ScrollView {
                                Text(activeAssistantText)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxHeight: 112)
                        } else if !voice.isRecording {
                            Text("Touche l'orbe pour démarrer une discussion vocale fluide en français.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
                    .iosGlassCard(cornerRadius: 18)
                    .padding(.horizontal, 18)

                    Spacer(minLength: 0)

                    // Compact 3-button dock
                    HStack(spacing: 24) {
                        Button {
                            voice.interruptAll()
                            if !directMode && chatVM.isStreaming {
                                chatVM.stopActiveRun()
                            }
                            IOSHaptics.light()
                        } label: {
                            Image(systemName: "stop.fill")
                                .font(.title3)
                                .foregroundStyle(IOSTheme.statusError)
                                .frame(width: 56, height: 56)
                                .iosGlassCard(cornerRadius: 28, tint: IOSTheme.statusError)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Arrêter")

                        Button {
                            handleOrbTap()
                        } label: {
                            Image(systemName: effectiveState == .listening ? "arrow.up" : "mic.fill")
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 74, height: 74)
                                .background(orbColor, in: Circle())
                                .shadow(color: orbColor.opacity(0.42), radius: 14)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(effectiveState == .listening ? "Envoyer" : "Parler")

                        Button {
                            continuousLoop.toggle()
                            theme.voiceContinuousLoop = continuousLoop
                            IOSHaptics.light()
                        } label: {
                            Image(systemName: continuousLoop ? "repeat.circle.fill" : "repeat.circle")
                                .font(.title2)
                                .foregroundStyle(continuousLoop ? theme.accentPreset.color : .secondary)
                                .frame(width: 56, height: 56)
                                .iosGlassCard(cornerRadius: 28, tint: continuousLoop ? theme.accentPreset.color : nil)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Boucle mains-libres")
                    }
                    .padding(.bottom, 18)
                }
            }
            .navigationTitle("Mode Voix Live")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") {
                        voice.deactivateLiveSession()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        voice.interruptAll()
                        if directMode {
                            voice.clearLiveHistory()
                        } else {
                            Task { await chatVM.createNewSession(title: "Voix Live") }
                        }
                        IOSHaptics.light()
                    } label: {
                        Image(systemName: "plus.bubble")
                    }
                    .accessibilityLabel("Nouvelle conversation")
                }
            }
            .onAppear {
                directMode = theme.voiceDirectMode
                continuousLoop = theme.voiceContinuousLoop
                voice.speakReplies = true
                voice.configure(client: connection.client, engine: theme.voiceEngine, speed: theme.voiceSpeed)
                voice.activateLiveSession()
                chatVM.errorMessage = nil
                voice.errorMessage = nil
            }
            .onDisappear {
                voice.deactivateLiveSession()
            }
        }
    }

    private var engineShortLabel: String {
        switch theme.voiceEngine {
        case "qwen3-tts": return "Qwen3 FR"
        case "device": return "iPhone"
        default: return "Kokoro FR"
        }
    }

    private var orbColor: Color {
        switch effectiveState {
        case .listening: return IOSTheme.statusError
        case .thinking: return IOSTheme.secondaryAccent
        case .speaking: return IOSTheme.statusOK
        case .idle: return theme.accentPreset.color
        }
    }

    private var orbIcon: String {
        switch effectiveState {
        case .listening: return "waveform"
        case .thinking: return "sparkles"
        case .speaking: return "speaker.wave.2.fill"
        case .idle: return "mic.fill"
        }
    }

    private var stateLabel: String {
        switch effectiveState {
        case .listening: return "À l'écoute…"
        case .thinking: return "Réponse en cours…"
        case .speaking: return "Hermes parle…"
        case .idle: return "Touche pour parler"
        }
    }

    private func handleOrbTap() {
        voice.configure(client: connection.client, engine: theme.voiceEngine, speed: theme.voiceSpeed)

        // Barge-in when speaking or thinking
        if effectiveState == .speaking || effectiveState == .thinking {
            voice.interruptAll()
            if !directMode && chatVM.isStreaming {
                chatVM.stopActiveRun()
            }
            startListeningTurn()
            return
        }

        if voice.isRecording {
            voice.toggleRecording { text in
                dispatchUtterance(text)
            }
        } else {
            startListeningTurn()
        }
    }

    private func startListeningTurn() {
        voice.startRecording(autoCommitAfterSilence: 1.1) { text in
            dispatchUtterance(text)
        }
    }

    private func dispatchUtterance(_ text: String) {
        if directMode, let client = connection.client {
            voice.runDirectVoiceTurn(userText: text, client: client) {
                if continuousLoop {
                    startListeningTurn()
                }
            }
        } else {
            chatVM.sendVoiceMessage(text, voice: voice)
        }
    }
}
