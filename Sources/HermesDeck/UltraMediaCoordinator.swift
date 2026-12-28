import Foundation
import HermesDeckCore

/// Coordinates safe unloading of the local LLM LaunchAgent (Splash), execution of the heavy
/// uncensored Ultra image model (`Qwen-Image-2.1-Turbo 8-bit` + LoRA), and guaranteed automatic
/// restoration of Muse Glimmer after a configurable grace window.
actor UltraMediaCoordinator {
    static let ultraModelRepo = "OsaurusAI/Qwen-Image-2.1-Turbo-mflux-8bit"
    static let graceSeconds: TimeInterval = 120

    private var isBusy = false
    private var glimmerPausedByUltra = false
    private var graceDeadline: Date?
    private var graceTask: Task<Void, Never>?

    static func ultraLoRAPath() -> String {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".hermes/media-models/qwen21-uncensored-turbo.safetensors")
            .path
    }

    static func findBinary(_ name: String) -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.hermes/media-venv/bin/\(name)",
            "\(home)/.local/bin/\(name)",
            "/opt/homebrew/bin/\(name)",
        ]
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    static func isUltraAvailable() -> Bool {
        let fm = FileManager.default
        return findBinary("mflux-generate-qwen-2.1") != nil
            && findBinary("mflux-generate-qwen-2.1-edit") != nil
            && fm.fileExists(atPath: ultraLoRAPath())
    }

    func statusSnapshot() -> (paused: Bool, graceRemaining: Int) {
        guard glimmerPausedByUltra else { return (false, 0) }
        guard let deadline = graceDeadline else { return (true, Int(Self.graceSeconds)) }
        let rem = max(0, Int(deadline.timeIntervalSinceNow.rounded()))
        return (true, rem)
    }

    func runUltra(request req: MediaGenerateRequest, store: DeckStore?) async -> MediaGenerateResponse {
        guard Self.isUltraAvailable() else {
            return MediaGenerateResponse(ok: false, artifact: nil, message: "Modèle Ultra (Qwen-Image-2.1 8-bit + LoRA) non installé.")
        }
        guard !isBusy else {
            return MediaGenerateResponse(ok: false, artifact: nil, message: "Une génération Ultra est déjà en cours.")
        }

        isBusy = true
        graceTask?.cancel()
        graceTask = nil
        graceDeadline = nil

        defer {
            isBusy = false
            if glimmerPausedByUltra {
                scheduleGraceRestore(store: store, seconds: Self.graceSeconds)
            }
        }

        let isEdit = (req.mode == "edit") && (req.inputImageBase64?.isEmpty == false)
        let binaryName = isEdit ? "mflux-generate-qwen-2.1-edit" : "mflux-generate-qwen-2.1"
        guard let binary = Self.findBinary(binaryName) else {
            return MediaGenerateResponse(ok: false, artifact: nil, message: "Binaire introuvable : \(binaryName)")
        }

        // Unload Muse Glimmer to free ~24 GB unified RAM
        await unloadGlimmerIfRunning(store: store)

        let dir = CompanionServer.artifactsDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = Int(Date().timeIntervalSince1970)
        let filename = isEdit ? "muse_edit_\(stamp).png" : "muse_ultra_\(stamp).png"
        let outURL = dir.appendingPathComponent(filename)

        var tmpInputURL: URL?
        defer {
            if let tmpInputURL {
                try? FileManager.default.removeItem(at: tmpInputURL)
            }
        }

        let safeWidth = max(512, min(1024, (req.width / 16) * 16))
        let safeHeight = max(512, min(1024, (req.height / 16) * 16))
        let safeSteps = max(4, min(12, req.steps))

        var args: [String] = [
            "--model", Self.ultraModelRepo,
            "--lora-paths", Self.ultraLoRAPath(),
            "--lora-scales", "1.0",
            "--prompt", req.prompt,
            "--steps", String(safeSteps),
            "--width", String(safeWidth),
            "--height", String(safeHeight),
            "--output", outURL.path,
        ]

        if isEdit, let rawB64 = req.inputImageBase64 {
            let cleanB64: String
            if let comma = rawB64.firstIndex(of: ","), rawB64.hasPrefix("data:") {
                cleanB64 = String(rawB64[rawB64.index(after: comma)...])
            } else {
                cleanB64 = rawB64
            }
            guard let imgData = Data(base64Encoded: cleanB64, options: .ignoreUnknownCharacters) else {
                return MediaGenerateResponse(ok: false, artifact: nil, message: "Image source invalide.")
            }
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("hd_ultra_in_\(UUID().uuidString).png")
            do {
                try imgData.write(to: tmp, options: .atomic)
                tmpInputURL = tmp
                args.append(contentsOf: ["--image-paths", tmp.path])
            } catch {
                return MediaGenerateResponse(ok: false, artifact: nil, message: "Écriture image source échouée.")
            }
        }

        let (ok, errText) = await Task.detached(priority: .utility) { () -> (Bool, String) in
            let p = Process()
            let errPipe = Pipe()
            p.executableURL = URL(fileURLWithPath: binary)
            p.arguments = args
            var env = ProcessInfo.processInfo.environment
            env["TQDM_DISABLE"] = "1"
            p.environment = env
            p.standardOutput = FileHandle.nullDevice
            p.standardError = errPipe
            guard (try? p.run()) != nil else { return (false, "Lancement impossible") }
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            let errStr = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return (p.terminationStatus == 0 && FileManager.default.fileExists(atPath: outURL.path), String(errStr.suffix(260)))
        }.value

        if ok, let size = (try? FileManager.default.attributesOfItem(atPath: outURL.path)[.size]) as? Int {
            let art = ArtifactDTO(name: filename, sizeBytes: size, mimeType: "image/png", modifiedAt: Date(), urlPath: "/api/artifacts/file/\(filename)")
            let modeLabel = isEdit ? "Retouche Ultra" : "Image Ultra"
            return MediaGenerateResponse(ok: true, artifact: art, message: "\(modeLabel) générée (\(safeWidth)×\(safeHeight)) · Glimmer en pause 2 min")
        }
        let msg = errText.isEmpty ? "Échec génération Ultra" : "Erreur Ultra : \(errText)"
        return MediaGenerateResponse(ok: false, artifact: nil, message: msg)
    }

    func restoreGlimmerIfPaused(store: DeckStore?) async {
        guard glimmerPausedByUltra else { return }
        await restoreGlimmerNow(store: store)
    }

    @discardableResult
    func restoreGlimmerNow(store: DeckStore?) async -> RemoteActionResponse {
        graceTask?.cancel()
        graceTask = nil
        graceDeadline = nil

        guard let store else {
            glimmerPausedByUltra = false
            return RemoteActionResponse(ok: false, message: "Store indisponible")
        }

        let (label, plist, unloadedURL) = await MainActor.run {
            (store.splashLaunchLabel, store.splashPlistPath, store.splashUnloadedURL)
        }
        guard !label.isEmpty, !plist.isEmpty else {
            glimmerPausedByUltra = false
            return RemoteActionResponse(ok: false, message: "LaunchAgent Splash introuvable")
        }

        try? FileManager.default.removeItem(at: unloadedURL)
        let uid = getuid()
        await Task.detached(priority: .userInitiated) {
            let (code, _) = DeckTelemetry.runSync("/bin/launchctl", args: ["bootstrap", "gui/\(uid)", plist])
            if code != 0 {
                _ = DeckTelemetry.runSync("/bin/launchctl", args: ["kickstart", "-k", "gui/\(uid)/\(label)"])
            }
        }.value

        glimmerPausedByUltra = false
        await MainActor.run {
            store.splashUnloaded = false
            store.refreshAll(force: true)
        }

        // Wait briefly for Splash health endpoint so UI reflects recovery
        for _ in 0..<12 {
            if await Self.isSplashReachable() {
                await MainActor.run { store.refreshAll(force: true) }
                return RemoteActionResponse(ok: true, message: "Muse Glimmer relancé et prêt")
            }
            try? await Task.sleep(for: .milliseconds(700))
        }
        return RemoteActionResponse(ok: true, message: "Relance de Muse Glimmer en cours…")
    }

    private func unloadGlimmerIfRunning(store: DeckStore?) async {
        guard let store else { return }
        let (label, unloadedURL, cacheDir) = await MainActor.run {
            (store.splashLaunchLabel, store.splashUnloadedURL, store.cacheDir)
        }
        guard !label.isEmpty else { return }
        guard await Self.isSplashReachable() || glimmerPausedByUltra else { return }

        let uid = getuid()
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try? "1\n".write(to: unloadedURL, atomically: true, encoding: .utf8)
        glimmerPausedByUltra = true

        await MainActor.run {
            store.splashUnloaded = true
            store.splashHealthy = false
            store.splashMemLabel = "Mode Ultra"
        }

        await Task.detached(priority: .userInitiated) {
            _ = DeckTelemetry.runSync("/bin/launchctl", args: ["bootout", "gui/\(uid)/\(label)"])
        }.value

        // Wait up to 6s for port 8000 to close and RAM to release
        for _ in 0..<12 {
            if !(await Self.isSplashReachable()) { break }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    private func scheduleGraceRestore(store: DeckStore?, seconds: TimeInterval) {
        graceTask?.cancel()
        graceDeadline = Date().addingTimeInterval(seconds)
        graceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            await self.restoreGlimmerIfPaused(store: store)
        }
    }

    private static func isSplashReachable() async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:8000/v1/models") else { return false }
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.0
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse {
                return (200..<500).contains(http.statusCode)
            }
            return false
        } catch {
            return false
        }
    }
}
