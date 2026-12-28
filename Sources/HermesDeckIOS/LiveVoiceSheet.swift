import SwiftUI

struct LiveVoiceSheet: View {
    @ObservedObject var voice: VoiceController
    @ObservedObject var chatVM: ChatViewModel
    @ObservedObject var connection: ConnectionManager
    @Environment(\.dismiss) private var dismiss

    @State private var pulse = false
    @State private var autoSendEnabled = true

    private var lastAssistantText: String {
        chatVM.messages.last(where: { $0.role == "assistant" })?.content ?? ""
    }

    var body: some View {
        NavigationStack {
            ZStack {
                IOSAmbientBackdrop()

                VStack(spacing: 28) {
                    Spacer()

                    ZStack {
                        Circle()
                            .fill(orbColor.opacity(0.18))
                            .frame(width: pulse ? 230 : 190, height: pulse ? 230 : 190)
                            .animation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true), value: pulse)

                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [orbColor.opacity(0.95), orbColor.opacity(0.45), IOSTheme.secondaryAccent.opacity(0.35)],
                                    center: .center,
                                    startRadius: 12,
                                    endRadius: 85
                                )
                            )
                            .frame(width: 150, height: 150)
                            .overlay(
                                Image(systemName: orbIcon)
                                    .font(.system(size: 46, weight: .light))
                                    .foregroundStyle(.white)
                            )
                            .shadow(color: orbColor.opacity(0.45), radius: 24)
                    }
                    .onTapGesture { handleOrbTap() }

                    VStack(spacing: 8) {
                        Text(stateLabel)
                            .font(.title3.weight(.semibold))
                        Text(voice.isRecording ? (voice.transcript.isEmpty ? "Je t'écoute…" : voice.transcript) : lastAssistantText.prefix(200).description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(4)
                            .padding(.horizontal, 28)
                    }

                    Spacer()

                    VStack(spacing: 14) {
                        Toggle("Envoi auto après pause vocale", isOn: $autoSendEnabled)
                            .font(.caption)
                            .padding(.horizontal, 28)

                        Toggle("Voix naturelle Mac (Vivienne / offline)", isOn: $voice.useMacNaturalTTS)
                            .font(.caption)
                            .padding(.horizontal, 28)

                        HStack(spacing: 22) {
                            Button {
                                voice.stopSpeaking()
                                voice.stopRecording()
                            } label: {
                                Image(systemName: "stop.fill")
                                    .font(.title3)
                                    .frame(width: 56, height: 56)
                                    .iosGlassCard(cornerRadius: 28, tint: IOSTheme.statusError)
                            }
                            .buttonStyle(.plain)

                            Button {
                                handleOrbTap()
                            } label: {
                                Image(systemName: voice.isRecording ? "arrow.up" : "mic.fill")
                                    .font(.title2.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 72, height: 72)
                                    .background(orbColor, in: Circle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.bottom, 22)
                    }
                }
            }
            .navigationTitle("Mode Voix Live")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Terminer") {
                        voice.stopRecording()
                        voice.stopSpeaking()
                        dismiss()
                    }
                }
            }
            .onAppear {
                pulse = true
                voice.speakReplies = true
                voice.configureMacTTS(client: connection.client)
            }
        }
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
        return "Touche l'orbe pour parler"
    }

    private func handleOrbTap() {
        voice.configureMacTTS(client: connection.client)
        if voice.isSpeaking {
            voice.stopSpeaking()
        }
        if voice.isRecording {
            voice.toggleRecording { text in
                chatVM.draftText = text
                chatVM.sendMessage(voice: voice)
            }
        } else {
            if autoSendEnabled {
                voice.startRecording(autoCommitAfterSilence: 1.8) { text in
                    chatVM.draftText = text
                    chatVM.sendMessage(voice: voice)
                }
            } else {
                voice.startRecording()
            }
        }
    }
}
