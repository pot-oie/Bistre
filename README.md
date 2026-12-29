# Bistre — Native macOS Client for InvokeAI

[English](README.md) | [简体中文](README.zh-CN.md)

> **An unofficial, lightweight native macOS desktop client for [InvokeAI](https://github.com/invoke-ai/InvokeAI).**
> Built with pure SwiftPM + AppKit + `WKWebView` (~440 KB native binary, zero Electron/Node overhead).

*Disclaimer: Bistre is an independent, community-made macOS wrapper built to solve personal workflow needs and shared openly. It is not affiliated with, endorsed by, or officially supported by InvokeAI. Please report desktop client issues in this repository rather than official InvokeAI channels.*

---

## Features

- **True Single-Process Native macOS Feel**: Main window, Dock presence, `⌘Tab` switching, standard macOS menu bar, fullscreen support, and frame autosave all belong to one native app. Closing the main window (`⌘W`) hides it without destroying the canvas state—clicking the Dock icon restores your workspace in **0 ms**.
- **Adaptive Theme Titlebar**: Automatically observes InvokeAI theme switches (such as Mocha / Dark / Light), syncing the native window background and light/dark appearance in real time and persisting the palette for the startup screen. Ships with a compact titlebar by default to maximize vertical canvas space.
- **POSIX Process Group Management & Safe Shutdown**:
  - Launches local `invokeai-web` in an isolated POSIX process group (`setpgid` / `killpg`), cleanly reclaiming Python/MPS worker processes on exit.
  - **Smart Quit Protection**: Queries `/api/v1/queue/default/status` before quitting—only prompts when generation/queued tasks are active, and exits immediately when idle.
  - **External Process Boundary**: If attached to an externally started InvokeAI server, prompts whether to keep it running or stop it on quit.
- **Diagnostics & Terminal Workflow**:
  - **Menu Bar**: Minimalist 18×18pt vector viewfinder icon with a subtle status indicator dot and clean text-only menu.
  - **Live Log Console (`⌘L`)**: Bounded in-memory ring buffer (5,000 lines), async 10 MB log rotation, level-based syntax highlighting, and live keyword filtering.
  - **Interactive Terminal (`⌘T`)**: Launches **Ghostty** by default (also supports Terminal.app, iTerm2, and Warp) inside your InvokeAI root with `.venv` automatically activated.
- **System Polish**:
  - Zero-permission global hotkey **`⌃⌥I` (`Control + Option + I`)** to toggle/focus the main window from anywhere.
  - Wake-from-sleep health self-check, pre-flight TCP port conflict detection, native `NSOpenPanel` uploads, and `blob:` canvas image export via `NSSavePanel`.

---

## Requirements

- macOS 14.0+ (Apple Silicon / Intel)
- Swift 5.9+ (Xcode Command Line Tools)
- An existing local InvokeAI installation (defaults to `~/InvokeAI/.venv/bin/invokeai-web`; customizable in Preferences `⌘,`)

---

## Build & Install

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
| `⌘L` | Open Live Log & Console |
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
├── README.md                      # English README
├── README.zh-CN.md                # Chinese README
├── docs/
│   ├── ARCHITECTURE.md            # Architecture & engineering guidelines (EN)
│   └── ARCHITECTURE.zh-CN.md      # Architecture & engineering guidelines (ZH)
├── Resources/
│   ├── Info.plist                 # macOS bundle metadata (dev.bistre.app)
│   └── AppIcon.icns               # Original light cotton-paper & bistre ink icon
├── Scripts/
│   └── bundle.sh                  # Release build, bundle & codesign script
└── Sources/Bistre/
    ├── App/                       # Entry point, AppDelegate & AppCoordinator
    ├── Core/                      # Process group manager, health probe, log buffer, system events, config
    ├── Web/                       # WKWebView window, JS bridge, loading & diagnostic pages
    └── UI/                        # Menu bar, console, preferences, terminal launcher
```

For module boundaries, state machine diagrams, JS bridge contracts, and upgrade compatibility strategies, see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).
