import AVFoundation
import Foundation
import HermesDeckCore
import Speech

@MainActor
final class VoiceController: ObservableObject {
    @Published var isRecording = false
    @Published var isSpeaking = false
    @Published var transcript = ""
    @Published var speakReplies = false
    @Published var useMacNaturalTTS = true
    @Published var errorMessage: String?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "fr-FR"))
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var silenceTimer: Task<Void, Never>?
    private var autoCommitCallback: ((String) -> Void)?
    private var autoCommitSeconds: TimeInterval?
    private var macClient: RemoteClient?

    func configureMacTTS(client: RemoteClient?) {
        self.macClient = client
    }

    func toggleRecording(onResult: @escaping (String) -> Void) {
        if isRecording {
            let finalText = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            stopRecording()
            if !finalText.isEmpty {
                onResult(finalText)
            }
        } else {
            startRecording(autoCommitAfterSilence: nil, onResult: onResult)
        }
    }

    func startRecording(autoCommitAfterSilence: TimeInterval? = nil, onResult: ((String) -> Void)? = nil) {
        errorMessage = nil
        transcript = ""
        autoCommitSeconds = autoCommitAfterSilence
        autoCommitCallback = onResult
        stopSpeaking()

        Task { @MainActor [weak self] in
            guard let self else { return }
            let micGranted = await AVAudioApplication.requestRecordPermission()
            guard micGranted else {
                self.errorMessage = "Autorisation Microphone refusée (Réglages → HermesDeck)."
                return
            }
            let speechStatus = await Self.requestSpeechAuthorization()
            guard speechStatus == .authorized else {
                self.errorMessage = "Autorisation dictée vocale refusée (Réglages → HermesDeck)."
                return
            }
            self.beginAudioCapture()
        }
    }

    private func beginAudioCapture() {
        stopRecording(clearAutoCommit: false)
        guard let recognizer, recognizer.isAvailable else {
            errorMessage = "Reconnaissance vocale fr-FR indisponible."
            return
        }

        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            errorMessage = "Erreur audio : \(error.localizedDescription)"
            return
        }

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            req.requiresOnDeviceRecognition = true
        }
        request = req

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.removeTap(onBus: 0)
        Self.installAudioTap(on: inputNode, format: format, request: req)

        audioEngine.prepare()
        do {
            try audioEngine.start()
            isRecording = true
            IOSHaptics.light()
        } catch {
            errorMessage = "Démarrage micro impossible : \(error.localizedDescription)"
            return
        }

        recognitionTask = Self.startRecognitionTask(recognizer: recognizer, request: req) { [weak self] text, finished in
            Task { @MainActor in
                guard let self else { return }
                if let text, !text.isEmpty {
                    self.transcript = text
                    self.armSilenceTimer()
                }
                if finished {
                    let committed = self.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                    let cb = self.autoCommitCallback
                    self.stopRecording()
                    if !committed.isEmpty, let cb, self.autoCommitSeconds != nil {
                        cb(committed)
                    }
                }
            }
        }
    }

    private func armSilenceTimer() {
        silenceTimer?.cancel()
        guard let delay = autoCommitSeconds, delay > 0 else { return }
        silenceTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, self.isRecording else { return }
            let final = self.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            let cb = self.autoCommitCallback
            self.stopRecording()
            if !final.isEmpty {
                cb?(final)
            }
        }
    }

    nonisolated private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status)
            }
        }
    }

    nonisolated private static func installAudioTap(
        on inputNode: AVAudioInputNode,
        format: AVAudioFormat,
        request: SFSpeechAudioBufferRecognitionRequest
    ) {
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
    }

    nonisolated private static func startRecognitionTask(
        recognizer: SFSpeechRecognizer,
        request: SFSpeechAudioBufferRecognitionRequest,
        onUpdate: @escaping @Sendable (String?, Bool) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString
            let finished = (error != nil) || (result?.isFinal == true)
            onUpdate(text, finished)
        }
    }

    func stopRecording(clearAutoCommit: Bool = true) {
        silenceTimer?.cancel()
        silenceTimer = nil
        let wasRunning = audioEngine.isRunning || request != nil
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        recognitionTask?.cancel()
        request = nil
        recognitionTask = nil
        isRecording = false
        if clearAutoCommit {
            autoCommitCallback = nil
            autoCommitSeconds = nil
        }
        if wasRunning {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func stopSpeaking() {
        audioPlayer?.stop()
        audioPlayer = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
    }

    func speakIfEnabled(_ text: String) {
        guard speakReplies else { return }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        stopSpeaking()

        if useMacNaturalTTS, let client = macClient {
            isSpeaking = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let data = try await client.synthesizeSpeech(text: String(clean.prefix(800)))
                    let session = AVAudioSession.sharedInstance()
                    try? session.setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
                    try? session.setActive(true)
                    let player = try AVAudioPlayer(data: data)
                    player.prepareToPlay()
                    self.audioPlayer = player
                    player.play()
                    let duration = max(0.5, player.duration)
                    try? await Task.sleep(for: .seconds(duration + 0.2))
                    if self.audioPlayer === player {
                        self.isSpeaking = false
                        self.audioPlayer = nil
                    }
                    return
                } catch {
                    // Fallback seamlessly to local on-device voice
                    self.speakOnDevice(String(clean.prefix(600)))
                }
            }
            return
        }

        speakOnDevice(String(clean.prefix(600)))
    }

    private func speakOnDevice(_ text: String) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
        try? session.setActive(true)
        let utt = AVSpeechUtterance(string: text)
        utt.voice = AVSpeechSynthesisVoice(language: "fr-FR")
        utt.rate = 0.50
        isSpeaking = true
        synthesizer.speak(utt)
        let approxSec = max(1.0, Double(text.count) / 14.0)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(approxSec))
            if self?.synthesizer.isSpeaking == false {
                self?.isSpeaking = false
            }
        }
    }
}
