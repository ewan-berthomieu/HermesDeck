<p align="center">
  <img src="Sources/HermesDeck/Resources/AppIcon.png" width="84" alt="HermesDeck icon">
</p>

<h1 align="center">HermesDeck</h1>

<p align="center">
  Lightweight native macOS menu bar app, Liquid Glass control deck, VPN Companion Server, and native SwiftUI iOS client for local <strong>Hermes</strong> and multi-engine LLM stacks on Apple Silicon.
</p>

## Supported Inference Engines

Auto-detects or connects explicitly to your local inference backend:

| Engine | Monitored Metrics | Controls |
| --- | --- | --- |
| **Splash** | `/metrics` (decode/prefill live & avg, TTFT, ITL), `/v1/models` | Live `/v1/gpu-share` cap (50–100%), LaunchAgent unload / restart |
| **Ollama** | `/api/ps`, `/api/tags`, VRAM usage | Model unload (`keep_alive: 0`) |
| **LM Studio** | `/api/v0/models` | Status & loaded models |
| **llama.cpp** | `/metrics` (`llamacpp:*`), `/props` | Decode/prefill throughput & context monitoring |
| **OpenAI-compatible** | `/v1/models` (vLLM, MLX-LM, etc.) | Status & active model discovery |

## Built-in SQLite + FTS5 Memory & Native MCP Servers

HermesDeck stores, searches (BM25 with `LIKE` fallback), filters, deduplicates (`upsertContextMemory`), and archives persistent memories directly in `~/.hermes/brain/brain.db`.

It ships with **two native zero-dependency stdio MCP servers**:

### 1. Memory MCP (`--mcp-memory`)

```bash
~/Applications/HermesDeck.app/Contents/MacOS/HermesDeck --mcp-memory
```

Exposed tools: `brain_remember`, `brain_recall`, `brain_forget`, `brain_stats`, and `brain_link`.

You can connect it in 1 click from the **Cerveau** tab (never overwrites an existing `brain-memory` setup), or add it manually to `~/.hermes/config.yaml`:

```yaml
mcp_servers:
  hermesdeck-memory:
    command: ~/Applications/HermesDeck.app/Contents/MacOS/HermesDeck
    args:
      - --mcp-memory
    enabled: true
```

### 2. iPhone Bridge MCP (`--mcp-iphone-bridge`)

Bridges Hermes tool calls to the paired iPhone over the bidirectional RFC 6455 WebSocket (`/ws/phone-node`):

```bash
~/Applications/HermesDeck.app/Contents/MacOS/HermesDeck --mcp-iphone-bridge
```

12 exposed tools: `iphone_status`, `iphone_calendar_list`, `iphone_calendar_create`, `iphone_reminders_list`, `iphone_reminders_create`, `iphone_reminders_complete`, `iphone_location_get`, `iphone_activity_get`, `iphone_contacts_search`, `iphone_clipboard_get`, `iphone_clipboard_set`, and `iphone_shortcut_run` (whitelist enforced on iOS).

## Companion Server (VPN / LAN) & iOS App (`HermesDeckIOS`)

HermesDeck macOS v2.6 includes a native `Network.framework` Companion Server that lets you pilot Hermes and your Mac from the native SwiftUI iOS companion app:

- **Strict private binding** — binds simultaneously to `127.0.0.1`, active VPN tunnel interfaces (`utun*` / `wg*` / `tun*`), and primary LAN (`en0`) — **never `0.0.0.0`**. Uses a debounced `NWPathMonitor` to rebind automatically when Wi-Fi or VPN changes.
- **Security** — persistent 256-bit Bearer token in `~/.hermes/companion-token` (`chmod 600`), one-time 5-minute static QR pairing code, `Authorization: Bearer` headers on both HTTP and WebSocket `/ws/phone-node`, and zero-buffering SSE reverse proxy to Hermes `api_server`.
- **iOS features (`HermesDeckIOS`, iOS 17+ / Liquid Glass on iOS 26+)**:
  - **Agent** — shared Hermes sessions, streaming Markdown, collapsible `_thinking`, tool timeline cards, interactive approvals, *Steer* + *Stop*, profile & effort selectors, Muse Vision camera/photo upload, on-device French voice dictation (`AVAudioApplication` + `SFSpeechRecognizer`), clean 2-row multiline composer, and message context menu (*Copy* / *Save to Brain*).
  - **Runs** — persisted recent runs history, pending approvals, reconnect SSE stream.
  - **Mac Deck** — live CPU/GPU/RAM/Watts/Bypass/Decode/Prefill sparklines, GPU cap slider (50–100%), Splash unload/restart, Gateway toggle.
  - **Brain & Crons** — debounced FTS5 search, full memory detail sheet, add/archive, *Ingest conversations*, *iPhone → Brain Sync*, Cron run & pause/enable toggles.
  - **iPhone-as-MCP-Node & Auto-Sync** — `EventKit` Calendar/Reminders, `CoreLocation`, `CoreMotion` pedometer (`CMPedometer`), `Contacts`, `UIPasteboard`, whitelisted Apple Shortcuts, Action Button `AppIntents` (*Ask Hermes*, *Save Memory*), and deduplicated additive Brain sync (iCloud Calendar disabled by default to avoid duplicating macOS).
- **ATS note** — `iOS/project.yml` allows HTTP loads for private VPN/LAN Companion addresses inside your encrypted WireGuard tunnel or home Wi-Fi.

## Telemetry, Power Policy & UI

- **Zero-`sudo` Apple Silicon telemetry** — native Mach CPU/RAM, IOKit `IOAccelerator` GPU utilization & memory, and `AppleSmartBattery` / `PowerTelemetryData` wall power draw, bypass status, cycle count, and health.
- **Power-aware battery policy** — automatic GPU cap and optional model unload thresholds with hysteresis for Splash / Ollama.
- **Launch at Login & single-instance guard** — toggle automatic startup directly from **Activité & Réglages** (`SMAppService` with automatic LaunchAgent fallback for ad-hoc builds).
- **Native macOS appearance & glass** — follows System Light/Dark mode, Reduce Transparency accessibility setting, Accent color (System / subtle Sage / Graphite), and toggleable ambient backdrop depth.

## Requirements

- macOS 14+ (Apple Silicon recommended; native Liquid Glass on macOS 26+)
- Swift 6 / Xcode Command Line Tools (to build macOS)
- Xcode + `xcodegen` (`brew install xcodegen`) to build `HermesDeckIOS` (iOS 17+)

## Quick Start

```bash
git clone https://github.com/ewan-berthomieu/HermesDeck.git
cd HermesDeck

# macOS
make test         # Run HermesDeckCore unit tests (SQLite FTS5, upsert, MCP, WebSocket RFC 6455, parsers)
make app          # Build build/HermesDeck.app with AppIcon.icns
make install      # Install ~/Applications/HermesDeck.app and update LaunchAgent

# iOS
make ios-project  # Generate iOS/HermesDeckIOS.xcodeproj via XcodeGen
make ios-sim      # Build for generic iOS Simulator
make ios-ipa      # Build unsigned build/HermesDeckIOS-unsigned.ipa for AltStore/sideloading
```

If installing a prebuilt ad-hoc macOS release `.zip`, clear the quarantine attribute before opening:

```bash
xattr -cr ~/Applications/HermesDeck.app
```

## Project Structure

```text
Sources/
  HermesDeckCore/         # Multi-engine client, SQLite/FTS5 DB, stdio MCP servers, Remote/PhoneNode/WS codec
  HermesDeck/             # Menu bar popover, 5-tab dashboard, Companion Server, WebSocket Hub, IOKit telemetry
  HermesDeckIOS/          # Native SwiftUI Liquid Glass iOS app, Phone Node, AppIntents, FR Voice
iOS/
  project.yml             # XcodeGen spec for HermesDeckIOS
  Assets.xcassets/        # iOS AppIcon asset catalog
Tests/
  HermesDeckCoreTests/    # Unit tests for core logic, FTS5, upsert, MCP, SSE, and RFC 6455 codec
```

## License

MIT — see [LICENSE](LICENSE).
