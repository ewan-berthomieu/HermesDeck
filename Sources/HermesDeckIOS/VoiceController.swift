import AVFoundation
import Foundation
import Speech

@MainActor
final class VoiceController: ObservableObject {
    @Published var isRecording = false
    @Published var transcript = ""
    @Published var speakReplies = false
    @Published var errorMessage: String?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "fr-FR"))
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let synthesizer = AVSpeechSynthesizer()

    func toggleRecording(onResult: @escaping (String) -> Void) {
        if isRecording {
            let finalText = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            stopRecording()
            if !finalText.isEmpty {
                onResult(finalText)
            }
        } else {
            startRecording()
        }
    }

    func startRecording() {
        errorMessage = nil
        transcript = ""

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
        stopRecording()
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
                if let text {
                    self.transcript = text
                }
                if finished {
                    self.stopRecording()
                }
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

    func stopRecording() {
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
        if wasRunning {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func speakIfEnabled(_ text: String) {
        guard speakReplies, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let audioSession = AVAudioSession.sharedInstance()
        try? audioSession.setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
        try? audioSession.setActive(true)
        let utterance = AVSpeechUtterance(string: String(text.prefix(1200)))
        utterance.voice = AVSpeechSynthesisVoice(language: "fr-FR")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.speak(utterance)
    }
}
