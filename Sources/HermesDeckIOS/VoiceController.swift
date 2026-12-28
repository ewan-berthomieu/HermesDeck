import AVFoundation
import Foundation
import HermesDeckCore
import Speech

enum VoiceLiveState: Equatable, Sendable {
    case idle
    case listening
    case thinking
    case speaking
}

/// Deterministic Obj-C delegate bridge safe under Swift 6 strict concurrency.
private final class AudioPlayerDelegateBox: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
    var onFinish: (@Sendable () -> Void)?

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let cb = onFinish
        onFinish = nil
        cb?()
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let cb = onFinish
        onFinish = nil
        cb?()
    }
}

private final class SpeechSynthDelegateBox: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    var onFinish: (@Sendable () -> Void)?

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let cb = onFinish
        onFinish = nil
        cb?()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        onFinish = nil
    }
}

@MainActor
final class VoiceController: ObservableObject {
    @Published var state: VoiceLiveState = .idle
    @Published var isRecording = false
    @Published var isSpeaking = false
    @Published var transcript = ""
    @Published var liveAssistantText = ""
    @Published var audioLevel: Double = 0
    @Published var speakReplies = false
    @Published var useMacNaturalTTS = true
    @Published var voiceEngine: String = "kokoro"
    @Published var voiceSpeed: Double = 1.05
    @Published var errorMessage: String?
    @Published var liveHistory: [VoiceChatTurnDTO] = []

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "fr-FR"))
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private let synthesizer = AVSpeechSynthesizer()
    private let synthDelegate = SpeechSynthDelegateBox()
    private let playerDelegate = AudioPlayerDelegateBox()
    private var audioPlayer: AVAudioPlayer?

    private var silenceTimer: Task<Void, Never>?
    private var directChatTask: Task<Void, Never>?
    private var ttsQueueTasks: [Task<Data?, Never>] = []
    private var ttsDrainTask: Task<Void, Never>?
    private var ttsStreamEnded = true
    private var keepSessionWarm = false

    private var autoCommitCallback: ((String) -> Void)?
    private var autoCommitSeconds: TimeInterval?
    private var macClient: RemoteClient?
    private var captureGeneration: Int = 0
    private var hasCommittedCurrentTurn: Bool = false
    private var onPlaybackCompleteAutoLoop: (() -> Void)?

    init() {
        synthesizer.delegate = synthDelegate
    }

    func configure(client: RemoteClient?, engine: String, speed: Double) {
        self.macClient = client
        self.voiceEngine = engine
        self.voiceSpeed = speed
        self.useMacNaturalTTS = (engine != "device")
    }

    func configureMacTTS(client: RemoteClient?) {
        self.macClient = client
    }

    func activateLiveSession() {
        keepSessionWarm = true
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(
            .playAndRecord,
            mode: .spokenAudio,
            options: [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP, .duckOthers]
        )
        try? session.setActive(true)
    }

    func deactivateLiveSession() {
        keepSessionWarm = false
        interruptAll()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func clearLiveHistory() {
        liveHistory = []
        liveAssistantText = ""
        transcript = ""
    }

    func interruptAll() {
        directChatTask?.cancel()
        directChatTask = nil
        stopRecording(clearAutoCommit: true)
        stopSpeaking()
        onPlaybackCompleteAutoLoop = nil
        state = .idle
    }

    // MARK: - Recording (Dictation & Live VAD)

    func toggleRecording(onResult: @escaping (String) -> Void) {
        if isRecording {
            commitCurrentTurnIfNeeded(overrideCallback: onResult)
        } else {
            startRecording(autoCommitAfterSilence: nil, onResult: onResult)
        }
    }

    func startRecording(autoCommitAfterSilence: TimeInterval? = nil, onResult: ((String) -> Void)? = nil) {
        errorMessage = nil
        transcript = ""
        audioLevel = 0
        autoCommitSeconds = autoCommitAfterSilence
        autoCommitCallback = onResult
        hasCommittedCurrentTurn = false
        directChatTask?.cancel()
        directChatTask = nil
        stopSpeaking()

        Task { @MainActor [weak self] in
            guard let self else { return }
            let micGranted = await AVAudioApplication.requestRecordPermission()
            guard micGranted else {
                self.errorMessage = "Autorisation Microphone refusée (Réglages → HermesDeck)."
                self.state = .idle
                return
            }
            let speechStatus = await Self.requestSpeechAuthorization()
            guard speechStatus == .authorized else {
                self.errorMessage = "Autorisation dictée vocale refusée (Réglages → HermesDeck)."
                self.state = .idle
                return
            }
            self.beginAudioCapture()
        }
    }

    private func beginAudioCapture() {
        stopRecording(clearAutoCommit: false)
        captureGeneration += 1
        let gen = captureGeneration
        hasCommittedCurrentTurn = false

        guard let recognizer, recognizer.isAvailable else {
            errorMessage = "Reconnaissance vocale fr-FR indisponible."
            state = .idle
            return
        }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .spokenAudio,
                options: [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP, .duckOthers]
            )
            try session.setActive(true)
        } catch {
            errorMessage = "Erreur session audio : \(error.localizedDescription)"
            state = .idle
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
        Self.installAudioTap(on: inputNode, format: format, request: req) { [weak self] level in
            Task { @MainActor in
                guard let self, self.captureGeneration == gen, self.isRecording else { return }
                self.audioLevel = (self.audioLevel * 0.50) + (level * 0.50)
            }
        }

        audioEngine.prepare()
        do {
            try audioEngine.start()
            isRecording = true
            state = .listening
            IOSHaptics.light()
        } catch {
            errorMessage = "Démarrage micro impossible : \(error.localizedDescription)"
            state = .idle
            return
        }

        recognitionTask = Self.startRecognitionTask(recognizer: recognizer, request: req) { [weak self] text, finished in
            Task { @MainActor in
                guard let self, self.captureGeneration == gen, self.isRecording else { return }
                if let text, !text.isEmpty {
                    self.transcript = text
                    self.armSilenceTimer(generation: gen)
                }
                if finished, self.autoCommitSeconds != nil {
                    self.commitCurrentTurnIfNeeded()
                }
            }
        }
    }

    private func armSilenceTimer(generation: Int) {
        silenceTimer?.cancel()
        guard let delay = autoCommitSeconds, delay > 0 else { return }
        silenceTimer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, self.captureGeneration == generation, self.isRecording else { return }
            self.commitCurrentTurnIfNeeded()
        }
    }

    private func commitCurrentTurnIfNeeded(overrideCallback: ((String) -> Void)? = nil) {
        guard !hasCommittedCurrentTurn else { return }
        hasCommittedCurrentTurn = true
        let finalText = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let cb = overrideCallback ?? autoCommitCallback
        stopRecording(clearAutoCommit: true)
        if !finalText.isEmpty {
            cb?(finalText)
        } else {
            state = .idle
        }
    }

    func stopRecording(clearAutoCommit: Bool = true) {
        captureGeneration += 1
        silenceTimer?.cancel()
        silenceTimer = nil
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        recognitionTask?.cancel()
        request = nil
        recognitionTask = nil
        isRecording = false
        audioLevel = 0
        if clearAutoCommit {
            autoCommitCallback = nil
            autoCommitSeconds = nil
        }
        if !keepSessionWarm && !isSpeaking {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    // MARK: - Fast Direct Voice Chat (Streaming LLM + Pipelined Neural TTS)

    func runDirectVoiceTurn(
        userText: String,
        client: RemoteClient,
        onLoopFinished: (() -> Void)? = nil
    ) {
        let cleaned = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        directChatTask?.cancel()
        stopSpeaking()
        errorMessage = nil
        liveAssistantText = ""
        transcript = cleaned
        state = .thinking
        onPlaybackCompleteAutoLoop = onLoopFinished

        let historySnapshot = Array(liveHistory.suffix(6))
        liveHistory.append(VoiceChatTurnDTO(role: "user", content: cleaned))

        ttsStreamEnded = false
        startDrainLoopIfNeeded()

        directChatTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var sentenceBuffer = ""
            var fullReply = ""

            do {
                let req = VoiceChatRequest(text: cleaned, history: historySnapshot, useBrainContext: true)
                let stream = await client.streamVoiceChat(req)
                for try await delta in stream {
                    if Task.isCancelled { return }
                    fullReply += delta
                    self.liveAssistantText = fullReply
                    sentenceBuffer += delta
                    let ready = VoiceTextCleaner.popCompleteSentences(from: &sentenceBuffer)
                    for sentence in ready {
                        self.enqueueTTSSentence(sentence, client: client)
                    }
                }
                let tail = VoiceTextCleaner.cleanForSpeech(sentenceBuffer)
                if tail.count >= 2 {
                    self.enqueueTTSSentence(tail, client: client)
                }
                if !fullReply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    self.liveHistory.append(VoiceChatTurnDTO(role: "assistant", content: fullReply))
                }
                self.ttsStreamEnded = true
                self.checkQueueDrained()
            } catch {
                self.ttsStreamEnded = true
                if !Task.isCancelled && !ChatViewModel.isCancellationError(error) {
                    self.errorMessage = error.localizedDescription
                    self.state = .idle
                }
            }
        }
    }

    private func enqueueTTSSentence(_ sentence: String, client: RemoteClient) {
        let clean = VoiceTextCleaner.cleanForSpeech(sentence)
        guard !clean.isEmpty else { return }

        if voiceEngine == "device" {
            let marker = Task<Data?, Never> { nil }
            ttsQueueTasks.append(marker)
            speakOnDeviceImmediate(clean)
            return
        }

        let engine = voiceEngine
        let speed = voiceSpeed
        let fetchTask = Task<Data?, Never> {
            try? await client.synthesizeSpeech(text: clean, voice: nil, engine: engine, speed: speed)
        }
        ttsQueueTasks.append(fetchTask)
        startDrainLoopIfNeeded()
    }

    private func startDrainLoopIfNeeded() {
        guard ttsDrainTask == nil else { return }
        ttsDrainTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                if self.ttsQueueTasks.isEmpty {
                    if self.ttsStreamEnded {
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(40))
                    continue
                }
                let nextTask = self.ttsQueueTasks.removeFirst()
                if self.voiceEngine == "device" {
                    continue
                }
                let maybeData = await nextTask.value
                if Task.isCancelled { break }
                if let data = maybeData, data.count > 256 {
                    await self.playAudioDataAwaitingCompletion(data)
                } else {
                    // Graceful fallback to on-device voice if Mac TTS daemon is unreachable
                    self.errorMessage = nil
                }
            }
            self.ttsDrainTask = nil
            self.checkQueueDrained()
        }
    }

    private func playAudioDataAwaitingCompletion(_ data: Data) async {
        do {
            let player = try AVAudioPlayer(data: data)
            player.delegate = playerDelegate
            player.prepareToPlay()
            self.audioPlayer = player
            self.isSpeaking = true
            self.state = .speaking

            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                let once = AtomicOnce()
                self.playerDelegate.onFinish = {
                    if once.trigger() { cont.resume() }
                }
                if !player.play() {
                    if once.trigger() { cont.resume() }
                }
            }
            if self.audioPlayer === player {
                self.audioPlayer = nil
            }
        } catch {
            self.audioPlayer = nil
        }
    }

    private func checkQueueDrained() {
        if ttsStreamEnded && ttsQueueTasks.isEmpty && ttsDrainTask == nil && audioPlayer == nil && !synthesizer.isSpeaking {
            isSpeaking = false
            if state == .speaking || state == .thinking {
                state = .idle
                let loop = onPlaybackCompleteAutoLoop
                onPlaybackCompleteAutoLoop = nil
                loop?()
            }
        }
    }

    // MARK: - Single-Shot TTS (Chat replies)

    func stopSpeaking() {
        ttsDrainTask?.cancel()
        ttsDrainTask = nil
        for t in ttsQueueTasks { t.cancel() }
        ttsQueueTasks.removeAll()
        ttsStreamEnded = true

        playerDelegate.onFinish = nil
        audioPlayer?.stop()
        audioPlayer = nil

        synthDelegate.onFinish = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeaking = false
    }

    func speakIfEnabled(_ text: String) {
        guard speakReplies else { return }
        let clean = VoiceTextCleaner.cleanForSpeech(text)
        guard !clean.isEmpty else { return }
        stopSpeaking()

        if useMacNaturalTTS, let client = macClient, voiceEngine != "device" {
            let short = String(clean.prefix(900))
            let engine = voiceEngine
            let speed = voiceSpeed
            isSpeaking = true
            state = .speaking
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    let data = try await client.synthesizeSpeech(text: short, voice: nil, engine: engine, speed: speed)
                    await self.playAudioDataAwaitingCompletion(data)
                    self.isSpeaking = false
                    if self.state == .speaking { self.state = .idle }
                } catch {
                    self.speakOnDeviceImmediate(String(short.prefix(600)))
                }
            }
            return
        }

        speakOnDeviceImmediate(String(clean.prefix(600)))
    }

    private func speakOnDeviceImmediate(_ text: String) {
        let utt = AVSpeechUtterance(string: text)
        utt.voice = AVSpeechSynthesisVoice(language: "fr-FR")
        utt.rate = Float(min(0.62, max(0.38, 0.50 * voiceSpeed)))
        isSpeaking = true
        state = .speaking
        synthDelegate.onFinish = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.isSpeaking = false
                if self.state == .speaking { self.state = .idle }
                let loop = self.onPlaybackCompleteAutoLoop
                self.onPlaybackCompleteAutoLoop = nil
                loop?()
            }
        }
        synthesizer.speak(utt)
    }

    // MARK: - Nonisolated SDK Bridges (Swift 6 safe)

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
        request: SFSpeechAudioBufferRecognitionRequest,
        onLevel: @escaping @Sendable (Double) -> Void
    ) {
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
            guard let channelData = buffer.floatChannelData?[0] else { return }
            let frameLength = Int(buffer.frameLength)
            guard frameLength > 0 else { return }
            var sum: Float = 0
            for i in 0..<frameLength {
                let sample = channelData[i]
                sum += sample * sample
            }
            let rms = sqrt(sum / Float(frameLength))
            onLevel(Double(min(1.0, max(0.0, rms * 14.0))))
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
}

private final class AtomicOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func trigger() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
