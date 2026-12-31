# Bistre — Native macOS Client for InvokeAI

**English** | [简体中文](README.zh-CN.md)

> **An unofficial, lightweight native macOS desktop client for [InvokeAI](https://github.com/invoke-ai/InvokeAI).**
> Built with SwiftPM, AppKit, and `WKWebView` (~1.2 MB native binary, no Electron or Node overhead).

*Disclaimer: Bistre is an independent, community-made macOS wrapper built for personal workflows and shared openly. It is not affiliated with, endorsed by, or officially supported by InvokeAI. Please report desktop client issues in this repository rather than official InvokeAI channels.*

<p align="center">
  <img src="docs/assets/preview-startup.png" alt="Bistre Onboarding and Startup Screen" width="920" />
</p>
<p align="center">
  <img src="docs/assets/preview-panels.png" alt="Bistre Native About Panel, Update Panel, and In-App Toast" width="920" />
</p>

---

## Features

- **Native macOS experience**: A single app with its own Dock icon, `⌘Tab` switching, standard menu bar, fullscreen support, and remembered window size and zoom. Closing the window (`⌘W`) hides it without interrupting your canvas.
- **Seamless startup & theme sync**: Smoothly fades from a native startup screen into InvokeAI once it's ready, and keeps the titlebar appearance in sync with your light or dark theme.
- **Smart process management**: Starts and stops your local InvokeAI server cleanly, keeps your Mac awake while jobs are running, and warns you before quitting with an active queue. External servers are left running unless you explicitly choose to stop them.
- **Built-in installer & updater**: Connect an existing folder or set up a new InvokeAI environment from scratch during onboarding. One-click upgrades back up your database first, and Bistre supports PyPI / Hugging Face mirrors, an optional download proxy, and in-app updates via Sparkle.
- **Lightweight monitoring & logs**: View generation progress, memory usage, recent model loads, and Swap pressure from the menu bar. Open the floating live log console (`⌘L`) or copy a redacted diagnostics report when troubleshooting.
- **Everyday workflow polish**: Built-in English and Simplified Chinese UI, global shortcut `⌃⌥I` to show or hide the window, quick terminal access (`⌘T`, defaults to Ghostty) with `.venv` activated, port-conflict detection, native file upload/export dialogs, and an optional enhanced Simplified Chinese WebUI translation.

---

## Requirements

- macOS 14.0 or later (Apple Silicon / Intel)
- An existing local InvokeAI installation, or install one from scratch in Bistre's onboarding flow (`uv` recommended for faster setup)
- Swift 5.9+ (only needed when building from source)

---

## Download & Install

### Option 1: Download Prebuilt App (Recommended)

Download `Bistre-macOS-arm64.zip` from [GitHub Releases](https://github.com/pot-oie/Bistre/releases/latest), unzip it, and drag `Bistre.app` into `/Applications`.

**Upgrading from 1.4.3 or earlier?** Quit Bistre and install the download manually. macOS treats 1.4.4 as a separate app. Reconnect your existing InvokeAI folder during setup and review your preferences.

> **First launch**: Because this community build is not notarized by Apple, right-click `Bistre.app` → **Open** if macOS blocks the first launch, or run `xattr -cr /Applications/Bistre.app` once in Terminal. Future versions update in-app via Sparkle.

### Option 2: Build from Source

```bash
# Offline UI preview build (safe while InvokeAI is generating)
./Scripts/bundle.sh
open "$PWD/dist/Bistre Dev.app"

# Production candidate build (stages dist/Bistre.app without replacing /Applications)
./Scripts/bundle.sh release
```

For development preview shortcuts and packaging rules, see [docs/architecture/build-and-compat.md](docs/architecture/build-and-compat.md) (Chinese).

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌃⌥I` | Toggle / focus Bistre from any app |
| `⌘1` | Show and focus main window |
| `⌘L` | Open Logs & Console |
| `⌘T` | Open terminal with `.venv` activated (default: Ghostty) |
| `⌘,` | Open Preferences |
| `⌘W` | Hide window (keeps server and canvas running) |
| `⌘Q` | Quit Bistre and stop managed backend |
| `⌘R` / `⌘⇧R` | Reload / hard reload workspace |
| `⌘+` / `⌘-` / `⌘0` | Zoom in / zoom out / reset zoom |

---

## Documentation

For contributors and anyone interested in the internals (Chinese):

- [Architecture Overview](docs/ARCHITECTURE.md) — design principles, layers, and state machine
- [Module Guide](docs/architecture/modules.md) — per-module responsibilities under `Sources/`
- [Contracts & Compatibility](docs/architecture/contracts.md) — bridge, config, backup, and upgrade rules
- [Build & Release Notes](docs/architecture/build-and-compat.md) — packaging, Dev preview, and release policy
- [Visual Design System](docs/DESIGN.md) — native macOS whitespace guidelines
