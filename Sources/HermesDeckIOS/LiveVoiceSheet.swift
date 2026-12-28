import SwiftUI

struct LiveVoiceSheet: View {
    @ObservedObject var voice: VoiceController
    @ObservedObject var chatVM: ChatViewModel
    @ObservedObject var connection: ConnectionManager
    @Environment(\.dismiss) private var dismiss

    @State private var autoSendEnabled = true

    private var lastUserText: String {
        if voice.isRecording {
            return voice.transcript
        }
        return chatVM.messages.last(where: { $0.role == "user" })?.content ?? ""
    }

    private var lastAssistantText: String {
        chatVM.messages.last(where: { $0.role == "assistant" })?.content ?? ""
    }

    var body: some View {
        NavigationStack {
            ZStack {
                IOSAmbientBackdrop()

                VStack(spacing: 18) {
                    // Status pill
                    HStack(spacing: 7) {
                        Circle()
                            .fill(orbColor)
                            .frame(width: 8, height: 8)
                        Text(stateLabel)
                            .font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .iosGlassPill(tint: orbColor)
                    .padding(.top, 8)

                    if let err = chatVM.errorMessage ?? voice.errorMessage {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(IOSTheme.statusError)
                            Text(err)
                                .font(.caption)
                                .lineLimit(2)
                            Spacer()
                            Button {
                                chatVM.errorMessage = nil
                                voice.errorMessage = nil
                            } label: {
                                Image(systemName: "xmark").font(.caption2)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .iosGlassCard(cornerRadius: 12, tint: IOSTheme.statusError)
                        .padding(.horizontal, 18)
                    }

                    Spacer(minLength: 4)

                    // Strictly fixed-frame orb — zero frame animation, zero jumping/drifting!
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                        let t = context.date.timeIntervalSinceReferenceDate
                        let wave = (sin(t * 2.6) + 1.0) * 0.5
                        let level = voice.isRecording ? voice.audioLevel : (voice.isSpeaking ? 0.45 + 0.3 * wave : (chatVM.isStreaming ? 0.25 + 0.2 * wave : 0.08 * wave))
                        let outerScale = 1.0 + 0.14 * wave + 0.22 * level
                        let midScale = 1.0 + 0.08 * wave + 0.14 * level
                        let coreScale = 1.0 + 0.06 * level

                        ZStack {
                            Circle()
                                .fill(orbColor.opacity(0.11))
                                .frame(width: 190, height: 190)
                                .scaleEffect(outerScale)

                            Circle()
                                .strokeBorder(orbColor.opacity(0.32), lineWidth: 1.5)
                                .frame(width: 164, height: 164)
                                .scaleEffect(midScale)

                            Circle()
                                .fill(
                                    RadialGradient(
                                        colors: [orbColor.opacity(0.96), orbColor.opacity(0.55), IOSTheme.secondaryAccent.opacity(0.32)],
                                        center: .topLeading,
                                        startRadius: 10,
                                        endRadius: 96
                                    )
                                )
                                .frame(width: 132, height: 132)
                                .overlay {
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.32), lineWidth: 1)
                                }
                                .overlay {
                                    Image(systemName: orbIcon)
                                        .font(.system(size: 40, weight: .light))
                                        .foregroundStyle(.white)
                                }
                                .shadow(color: orbColor.opacity(0.45), radius: 22)
                                .scaleEffect(coreScale)
                        }
                        .frame(width: 240, height: 240)
                        .contentShape(Circle())
                        .onTapGesture { handleOrbTap() }
                    }

                    // Live conversation card (you + Hermes streaming reply)
                    VStack(alignment: .leading, spacing: 10) {
                        if !lastUserText.isEmpty {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "person.wave.2.fill")
                                    .font(.caption)
                                    .foregroundStyle(voice.isRecording ? IOSTheme.statusError : .secondary)
                                    .padding(.top, 2)
                                Text(lastUserText)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(3)
                                Spacer(minLength: 0)
                            }
                        } else if voice.isRecording {
                            Text("Parle naturellement… je t'écoute.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }

                        if !lastUserText.isEmpty && (!lastAssistantText.isEmpty || chatVM.isStreaming) {
                            Divider().opacity(0.25)
                        }

                        if chatVM.isStreaming && lastAssistantText.isEmpty {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Hermes prépare sa réponse…")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        } else if !lastAssistantText.isEmpty {
                            ScrollView {
                                Text(lastAssistantText)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxHeight: 115)
                        } else if !voice.isRecording {
                            Text("Touche l'orbe ci-dessus pour poser une question à voix haute.")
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

                    Spacer(minLength: 4)

                    // Compact pill toggles
                    HStack(spacing: 10) {
                        pillToggle("Envoi auto", icon: "timer", isOn: $autoSendEnabled)
                        pillToggle("Voix Mac", icon: "speaker.wave.2.fill", isOn: $voice.useMacNaturalTTS)
                    }
                    .padding(.horizontal, 18)

                    // Ergonomic 3-button dock
                    HStack(spacing: 24) {
                        Button {
                            voice.stopSpeaking()
                            voice.stopRecording()
                            if chatVM.isStreaming {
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
                            Image(systemName: voice.isRecording ? "arrow.up" : "mic.fill")
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 74, height: 74)
                                .background(orbColor, in: Circle())
                                .shadow(color: orbColor.opacity(0.4), radius: 14)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(voice.isRecording ? "Envoyer" : "Parler")

                        Button {
                            voice.stopRecording()
                            voice.stopSpeaking()
                            Task {
                                await chatVM.createNewSession(title: "Voix Live")
                            }
                            IOSHaptics.light()
                        } label: {
                            Image(systemName: "plus.bubble")
                                .font(.title3)
                                .foregroundStyle(.primary)
                                .frame(width: 56, height: 56)
                                .iosGlassCard(cornerRadius: 28)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Nouvelle session vocale")
                    }
                    .padding(.bottom, 18)
                }
            }
            .navigationTitle("Mode Voix Live")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Fermer") {
                        voice.stopRecording()
                        voice.stopSpeaking()
                        dismiss()
                    }
                }
            }
            .onAppear {
                voice.speakReplies = true
                voice.configureMacTTS(client: connection.client)
                chatVM.errorMessage = nil
                voice.errorMessage = nil
            }
            .onDisappear {
                voice.stopRecording()
            }
        }
    }

    private func pillToggle(_ title: String, icon: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
            IOSHaptics.light()
        } label: {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isOn.wrappedValue ? IOSTheme.accent : .secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .iosGlassPill(tint: isOn.wrappedValue ? IOSTheme.accent : nil)
        }
        .buttonStyle(.plain)
    }

    private var orbColor: Color {
        if voice.isRecording { return IOSTheme.statusError }
        if chatVM.isStreaming { return IOSTheme.secondaryAccent }
        if voice.isSpeaking { return IOSTheme.statusOK }
        return IOSTheme.accent
    }

    private var orbIcon: String {
        if voice.isRecording { return "waveform" }
        if chatVM.isStreaming { return "sparkles" }
        if voice.isSpeaking { return "speaker.wave.2.fill" }
        return "mic.fill"
    }

    private var stateLabel: String {
        if voice.isRecording { return "À l'écoute…" }
        if chatVM.isStreaming { return "Hermes réfléchit…" }
        if voice.isSpeaking { return "Hermes parle…" }
        return "Prêt à écouter"
    }

    private func handleOrbTap() {
        voice.configureMacTTS(client: connection.client)
        if voice.isSpeaking {
            voice.stopSpeaking()
        }
        if voice.isRecording {
            voice.toggleRecording { text in
                chatVM.sendVoiceMessage(text, voice: voice)
            }
        } else {
            if autoSendEnabled {
                voice.startRecording(autoCommitAfterSilence: 1.8) { text in
                    chatVM.sendVoiceMessage(text, voice: voice)
                }
            } else {
                voice.startRecording()
            }
        }
    }
}
