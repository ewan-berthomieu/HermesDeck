import Cocoa
import HermesDeckCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var dashboardWindow: NSWindow?
    private let store = DeckStore()
    private var slowTimer: Timer?
    private var fastTimer: Timer?
    private var popoverVisible = false
    private var dashboardVisible = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--render-screenshots"), idx + 1 < args.count {
            renderScreenshotsAndExit(to: args[idx + 1])
            return
        }

        NSApp.setActivationPolicy(.accessory)

        if let icon = AppIconLoader.image {
            NSApp.applicationIconImage = icon
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
        }
        statusItem = item

        store.onStatusChange = { [weak self] in self?.updateStatusIcon() }
        store.onAppearanceChange = { [weak self] in self?.applyAppearance() }
        store.onOpenDashboard = { [weak self] tab in
            self?.popover.performClose(nil)
            self?.openDashboard(tab: tab)
        }

        popover.behavior = .transient
        popover.delegate = self
        let popHost = NSHostingController(rootView: PopoverView(store: store, telemetry: store.telemetry))
        popHost.view.wantsLayer = true
        popHost.view.layer?.backgroundColor = NSColor.clear.cgColor
        popover.contentViewController = popHost

        applyAppearance()
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("ai.hermes.deck.openDashboard"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.openDashboard(tab: self?.store.selectedTab ?? .overview)
            }
        }
        store.refreshAll(force: true)
        store.refreshTelemetry()
        updateStatusIcon()
        updateTimers()
    }

    private func updateTimers() {
        slowTimer?.invalidate()
        slowTimer = nil
        fastTimer?.invalidate()
        fastTimer = nil

        if popoverVisible || dashboardVisible {
            fastTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.store.refreshTelemetry() }
            }
            slowTimer = Timer.scheduledTimer(withTimeInterval: 8.0, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.store.refreshAll() }
            }
        } else {
            // Mode veille ultra-léger quand aucune fenêtre n'est visible !
            slowTimer = Timer.scheduledTimer(withTimeInterval: 20.0, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.store.refreshBackgroundPolicyOnly() }
            }
        }
    }

    func popoverWillShow(_ notification: Notification) {
        popoverVisible = true
        updateTimers()
    }

    func popoverDidClose(_ notification: Notification) {
        popoverVisible = false
        updateTimers()
    }

    private func applyAppearance() {
        let target: NSAppearance?
        switch store.config.appearanceMode {
        case .system: target = nil
        case .light: target = NSAppearance(named: .aqua)
        case .dark: target = NSAppearance(named: .darkAqua)
        }
        NSApp.appearance = target
        popover.appearance = target
        dashboardWindow?.appearance = target
    }

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        if !store.gatewayRunning || !store.splashHealthy {
            let img = NSImage(systemSymbolName: "sparkles.rectangle.stack", accessibilityDescription: "HermesDeck")
            img?.isTemplate = true
            button.image = img
        } else if !store.onACPower {
            let img = NSImage(systemSymbolName: "battery.75percent", accessibilityDescription: "HermesDeck")
            img?.isTemplate = true
            button.image = img
        } else if store.ecoForced {
            let img = NSImage(systemSymbolName: "film.fill", accessibilityDescription: "HermesDeck")
            img?.isTemplate = true
            button.image = img
        } else {
            button.image = AppIconLoader.makeMenuBarTemplateImage()
        }
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            applyAppearance()
            store.refreshAll()
            store.refreshTelemetry()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func openDashboard(tab: DeckTab) {
        store.selectedTab = tab
        if let icon = AppIconLoader.image {
            NSApp.applicationIconImage = icon
        }
        if let win = dashboardWindow {
            dashboardVisible = true
            updateTimers()
            applyAppearance()
            NSApp.setActivationPolicy(.regular)
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let host = NSHostingController(rootView: DashboardView(store: store))
        host.view.wantsLayer = true
        host.view.layer?.backgroundColor = NSColor.clear.cgColor

        let win = NSWindow(contentViewController: host)
        win.title = "HermesDeck"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isOpaque = false
        win.backgroundColor = .clear
        win.isMovableByWindowBackground = true
        win.hasShadow = true
        win.setContentSize(NSSize(width: 1080, height: 700))
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self
        dashboardWindow = win
        dashboardVisible = true
        updateTimers()
        applyAppearance()
        store.refreshAll()
        store.refreshTelemetry()
        NSApp.setActivationPolicy(.regular)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === dashboardWindow {
            dashboardWindow?.contentViewController = nil
            dashboardWindow = nil
            dashboardVisible = false
            updateTimers()
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private func renderScreenshotsAndExit(to dir: String) {
        let outURL = URL(fileURLWithPath: dir)
        try? FileManager.default.createDirectory(at: outURL, withIntermediateDirectories: true)

        if let icon = AppIconLoader.image {
            NSApp.applicationIconImage = icon
        }

        store.refreshAll(force: true)
        store.refreshTelemetry()
        RunLoop.current.run(until: Date().addingTimeInterval(2.5))
        store.refreshTelemetry()
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))

        let t = store.telemetry
        if t.cpuHistory.count < 8 {
            t.cpuHistory = [14, 18, 24, 19, 28, 22, 16, max(t.systemStats.cpuPercent, 9)]
        }
        if t.gpuHistory.count < 8 {
            t.gpuHistory = [8, 26, 48, 38, 62, 41, 29, t.systemStats.gpuPercent]
        }
        if t.ramHistory.count < 8 {
            let r = t.systemStats.ramPercent > 0 ? t.systemStats.ramPercent : 82
            t.ramHistory = [r - 4, r - 3, r - 1, r - 2, r + 1, r, r - 0.5, r]
        }
        if t.powerWattsHistory.count < 8 {
            let w = max(t.powerInfo.systemLoadWatts, 7.5)
            t.powerWattsHistory = [w * 0.85, w * 1.12, w * 0.94, w * 1.24, w * 1.05, w * 0.90, w * 0.98, w]
        }
        if t.decodeHistory.count < 8 {
            let d = t.splashDecodeAvgTokS ?? 187
            t.decodeHistory = [d * 0.72, d * 0.84, d * 0.91, d * 0.96, d * 1.04, d * 0.99, d * 1.02, d]
        }

        func savePNG<V: View>(_ view: V, size: NSSize, dark: Bool, name: String) {
            let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            NSApp.setActivationPolicy(.regular)
            NSApp.appearance = appearance

            let wrapped = view
                .frame(width: size.width, height: size.height)
                .environment(\.colorScheme, dark ? .dark : .light)
                .preferredColorScheme(dark ? .dark : .light)
            let host = NSHostingView(rootView: wrapped)
            host.frame = NSRect(origin: .zero, size: size)
            let win = NSWindow(
                contentRect: NSRect(origin: CGPoint(x: 120, y: 120), size: size),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.isOpaque = false
            win.backgroundColor = .clear
            win.hasShadow = false
            win.appearance = appearance
            win.contentView = host
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.45))
            host.layoutSubtreeIfNeeded()

            let target = outURL.appendingPathComponent(name)
            let (code, _) = DeckTelemetry.runSync("/usr/sbin/screencapture", args: ["-l", "\(win.windowNumber)", "-x", "-o", target.path])
            if code == 0, FileManager.default.fileExists(atPath: target.path) {
                print("SAVED (screencapture) \(target.path)")
            } else if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds),
                      let png = { host.cacheDisplay(in: host.bounds, to: rep); return rep.representation(using: .png, properties: [:]) }() {
                try? png.write(to: target)
                print("SAVED (fallback) \(target.path)")
            }
            win.close()
        }

        savePNG(PopoverView(store: store, telemetry: store.telemetry), size: NSSize(width: 412, height: 615), dark: true, name: "popover_dark.png")
        savePNG(PopoverView(store: store, telemetry: store.telemetry), size: NSSize(width: 412, height: 615), dark: false, name: "popover_light.png")

        for (tab, slug) in [
            (DeckTab.overview, "overview"),
            (DeckTab.energy, "energy"),
            (DeckTab.brain, "brain"),
            (DeckTab.crons, "crons"),
            (DeckTab.settings, "settings"),
        ] {
            store.selectedTab = tab
            if tab == .brain {
                store.brainKindFilter = "preference"
                savePNG(DashboardView(store: store), size: NSSize(width: 1080, height: 700), dark: true, name: "brain_preferences_dark.png")
                store.brainKindFilter = "all"
            }
            savePNG(DashboardView(store: store), size: NSSize(width: 1080, height: 700), dark: true, name: "\(slug)_dark.png")
            if tab == .overview || tab == .settings {
                savePNG(DashboardView(store: store), size: NSSize(width: 1080, height: 700), dark: false, name: "\(slug)_light.png")
            }
        }

        NSApp.terminate(nil)
    }
}

// Headless native MCP stdio server mode (no AppKit window!)
if CommandLine.arguments.contains("--mcp-memory") {
    let db = BrainDatabase(dbPath: BrainDatabase.defaultPath)
    db.ensureSchema()
    let server = MCPMemoryServer(database: db)
    server.runStdioLoop()
    exit(0)
}

// Single-instance guard (skip for --render-screenshots so verification can run live)
if !CommandLine.arguments.contains("--render-screenshots") {
    let myPID = ProcessInfo.processInfo.processIdentifier
    let bundleID = Bundle.main.bundleIdentifier ?? "ai.hermes.deck"
    let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        .filter { $0.processIdentifier != myPID }
    if !others.isEmpty {
        DistributedNotificationCenter.default().post(
            name: Notification.Name("ai.hermes.deck.openDashboard"),
            object: nil
        )
        exit(0)
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
