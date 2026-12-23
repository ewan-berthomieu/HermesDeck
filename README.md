<p align="center">
  <img src="Sources/HermesDeck/Resources/AppIcon.png" width="84" alt="HermesDeck icon">
</p>

<h1 align="center">HermesDeck</h1>

<p align="center">
  Lightweight native macOS menu bar app and Liquid Glass control deck for local <strong>Hermes</strong> and multi-engine LLM stacks on Apple Silicon.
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

## Built-in SQLite + FTS5 Memory & MCP Server

HermesDeck stores, searches (BM25 with `LIKE` fallback), filters, and archives persistent memories directly in `~/.hermes/brain/brain.db`.

It ships with a **native zero-dependency stdio MCP server**:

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

## Telemetry, Power Policy & UI

- **Zero-`sudo` Apple Silicon telemetry** — native Mach CPU/RAM, IOKit `IOAccelerator` GPU utilization & memory, and `AppleSmartBattery` / `PowerTelemetryData` wall power draw, bypass status, cycle count, and health.
- **Power-aware battery policy** — automatic GPU cap and optional model unload thresholds with hysteresis for Splash / Ollama.
- **Launch at Login & single-instance guard** — toggle automatic startup directly from **Activité & Réglages** (`SMAppService` with automatic LaunchAgent fallback for ad-hoc builds). Re-opening the app brings the existing dashboard forward.
- **Native macOS appearance & glass** — follows System Light/Dark mode, Reduce Transparency accessibility setting, Accent color (System / subtle Sage / Graphite), and toggleable ambient backdrop depth. Native Liquid Glass sidebar on macOS 26+.

## Requirements

- macOS 14+ (Apple Silicon recommended; native Liquid Glass on macOS 26+)
- Swift 6 / Xcode Command Line Tools (to build from source)

## Quick Start

```bash
git clone https://github.com/ewan-berthomieu/HermesDeck.git
cd HermesDeck

make test       # Run HermesDeckCore unit tests (SQLite FTS5, MCP, multi-engine parsers, power policy)
make app        # Build build/HermesDeck.app with AppIcon.icns
make install    # Install ~/Applications/HermesDeck.app and update LaunchAgent
```

If installing the prebuilt release `.zip`, macOS Gatekeeper may flag the ad-hoc signed bundle. Clear the quarantine attribute before opening:

```bash
xattr -cr ~/Applications/HermesDeck.app
```

## Project Structure

```text
Sources/
  HermesDeckCore/         # Multi-engine client, SQLite/FTS5 DB, stdio MCP server, power policy, parsers
  HermesDeck/             # Menu bar popover, 5-tab dashboard, IOKit telemetry, Liquid Glass UI
Tests/
  HermesDeckCoreTests/    # Unit tests for core logic, FTS5, MCP, and parsers
```

## License

MIT — see [LICENSE](LICENSE).
