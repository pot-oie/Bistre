# Bistre — Native macOS Client for InvokeAI

[简体中文](README.md) | [English](README.en.md)

> **An unofficial, lightweight native macOS desktop client for [InvokeAI](https://github.com/invoke-ai/InvokeAI).**
> Built with pure SwiftPM + AppKit + `WKWebView` (~1.2 MB native binary, zero Electron/Node overhead).

*Disclaimer: Bistre is an independent, community-made macOS wrapper built to solve personal workflow needs and shared openly. It is not affiliated with, endorsed by, or officially supported by InvokeAI. Please report desktop client issues in this repository rather than official InvokeAI channels.*

<p align="center">
  <img src="docs/assets/preview-startup.png" alt="Bistre Onboarding and 4-Stage Startup Screen" width="920" />
</p>
<p align="center">
  <img src="docs/assets/preview-panels.png" alt="Bistre Native About Panel, Update Panel, and In-App Toast" width="920" />
</p>

---

## Features

- **Resource use**  Settings and Live Logs open on demand. Hidden consoles unsubscribe from logs. A background worker filters batches, while the menu bar reuses cached animation frames. Busy sessions check Swap without walking the process tree unless you open a monitoring view.
- **True Single-Process Native macOS Feel**: Main window, Dock presence, `⌘Tab` switching, standard macOS menu bar, fullscreen support, persisted page zoom (`⌘+`/`⌘-`/`⌘0`), and window frame/fullscreen state persistence all belong to one native app. Closing the main window (`⌘W`) hides it without destroying the canvas state—clicking the Dock icon restores your workspace.
- **Adaptive Theme Titlebar & Flicker-Free Overlay Splash**: Automatically observes InvokeAI theme switches (such as Mocha / Dark / Light), syncing the native window background and light/dark appearance in real time. Startup runs as a layered overlay splash that probes React SPA mount & paint readiness (`requestAnimationFrame`) before cross-dissolving smoothly into the workspace.
- **POSIX Process Group Management, Smart Sleep & Safe Shutdown**:
  - Starts the local backend in its own process group with `posix_spawn` and waits for the group to exit. Root and port changes apply on the next start.
  - **Smart Caffeinate**: Automatically holds an `IOPMAssertion` to prevent Mac sleep while generation jobs are active, and releases it immediately once the queue becomes idle.
  - **Smart Quit Protection** rechecks the queue on protected quit, stop, restart and upgrade. Busy or unknown queues default to Cancel. In multi-user mode the workspace can share queue counts without passing credentials.
  - **External servers** keep running by default on quit. Stopping one requires confirmation and a fresh listener identity check.
- **Diagnostics, Resource Telemetry & Terminal Workflow**:
  - **Quick actions**  Use the menu bar to show the main window, open Logs & Console, or start and stop InvokeAI. Restart is available while the service is running. Find the interactive terminal under Tools & Updates. Right-click the Dock icon for the standard macOS menu.
  - **Menu bar and performance alerts**  Open the menu for generation steps, process memory, sampled peak, recent model loads and Swap usage. Hover over the model list to compare model size with device memory reported at load. Performance alerts take priority over update notices.
  - **Built-in InvokeAI Installer, Updater, Mirrors & Download Proxy**:
    - **One-Click Fresh Install**: If no local InvokeAI is detected on first launch, the onboarding page lets you optionally pick PyPI/HF mirrors and install a standard Python 3.12 `.venv` InvokeAI environment from scratch (prefers `uv`, falls back to `pip`)—or connect an existing folder with zero vendor lock-in.
    - **Silent Auto-Update, In-App Toast & Sparkle 2 Self-Updater**: Performs delayed, 24-hour throttled silent checks for both Bistre and InvokeAI (with `Timer.tolerance`, opt-out toggle in Settings, and per-version "Skip This Version"). Newly found versions appear as a dismissible corner toast and menu bar entry, opening a centered native whitespace update panel. Bistre itself integrates **Sparkle 2** for EdDSA-verified in-app download, install, and relaunch (gracefully falling back to GitHub Releases if unconfigured).
    - **Rate-Limit-Free Version Check**: Queries the configured PyPI mirror (PEP 503 Simple API) or official PyPI JSON API (with GitHub web redirect fallback)—completely avoiding GitHub REST API's 60/h anonymous IP limit on shared proxies.
    - **One-click upgrades** verify shutdown, create a checked SQLite snapshot including committed WAL data in the configured database directory, and stop on backup failure. Bistre installs the selected version via `uv` or `pip` and checks it before restarting. Open logs or cancel from the progress page.
    - **Progress and recovery**  Installation shows the current stage and elapsed time. Stopping, pausing and failures have distinct actions. Port conflicts open Connection settings. Error details expand for copying.
    - **PyPI / Hugging Face Mirrors & Download Proxy (Complementary)**: Configure mirror presets (Official, Tsinghua TUNA, Aliyun, USTC, HF-Mirror, or custom URLs) to inject `PIP_INDEX_URL`, `UV_INDEX_URL`, `UV_DEFAULT_INDEX`, and `HF_ENDPOINT` (HF Mirror accelerates Hugging Face downloads directly without using proxy traffic). Settings also provides an optional **Download Proxy** (with one-click macOS system proxy detection), injected non-invasively via `INVOKEAI_DOWNLOAD_PROXY` for Civitai/direct URLs without modifying `invokeai.yaml`.
  - **Settings**  Connection groups host, model and output paths. Generation contains memory and startup options. Tools & Updates → Open Outputs Folder uses the running session’s output path. Switching roots reloads the draft and conflicting edits stop the save. Only edited YAML fields are written. Clearing text or resetting defaults removes overrides.
  - **Enhanced Simplified Chinese**  Settings → Advanced bundles AI additions to the [InvokeAI 7.0.1 translation](https://github.com/invoke-ai/InvokeAI/blob/v7.0.1/invokeai/frontend/webv2/public/locales/zh-CN.json), without manual proofreading. Restore verifies a per-build backup or an exact legacy 7.0.1 patch against the official wheel. Modified or mismatched files block restoration.
  - **Floating Live Log Console (`⌘L`)**: Non-activating `NSPanel` with persisted frame/position, bounded in-memory ring buffer (5,000 lines and 2 MiB, 16 KiB per line), async 10 MB log rotation in `~/Library/Logs/Bistre/` (keeping your InvokeAI folder clean), level-based syntax highlighting, keyword filtering, live RSS badge, and one-click **Copy Diagnostics Report** (omits raw logs, private paths and argument values).
  - **Interactive Terminal (`⌘T`)**: Launches **Ghostty** by default (also supports Terminal.app, iTerm2, and Warp) inside your InvokeAI root with `.venv` and configured mirror env vars automatically activated.
- **System Polish**:
  - Built-in English & Simplified Chinese UI localization with live switching.
  - Zero-permission global hotkey **`⌃⌥I` (`Control + Option + I`)** to toggle/focus the main window from anywhere.
  - Wake-from-sleep health self-check, pre-flight TCP port conflict detection with occupying process/PID identification (`lsof`), native `NSOpenPanel` uploads, and `blob:` canvas image export via `NSSavePanel` (with separate persisted upload/export directories).

---

## Requirements

- macOS 14.0+ (Apple Silicon / Intel)
- Swift 5.9+ (Xcode Command Line Tools)
- An existing local InvokeAI installation, or install one from scratch via Bistre's onboarding page (`uv` recommended for fastest setup)

---

## Download & Install

### Option 1: Prebuilt Release (Recommended)

Download `Bistre-macOS-arm64.zip` from [GitHub Releases](https://github.com/pot-oie/Bistre/releases/latest), unzip, and move `Bistre.app` to `/Applications`.

> **First-launch note**: Because this community build is not notarized with Apple, if macOS Gatekeeper blocks the first launch, right-click `Bistre.app` → **Open**, or run `xattr -cr /Applications/Bistre.app` once in Terminal. Future updates can be installed in-app via Sparkle.

### Option 2: Build from Source

```bash
./Scripts/bundle.sh
```

This compiles the release binary and installs a signed bundle at `/Applications/Bistre.app`. To persist macOS permissions (such as Launch at Login) across rebuilds using a local self-signed certificate from Keychain:

```bash
BISTRE_SIGN_IDENTITY="Bistre Local Dev" ./Scripts/bundle.sh
```

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌃⌥I` | Global toggle / focus Bistre window (works in any app) |
| `⌘1` | Show and focus main window |
| `⌘L` | Open Logs & Console |
| `⌘T` | Open interactive terminal with `.venv` activated (default: Ghostty) |
| `⌘,` | Open Preferences |
| `⌘W` | Hide current window (keeps backend & canvas alive) |
| `⌘Q` | Quit Bistre and gracefully stop managed backend |
| `⌘R` / `⌘⇧R` | Reload / hard reload workspace |
| `⌘+` / `⌘-` / `⌘0` | Zoom in / zoom out / reset zoom |

---

## Project Structure

```text
Bistre/
├── Package.swift                  # SwiftPM manifest
├── LICENSE                        # MIT License
├── README.md                      # Chinese README (default)
├── README.en.md                   # English README
├── docs/
│   ├── ARCHITECTURE.md            # Architecture overview (EN)
│   ├── ARCHITECTURE.zh-CN.md      # Architecture overview (ZH)
│   ├── architecture/              # Focused specs: modules, contracts, build & release policy
│   └── DESIGN.md                  # Sparkle / Native macOS Whitespace visual design system
├── Resources/
│   ├── Info.plist                 # macOS bundle metadata (dev.bistre.app)
│   ├── AppIcon.icns               # Original light cotton-paper & bistre ink icon
│   └── WebUILocales/zh-CN/        # Optional enhanced zh-CN WebUI locale assets (base 7.0.1)
├── Scripts/
│   └── bundle.sh                  # Release build, bundle & codesign script
├── Sources/
│   ├── BistreCore/                # UI-free core library: process group manager, updaters & policy, SemVer, health probe, power/metrics/network diagnostics, log buffer, L10n, config
│   └── Bistre/
│       ├── App/                   # Entry point, AppDelegate, AppCoordinator, install/update flow, auto-update scheduler, Sparkle 2 bridge, wake & global hotkey monitor
│       ├── Web/                   # WKWebView window, overlay splash, JS bridge, loading/onboarding/diagnostic templates
│       └── UI/                    # Menu bar, main menu builder, non-activating console/preferences/update/about panels, in-app update toast, terminal launcher
└── Tests/
    └── BistreCoreTests/           # Lean table-driven unit tests for BistreCore (< 1s, zero network / zero UI mocks)
```

For module boundaries, state machine diagrams, JS bridge contracts, and upgrade compatibility strategies, see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
