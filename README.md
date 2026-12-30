<p align="center">
  <img src="Sources/HermesDeck/Resources/AppIcon.png" width="84" alt="MOX / HermesDeck icon">
</p>

<h1 align="center">MOX iOS &amp; HermesDeck</h1>

<p align="center">
  Native SwiftUI <strong>MOX iOS</strong> companion app, shared <code>HermesDeckCore</code> Swift package, and legacy Swift macOS menu bar deck for local <strong>Hermes Agent</strong> stacks on Apple Silicon.
</p>

> **macOS Desktop:** On macOS, the unified Rust + Tauri v2 workspace, menu bar Deck Popover, and Companion Server (`:8742`) now live in [**`mox-desktop`** (`MOX.app v4.2+`)](https://github.com/ewan-berthomieu/mox-desktop). This repository houses the actively maintained **MOX iOS** app (`v2.4+`), the shared `HermesDeckCore` library, and the original Swift macOS app for reference or fallback.

## Architecture

```text
┌──────────────────────────────────────────────────────────────────────┐
│                          Apple Silicon Mac                           │
│                                                                      │
│   Local LLM (Splash / Ollama / LM Studio / llama.cpp)                │
│         ▲                                                            │
│         ▼                                                            │
│   Hermes Agent (127.0.0.1:8642)                                      │
│         ▲                                                            │
│         ▼                                                            │
│   MOX.app (mox-desktop, Rust + Tauri v2)  [or legacy HermesDeck.app] │
│     • Companion Server (:8742 — loopback / LAN / VPN, never 0.0.0.0) │
│     • SSE Proxy with Last-Event-ID + WebSocket /ws/phone-node        │
│     • SQLite + FTS5 Brain + Sentinel + --mcp-iphone-bridge           │
└─────────────────────────────────┬────────────────────────────────────┘
                                  │ Private Wi-Fi / WireGuard / Bonjour
                                  ▼
┌──────────────────────────────────────────────────────────────────────┐
│                        MOX iOS (This Repository)                     │
│  SwiftUI Liquid Glass 3-tab client • Live Voice • Vision • Studio    │
│  Resilient SSE Resume • Sentinel Approvals • 12-tool iPhone MCP Node │
└──────────────────────────────────────────────────────────────────────┘
```

## MOX iOS (`HermesDeckIOS`, iOS 17+ / Liquid Glass on iOS 26+)

- **Calm 3-tab native UI** — Focused navigation (**Chat**, **Activité**, **Plus**) with adaptive Dark/Light neutral styling, collapsible reasoning traces, Markdown rendering, and tool timeline cards.
- **Resilient streaming & background resume** — Live run status, elapsed timer, and Stop button. Dedicated streaming `URLSession` tracks `Last-Event-ID` and automatically resyncs via `GET /v1/runs/{run_id}` on foreground return (`scenePhase`), avoiding false timeout errors when switching apps.
- **Voice Live & Vision** — On-device French dictation (`AVAudioApplication` + `SFSpeechRecognizer`), optional local neural TTS playback, and camera/photo upload for vision-enabled local models.
- **Ephemeral Studio Photo** — Generate or edit images locally on your Mac from your phone (Standard & Ultra tiers) with zero persistent image history.
- **Sentinel, Brain & Routines** — Live approval requests, rule toggles, debounced FTS5 Brain search/edit/export, Cron schedule controls, and real-time Mac Deck telemetry with GPU cap slider (50–100%).
- **iPhone-as-MCP-Node & AppIntents** — Bidirectional RFC 6455 WebSocket exposes 12 tools to Hermes (`EventKit` Calendar/Reminders, `CoreLocation`, `CoreMotion` pedometer, `Contacts`, `UIPasteboard`, and whitelisted Apple Shortcuts), plus Action Button intents (*Ask MOX*, *Save Memory*) and deduplicated additive Brain sync.

## Security & Private Networking

- **Strict private binding** — The Mac Companion Server binds simultaneously to `127.0.0.1`, active VPN tunnel interfaces (`utun*` / `wg*` / `tun*`), and primary LAN (`en0`) — **never `0.0.0.0`**.
- **Automatic failover** — Switches seamlessly between home Wi-Fi, Bonjour mDNS (`.local`), and WireGuard VPN endpoints.
- **Authentication** — Persistent 256-bit Bearer token in `~/.hermes/companion-token` (`chmod 600`), one-time 5-minute QR pairing code, and `Authorization: Bearer` headers on both HTTP and WebSocket `/ws/phone-node`.
- **ATS note** — `iOS/project.yml` allows HTTP loads strictly for private VPN/LAN Companion addresses inside your encrypted WireGuard tunnel or home Wi-Fi.

## Legacy Swift macOS App & Supported Inference Engines

The repository also retains the original Swift macOS menu bar app (`Sources/HermesDeck/`) with built-in `--mcp-memory` and `--mcp-iphone-bridge` stdio servers, native zero-`sudo` Apple Silicon telemetry (`IOAccelerator`, `AppleSmartBattery`), and auto-detection for:

| Engine | Monitored Metrics | Controls |
| --- | --- | --- |
| **Splash** | `/metrics` (decode/prefill live & avg, TTFT, ITL), `/v1/models` | Live `/v1/gpu-share` cap (50–100%), LaunchAgent unload / restart |
| **Ollama** | `/api/ps`, `/api/tags`, VRAM usage | Model unload (`keep_alive: 0`) |
| **LM Studio** | `/api/v0/models` | Status & loaded models |
| **llama.cpp** | `/metrics` (`llamacpp:*`), `/props` | Decode/prefill throughput & context monitoring |
| **OpenAI-compatible** | `/v1/models` (vLLM, MLX-LM, etc.) | Status & active model discovery |

## Requirements

- **macOS 14+** (Apple Silicon recommended; native Liquid Glass on macOS 26+)
- **Swift 6** / Xcode Command Line Tools
- **Xcode + `xcodegen`** (`brew install xcodegen`) to build `HermesDeckIOS` (iOS 17+)

## Quick Start

```bash
git clone https://github.com/ewan-berthomieu/HermesDeck.git
cd HermesDeck

# Run shared core unit tests (SQLite FTS5, MCP, SSE resume, RFC 6455 WS, parsers)
swift test

# iOS companion (MOX iOS)
make ios-project  # Generate iOS/HermesDeckIOS.xcodeproj via XcodeGen
make ios-sim      # Build for generic iOS Simulator
make ios-ipa      # Build unsigned build/HermesDeckIOS-unsigned.ipa for sideloading

# Legacy Swift macOS app (optional — superseded by mox-desktop)
make app          # Build build/HermesDeck.app with AppIcon.icns
make install      # Install ~/Applications/HermesDeck.app and update LaunchAgent
```

## Project Structure

```text
Sources/
  HermesDeckCore/         # Multi-engine client, SSE/WS codecs, SQLite/FTS5 DB, stdio MCP, DTOs
  HermesDeckIOS/          # Native SwiftUI MOX iOS companion app, Phone Node, Voice, Vision, Studio
  HermesDeck/             # Legacy Swift macOS menu bar app, Companion Server & IOKit telemetry
iOS/
  project.yml             # XcodeGen spec for MOX iOS (HermesDeckIOS)
  Assets.xcassets/        # iOS AppIcon asset catalog
Tests/
  HermesDeckCoreTests/    # Unit tests for core logic, FTS5, MCP, SSE resume & RFC 6455 codec
```

## Related Repositories

- [**`mox-desktop`**](https://github.com/ewan-berthomieu/mox-desktop) — Unified Rust + Tauri v2 macOS desktop workspace, menu bar Deck Popover, and Companion Server (`:8742`).

## License

MIT — see [LICENSE](LICENSE).
