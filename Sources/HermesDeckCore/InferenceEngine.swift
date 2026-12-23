import Foundation

public enum InferenceEngineClient {
    // Dedicated ephemeral session (no disk cache, no cookies, minimal footprint)
    private static let ephemeralSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        cfg.httpCookieStorage = nil
        cfg.timeoutIntervalForRequest = 2.0
        cfg.timeoutIntervalForResource = 3.0
        return URLSession(configuration: cfg)
    }()

    // MARK: - HTTP helpers

    public static func httpGet(_ urlStr: String, timeout: TimeInterval = 1.2) -> (Int, Data?) {
        guard let url = URL(string: urlStr) else { return (0, nil) }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        final class Box: @unchecked Sendable {
            var status = 0
            var body: Data?
        }
        let box = Box()
        let sem = DispatchSemaphore(value: 0)
        ephemeralSession.dataTask(with: req) { data, resp, _ in
            box.status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            box.body = data
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 0.3)
        return (box.status, box.body)
    }

    @discardableResult
    public static func httpPostJSON(_ urlStr: String, payload: [String: Any], timeout: TimeInterval = 2.0) -> (Int, Data?) {
        guard let url = URL(string: urlStr) else { return (0, nil) }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        final class Box: @unchecked Sendable {
            var status = 0
            var body: Data?
        }
        let box = Box()
        let sem = DispatchSemaphore(value: 0)
        ephemeralSession.dataTask(with: req) { data, resp, _ in
            box.status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            box.body = data
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 0.3)
        return (box.status, box.body)
    }

    // MARK: - Context formatting helper

    public static func formatContextLength(_ ctx: Int) -> String {
        guard ctx > 0 else { return "" }
        if ctx >= 1_000_000 { return "\(ctx / 1_000_000)M" }
        if ctx >= 1_024 { return "\(ctx / 1_024)K" }
        return "\(ctx)"
    }

    // MARK: - Pure parsers (unit-testable)

    private static func prometheusValue(_ text: String, key: String) -> Double? {
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") { continue }
            guard line.hasPrefix("\(key) ") || line.hasPrefix("\(key){") else { continue }
            if let lastSpace = line.lastIndex(of: " ") {
                let valStr = line[line.index(after: lastSpace)...].trimmingCharacters(in: .whitespaces)
                if let val = Double(valStr) { return val }
            }
        }
        return nil
    }

    public static func parseSplashMetrics(_ text: String) -> SplashMetrics? {
        guard text.contains("splash_") else { return nil }
        guard let decTok = prometheusValue(text, key: "splash_decode_output_tokens_total"),
              let decWall = prometheusValue(text, key: "splash_decode_wall_milliseconds_total"),
              let preTok = prometheusValue(text, key: "splash_prefill_input_tokens_total"),
              let preWall = prometheusValue(text, key: "splash_prefill_wall_milliseconds_total") else {
            return nil
        }
        return SplashMetrics(
            decodeTokens: decTok,
            decodeWallMs: decWall,
            prefillTokens: preTok,
            prefillWallMs: preWall,
            ttftP50Ms: prometheusValue(text, key: "splash_ttft_p50_milliseconds") ?? 0,
            itlP50Ms: prometheusValue(text, key: "splash_itl_p50_milliseconds") ?? 0,
            decodeAvgTokS: prometheusValue(text, key: "splash_decode_tokens_per_second") ?? 0,
            prefillAvgTokS: prometheusValue(text, key: "splash_prefill_tokens_per_second") ?? 0,
            gpuSharePercent: Int((prometheusValue(text, key: "splash_gpu_share_percent") ?? 100).rounded())
        )
    }

    public static func parseLlamaCppMetrics(_ text: String) -> SplashMetrics? {
        guard text.contains("llamacpp:") else { return nil }
        let decTok = prometheusValue(text, key: "llamacpp:tokens_predicted_total") ?? 0
        let preTok = prometheusValue(text, key: "llamacpp:prompt_tokens_total") ?? 0
        let decAvg = prometheusValue(text, key: "llamacpp:predicted_tokens_seconds") ?? 0
        let preAvg = prometheusValue(text, key: "llamacpp:prompt_tokens_seconds") ?? 0
        let decWallMs = decAvg > 0 ? (decTok / decAvg) * 1000.0 : 0
        let preWallMs = preAvg > 0 ? (preTok / preAvg) * 1000.0 : 0
        return SplashMetrics(
            decodeTokens: decTok,
            decodeWallMs: decWallMs,
            prefillTokens: preTok,
            prefillWallMs: preWallMs,
            ttftP50Ms: 0,
            itlP50Ms: decAvg > 0 ? (1000.0 / decAvg) : 0,
            decodeAvgTokS: decAvg,
            prefillAvgTokS: preAvg,
            gpuSharePercent: 100
        )
    }

    public static func parseOllamaPs(_ data: Data) -> (model: String, vramGB: Double, ctxLabel: String)? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = obj["models"] as? [[String: Any]],
              let first = models.first else {
            return nil
        }
        let name = (first["name"] as? String) ?? (first["model"] as? String) ?? ""
        guard !name.isEmpty else { return nil }
        let vramBytes = (first["size_vram"] as? Double) ?? (first["size"] as? Double) ?? 0
        let vramGB = vramBytes > 0 ? vramBytes / 1_073_741_824.0 : 0
        let ctxInt = (first["context_length"] as? Int) ?? 0
        return (model: name, vramGB: vramGB, ctxLabel: formatContextLength(ctxInt))
    }

    public static func parseOllamaTags(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = obj["models"] as? [[String: Any]],
              let first = models.first else {
            return nil
        }
        return (first["name"] as? String) ?? (first["model"] as? String)
    }

    public static func parseLMStudioModels(_ data: Data) -> (model: String, ctxLabel: String, loaded: Bool)? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["data"] as? [[String: Any]], !arr.isEmpty else {
            return nil
        }
        let chosen = arr.first(where: { ($0["state"] as? String) == "loaded" }) ?? arr[0]
        guard let id = chosen["id"] as? String, !id.isEmpty else { return nil }
        let loaded = (chosen["state"] as? String) == "loaded"
        let ctx = (chosen["loaded_context_length"] as? Int) ?? (chosen["max_context_length"] as? Int) ?? 0
        return (model: id, ctxLabel: formatContextLength(ctx), loaded: loaded)
    }

    public static func parseOpenAIModels(_ data: Data) -> (model: String, ctxLabel: String)? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["data"] as? [[String: Any]],
              let first = arr.first,
              let id = first["id"] as? String, !id.isEmpty else {
            return nil
        }
        let ctx = (first["context_length"] as? Int) ?? (first["max_model_len"] as? Int) ?? 0
        return (model: id, ctxLabel: formatContextLength(ctx))
    }

    // MARK: - Live Probing

    public static func probe(
        baseURL: String,
        preferred: InferenceEngineKind,
        fallbackGpuMemGB: Double = 0
    ) -> EngineSnapshot {
        let cleanURL = baseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleanURL.isEmpty else {
            return EngineSnapshot(detectedEngine: preferred == .auto ? .splash : preferred)
        }

        let order: [InferenceEngineKind]
        switch preferred {
        case .auto:
            order = [.splash, .ollama, .lmStudio, .llamaCpp, .openAICompatible]
        default:
            order = [preferred]
        }

        for engine in order {
            if let snap = probeSingle(cleanURL, engine: engine, fallbackGpuMemGB: fallbackGpuMemGB) {
                return snap
            }
        }

        return EngineSnapshot(
            detectedEngine: preferred == .auto ? .splash : preferred,
            online: false,
            memoryLabel: "Hors ligne",
            supportsGpuShare: preferred == .splash,
            supportsUnload: preferred == .splash || preferred == .ollama
        )
    }

    private static func probeSingle(
        _ baseURL: String,
        engine: InferenceEngineKind,
        fallbackGpuMemGB: Double
    ) -> EngineSnapshot? {
        switch engine {
        case .splash:
            let (mc, md) = httpGet("\(baseURL)/metrics", timeout: 1.0)
            guard mc == 200, let data = md, let text = String(data: data, encoding: .utf8),
                  let metrics = parseSplashMetrics(text) else {
                return nil
            }
            var model = ""
            var ctx = ""
            let (modCode, modData) = httpGet("\(baseURL)/v1/models", timeout: 1.0)
            if modCode == 200, let modData, let parsed = parseOpenAIModels(modData) {
                model = parsed.model
                ctx = parsed.ctxLabel
            }
            let memLabel = fallbackGpuMemGB > 0.5 ? String(format: "%.1f Go", fallbackGpuMemGB) : "OK"
            return EngineSnapshot(
                detectedEngine: .splash,
                online: true,
                modelName: model,
                contextLabel: ctx,
                memoryLabel: memLabel,
                supportsGpuShare: true,
                supportsUnload: true,
                metrics: metrics
            )

        case .ollama:
            let (psCode, psData) = httpGet("\(baseURL)/api/ps", timeout: 1.0)
            if psCode == 200, let psData, let parsed = parseOllamaPs(psData) {
                let mem = parsed.vramGB > 0.1 ? String(format: "%.1f Go", parsed.vramGB) : (fallbackGpuMemGB > 0.5 ? String(format: "%.1f Go", fallbackGpuMemGB) : "OK")
                return EngineSnapshot(
                    detectedEngine: .ollama,
                    online: true,
                    modelName: parsed.model,
                    contextLabel: parsed.ctxLabel,
                    memoryLabel: mem,
                    supportsGpuShare: false,
                    supportsUnload: true,
                    metrics: nil
                )
            }
            let (tCode, tData) = httpGet("\(baseURL)/api/tags", timeout: 1.0)
            if tCode == 200, let tData,
               let obj = try? JSONSerialization.jsonObject(with: tData) as? [String: Any],
               obj["models"] is [[String: Any]] {
                let tag = parseOllamaTags(tData) ?? "Aucun modèle"
                return EngineSnapshot(
                    detectedEngine: .ollama,
                    online: true,
                    modelName: tag,
                    contextLabel: "",
                    memoryLabel: "Prêt",
                    supportsGpuShare: false,
                    supportsUnload: true,
                    metrics: nil
                )
            }
            return nil

        case .lmStudio:
            let (code, data) = httpGet("\(baseURL)/api/v0/models", timeout: 1.0)
            guard code == 200, let data, let parsed = parseLMStudioModels(data) else { return nil }
            let mem = parsed.loaded ? (fallbackGpuMemGB > 0.5 ? String(format: "%.1f Go", fallbackGpuMemGB) : "Chargé") : "Prêt"
            return EngineSnapshot(
                detectedEngine: .lmStudio,
                online: true,
                modelName: parsed.model,
                contextLabel: parsed.ctxLabel,
                memoryLabel: mem,
                supportsGpuShare: false,
                supportsUnload: false,
                metrics: nil
            )

        case .llamaCpp:
            let (mc, md) = httpGet("\(baseURL)/metrics", timeout: 1.0)
            var metrics: SplashMetrics?
            var isLlama = false
            if mc == 200, let md, let text = String(data: md, encoding: .utf8),
               let parsed = parseLlamaCppMetrics(text) {
                metrics = parsed
                isLlama = true
            }
            var model = ""
            var ctx = ""
            let (pc, pd) = httpGet("\(baseURL)/props", timeout: 1.0)
            if pc == 200, let pd,
               let obj = try? JSONSerialization.jsonObject(with: pd) as? [String: Any] {
                if let settings = obj["default_generation_settings"] as? [String: Any],
                   let nCtx = settings["n_ctx"] as? Int {
                    ctx = formatContextLength(nCtx)
                    isLlama = true
                }
                if let alias = obj["model_alias"] as? String {
                    model = alias
                    isLlama = true
                } else if let path = obj["model_path"] as? String {
                    model = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
                    isLlama = true
                }
            }
            guard isLlama else { return nil }
            if model.isEmpty {
                let (modC, modD) = httpGet("\(baseURL)/v1/models", timeout: 1.0)
                if modC == 200, let modD, let parsed = parseOpenAIModels(modD) {
                    model = parsed.model
                    if ctx.isEmpty { ctx = parsed.ctxLabel }
                }
            }
            return EngineSnapshot(
                detectedEngine: .llamaCpp,
                online: true,
                modelName: model,
                contextLabel: ctx,
                memoryLabel: fallbackGpuMemGB > 0.5 ? String(format: "%.1f Go", fallbackGpuMemGB) : "OK",
                supportsGpuShare: false,
                supportsUnload: false,
                metrics: metrics
            )

        case .openAICompatible:
            let (code, data) = httpGet("\(baseURL)/v1/models", timeout: 1.0)
            guard code == 200, let data, let parsed = parseOpenAIModels(data) else { return nil }
            return EngineSnapshot(
                detectedEngine: .openAICompatible,
                online: true,
                modelName: parsed.model,
                contextLabel: parsed.ctxLabel,
                memoryLabel: fallbackGpuMemGB > 0.5 ? String(format: "%.1f Go", fallbackGpuMemGB) : "OK",
                supportsGpuShare: false,
                supportsUnload: false,
                metrics: nil
            )

        case .auto:
            return nil
        }
    }

    public static func fetchMetrics(baseURL: String, engine: InferenceEngineKind) -> SplashMetrics? {
        let cleanURL = baseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        switch engine {
        case .splash:
            let (code, data) = httpGet("\(cleanURL)/metrics", timeout: 1.0)
            guard code == 200, let data, let text = String(data: data, encoding: .utf8) else { return nil }
            return parseSplashMetrics(text)
        case .llamaCpp:
            let (code, data) = httpGet("\(cleanURL)/metrics", timeout: 1.0)
            guard code == 200, let data, let text = String(data: data, encoding: .utf8) else { return nil }
            return parseLlamaCppMetrics(text)
        default:
            return nil
        }
    }

    public static func postSplashGpuShare(baseURL: String, percent: Int) {
        let cleanURL = baseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        httpPostJSON("\(cleanURL)/v1/gpu-share", payload: ["percent": PowerPolicyEngine.clamp(percent)], timeout: 2.0)
    }

    @discardableResult
    public static func unloadOllama(baseURL: String, model: String) -> Bool {
        let cleanURL = baseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let (code, _) = httpPostJSON("\(cleanURL)/api/generate", payload: ["model": model, "keep_alive": 0], timeout: 3.0)
        return code == 200
    }
}
