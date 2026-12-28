import Foundation
import HermesDeckCore

/// Manages an isolated, sandboxed headless Chromium instance on the Mac for Live Browser previews
/// and human takeover (`pausedForUser`). Never touches the user's personal browser or profile.
final class LiveBrowserController: @unchecked Sendable {
    private let lock = NSLock()
    private let profileDir: URL
    private let screenshotFile: URL
    private var history: [String] = []
    private var historyIndex: Int = -1
    private var currentURL: String = ""
    private var currentTitle: String = ""
    private var pausedForUser: Bool = false
    private var lastScreenshot: Data?
    private var updatedAt: Date?

    init() {
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".hermes")
        self.profileDir = base.appendingPathComponent("browser-live-profile")
        self.screenshotFile = base.appendingPathComponent("cache/live_browser_frame.png")
    }

    static func findChromiumBinary() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "\(home)/.hermes/tools/chromium-1254/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing",
            "\(home)/.hermes/tools/chromium-1248/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing",
            "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
            "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func status() -> LiveBrowserStatusDTO {
        lock.lock()
        defer { lock.unlock() }
        return LiveBrowserStatusDTO(
            running: !currentURL.isEmpty,
            url: currentURL,
            title: currentTitle,
            pausedForUser: pausedForUser,
            hasScreenshot: lastScreenshot != nil,
            updatedAt: updatedAt
        )
    }

    func screenshotData() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return lastScreenshot
    }

    func navigate(url rawURL: String, pushHistory: Bool = true) async -> LiveBrowserStatusDTO {
        var target = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !target.hasPrefix("http://") && !target.hasPrefix("https://") {
            target = "https://" + target
        }
        guard let parsed = URL(string: target),
              let scheme = parsed.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return status()
        }

        let captured = await captureWithChromium(url: target)
        let title = await fetchPageTitle(url: target) ?? (parsed.host ?? target)

        let dto = lock.withLock { () -> LiveBrowserStatusDTO in
            currentURL = target
            currentTitle = title
            if let captured, !captured.isEmpty {
                lastScreenshot = captured
            }
            updatedAt = Date()
            if pushHistory {
                if historyIndex + 1 < history.count {
                    history = Array(history.prefix(historyIndex + 1))
                }
                if history.last != target {
                    history.append(target)
                    historyIndex = history.count - 1
                }
            }
            return LiveBrowserStatusDTO(
                running: true,
                url: currentURL,
                title: currentTitle,
                pausedForUser: pausedForUser,
                hasScreenshot: lastScreenshot != nil,
                updatedAt: updatedAt
            )
        }
        return dto
    }

    func perform(action: String) async -> LiveBrowserStatusDTO {
        switch action.lowercased() {
        case "pause":
            lock.withLock {
                pausedForUser = true
                updatedAt = Date()
            }
            return status()
        case "resume":
            lock.withLock {
                pausedForUser = false
                updatedAt = Date()
            }
            return status()
        case "reload":
            let cur = lock.withLock { currentURL }
            guard !cur.isEmpty else { return status() }
            return await navigate(url: cur, pushHistory: false)
        case "back":
            let prev: String? = lock.withLock {
                guard historyIndex > 0 else { return nil }
                historyIndex -= 1
                return history[historyIndex]
            }
            guard let prev else { return status() }
            return await navigate(url: prev, pushHistory: false)
        case "close":
            lock.withLock {
                currentURL = ""
                currentTitle = ""
                pausedForUser = false
                lastScreenshot = nil
                history.removeAll()
                historyIndex = -1
                updatedAt = Date()
            }
            try? FileManager.default.removeItem(at: screenshotFile)
            return status()
        default:
            return status()
        }
    }

    private func captureWithChromium(url: String) async -> Data? {
        guard let bin = Self.findChromiumBinary() else { return nil }
        let fm = FileManager.default
        try? fm.createDirectory(at: profileDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: screenshotFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: screenshotFile)

        let outPath = screenshotFile.path
        let profPath = profileDir.path
        return await Task.detached(priority: .utility) { () -> Data? in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: bin)
            proc.arguments = [
                "--headless=new",
                "--disable-gpu",
                "--no-first-run",
                "--no-default-browser-check",
                "--hide-scrollbars",
                "--window-size=1280,860",
                "--virtual-time-budget=5000",
                "--user-data-dir=\(profPath)",
                "--screenshot=\(outPath)",
                url,
            ]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            do {
                try proc.run()
            } catch {
                return nil
            }
            let deadline = Date().addingTimeInterval(15)
            while proc.isRunning && Date() < deadline {
                usleep(100_000)
            }
            if proc.isRunning {
                proc.terminate()
            }
            return try? Data(contentsOf: URL(fileURLWithPath: outPath))
        }.value
    }

    private func fetchPageTitle(url: String) async -> String? {
        guard let u = URL(string: url) else { return nil }
        var req = URLRequest(url: u, timeoutInterval: 4)
        req.setValue("Mozilla/5.0 HermesDeckLocal/3.0", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        let sample = String(decoding: data.prefix(65536), as: UTF8.self)
        guard let rx = try? NSRegularExpression(pattern: #"<title[^>]*>(.*?)</title>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let range = NSRange(sample.startIndex..<sample.endIndex, in: sample)
        guard let m = rx.firstMatch(in: sample, range: range),
              let r = Range(m.range(at: 1), in: sample) else { return nil }
        let title = String(sample[r]).trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        return title.isEmpty ? nil : String(title.prefix(100))
    }
}
