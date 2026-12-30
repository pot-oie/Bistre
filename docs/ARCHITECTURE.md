# Bistre Architecture

[English](ARCHITECTURE.md) | [简体中文](ARCHITECTURE.zh-CN.md)

This document defines the layered architecture, module boundaries, service state machine, bridge contracts, and compatibility guarantees for **Bistre** (an unofficial native macOS desktop client for InvokeAI).

---

## 1. Design Principles

1. **Performance & Resource Restraint First (Top Priority)**: Bistre accompanies local InvokeAI workloads that saturate Apple Silicon unified memory and GPU/CPU. The shell itself must remain virtually invisible—using adaptive idle polling backoff with `Timer.tolerance`, on-demand background metrics sampling (`proc_listchildpids` subtree queries instead of scanning all system PIDs), lazy console rendering when hidden, bounded memory caps, and frame-cached breathing icons so it never competes with image generation.
2. **Loosely Coupled Shell**: Bistre manages process lifecycle, native windowing, and macOS integration without bundling Python or InvokeAI internals—allowing InvokeAI to upgrade independently.
3. **Single Source of Truth**: All UI surfaces (menu bar icon, window title, console controls, diagnostic pages) are driven strictly by `AppCoordinator.state: ServiceState`.
4. **Graceful Degradation**: Every InvokeAI REST probe and injected DOM script must have bounded timeouts, fallback paths, and `try/catch` isolation so backend changes never break startup, canvas interaction, or shutdown.
5. **Native Restraint**: Follows macOS HIG—text-only menus, hide-on-close window persistence, smart quit protection, and zero third-party runtime dependencies.

---

## 2. Layered Architecture

```mermaid
flowchart TB
    subgraph UI["UI Layer (Sources/Bistre/UI)"]
        StatusBar["StatusBarController\n6-state icon · Metrics · Recent outputs · LAN URL"]
        Console["ConsoleWindowController\nNon-activating panel · Live logs · Diagnostics"]
        Prefs["PreferencesWindowController\nNon-activating panel · Path validation · Settings"]
        Menu["MenuBuilder & OutputPasteboard\nMain/Dock menus · Image clipboard"]
        Term["TerminalLauncher\nGhostty / Terminal / iTerm2 / Warp"]
    end

    subgraph Web["Web Layer (Sources/Bistre/Web)"]
        MainWin["MainWebWindowController\nInvokeWebView · Overlay splash · SPA readiness"]
        Bridge["WebViewBridge\nBlob export · Theme sync · Readiness · Uploads"]
        Loading["LoadingPageHTML & OnboardingPageHTML\n4-stage splash · Onboarding · Error pages"]
    end

    subgraph App["App Coordination Layer (Sources/Bistre/App)"]
        Delegate["AppDelegate\nNSApplication lifecycle hooks"]
        Coord["AppCoordinator\nState machine · Power guard · Event routing"]
        Flow["InvokeInstallFlow\nInstall, resume & update UI flows"]
        SysEv["SystemEventMonitor\nWake observer · Carbon global hotkey"]
    end

    subgraph Core["BistreCore Library (Sources/BistreCore · UI-Free)"]
        Proc["BackendProcessManager\nPOSIX process group · LAN bind · Mirror env"]
        Updater["InvokeUpdater & AppUpdateChecker\nRate-limit-free checks · DB backup · uv/pip · SemVer"]
        Health["HealthMonitor\nTwo-tier probe · TCP port check · Queue API"]
        Metrics["PowerAndMetrics & NetworkAndDiagnostics\nIOPMAssertion · RSS/Pressure · Outputs · lsof · Report"]
        Log["LogRingBuffer\nBounded ring buffer · 10MB runtime rotation"]
        Cfg["ConfigStore & L10n\nUserDefaults · Mirror presets · EN/ZH L10n"]
    end

    Backend["Local invokeai-web (Python 3.12)"]

    Delegate --> Coord
    Coord --> StatusBar & Console & Prefs & Menu & Term & Flow & SysEv
    Coord --> MainWin
    Coord --> Proc & Updater & Health & Metrics & Log
    Flow --> Proc & Updater & MainWin
    MainWin --> Bridge & Loading
    Console --> Log
    Prefs --> Cfg
    Proc -->|"POSIX Process Group"| Backend
    Proc -->|"stdout/stderr Pipe"| Log
    Updater -->|"uv/pip stdout/stderr"| Log
    Health -->|"HTTP / TCP"| Backend
    MainWin <-->|"HTTP / WebSocket"| Backend
```

---

## 3. Module Boundaries

| Layer | Module | Responsibilities | Must Not |
| :--- | :--- | :--- | :--- |
| `Bistre/App/` | `AppDelegate.swift` | Forward macOS application lifecycle hooks to `AppCoordinator` | Contain business logic or UI layout |
| `Bistre/App/` | `AppCoordinator.swift` | Own `ServiceState`, wire callbacks, coordinate startup/wake/quit and resource sync | Directly manipulate `Process`, `URLSession`, `WKWebView`, or inline menu/install wizards |
| `Bistre/App/` | `InvokeInstallFlow.swift` | Orchestrate folder picking, fresh install/resume, InvokeAI upgrades, and Bistre update alerts (with Skip This Version) | Manage process groups or poll health directly |
| `Bistre/App/` | `UpdateScheduler.swift` / `SparkleUpdaterBridge.swift` | Delayed startup & 24h low-frequency silent update checks (with `Timer.tolerance`), driving menu bar hints and in-app toast; thin Sparkle 2 wrapper (dormant unless `SUPublicEDKey` is configured in `.app`) | Present modal `NSAlert` or hold window controllers directly |
| `Bistre/App/` | `SystemEventMonitor.swift` | Observe `NSWorkspace.didWakeNotification` and manage Carbon global hotkey (`⌃⌥I`) | Manipulate windows directly |
| `BistreCore/` | `ConfigStore.swift` | Define persistence keys, defaults (`~/InvokeAI`), PyPI/HF mirror presets, `INVOKEAI_DOWNLOAD_PROXY` env builder, auto-update/skip-version keys, and derived URLs/paths (injectable `UserDefaults`) | Depend on AppKit/UI layers |
| `BistreCore/` | `BackendProcessManager.swift` | Lock-guarded `invokeai-web` process group launch, mirror env injection, pipe capture, graceful stop (`SIGTERM` → `SIGKILL`), startup progress classifier | Hold windows or present alerts |
| `BistreCore/` | `InvokeUpdater.swift` | Fresh InvokeAI installation (`uv` / `pip`), rate-limit-free version detection (Mirror Simple API / PyPI JSON / GitHub web redirect), pre-upgrade `invokeai.db` backup, lock-guarded state & pure parsers | Present alerts or manipulate windows directly |
| `BistreCore/` | `AppUpdateChecker.swift` / `UpdatePolicy.swift` | Rate-limit-free Bistre update check (prefers GitHub `/releases/latest` redirect with API fallback) and pure auto-check throttling / skipped-version policy | Import `Cocoa` or present `NSAlert` |
| `BistreCore/` | `SemVer.swift` | Shared semantic version comparator used by `InvokeUpdater` and `AppUpdateChecker` | Duplicate version comparison logic |
| `BistreCore/` | `HealthMonitor.swift` | All local HTTP/TCP probes (health, port conflict, queue busy status) and pure JSON payload parsers | Start or stop processes directly |
| `BistreCore/` | `LogRingBuffer.swift` | Thread-safe bounded ring buffer (5,000 lines), async disk writes to `~/Library/Logs/Bistre/invokeai.log` with runtime 10 MB rotation | Perform file I/O on the main thread |
| `BistreCore/` | `PowerAndMetrics.swift` | `IOPMAssertion` sleep guard, process-tree `ri_phys_footprint` (CPU + MPS) & session peak tracking, Mach `host_statistics64` system memory & pressure | Directly mutate UI controls |
| `BistreCore/` | `NetworkAndDiagnostics.swift` | Filesystem-only latest output lookup, LAN IP, macOS system proxy detection & pure parser, `lsof` port occupant lookup & pure parsers, diagnostics bundle builder | Depend on `NSPasteboard` or UI controls |
| `BistreCore/` | `L10n.swift` | Bilingual EN/ZH string resolution with live switching | Depend on UI controllers |
| `Bistre/Web/` | `MainWebWindowController.swift` | `InvokeWebView` context menu pruning, overlay splash cross-dissolve with SPA readiness probe, hide-on-close lifecycle, window frame & fullscreen persistence, zoom HUD & deduplicated theme application | Manage backend processes |
| `Bistre/Web/` | `WebViewBridge.swift` | `WKUIDelegate`, `WKNavigationDelegate`, `WKDownloadDelegate`, `WKScriptMessageHandler`, injected scripts, separate last upload/export folder memory | Rely on private InvokeAI React/CSS class names |
| `Bistre/Web/` | `LoadingPageHTML.swift` / `OnboardingPageHTML.swift` | Dependency-free inline HTML templates for startup, install progress, error, and onboarding pages | Hardcode backgrounds that ignore saved theme |
| `Bistre/UI/` | `NonactivatingPanel.swift` / `UpdateToastView.swift` / `UpdateWindowController.swift` | Reusable `.nonactivatingPanel` `NSPanel` subclass, bottom-right native frosted in-app update toast, and centered Sparkle-style update panel unifying single/dual updates | Hold business logic |
| `Bistre/UI/` | `MenuBuilder.swift` / `OutputPasteboard.swift` / `AboutWindowController.swift` | Main menu bar & Dock menu assembly, AppKit image clipboard writing, lazily created native whitespace "About Bistre" version panel (following [DESIGN.md](DESIGN.md)) | Own service state machine logic |
| `Bistre/UI/` | `StatusBarController.swift` | Vector 18×18pt 6-state status icon rendering, native segmented memory progress view (on-demand `menuWillOpen` refresh), compact high-frequency menu + Tools & Updates submenu | Add noisy menu item icons or emojis |
| `Bistre/UI/` | `ConsoleWindowController.swift` | Subscribe to `LogRingBuffer`, persist panel frame, colorize log levels, filter by keyword, display RSS summary, copy diagnostics report | Store unbounded log copies |
| `Bistre/UI/` | `PreferencesWindowController.swift` | 3-tab settings panel (General / Backend & Network / Advanced), live `.venv/bin/invokeai-web` validation, PyPI/HF mirror configuration, notify coordinator on save | Restart backend directly |
| `Bistre/UI/` | `TerminalLauncher.swift` | Launch Ghostty / Terminal / iTerm2 / Warp with `.venv` and mirror env vars activated | Block the main thread |

---

## 4. Service State Machine

```mermaid
stateDiagram-v2
    [*] --> idle
    idle --> externalAttached: Port already serves healthy InvokeAI
    idle --> portConflict: Pre-flight TCP detects non-InvokeAI listener
    idle --> starting: Spawn invokeai-web process group
    starting --> running: Health probe succeeds
    starting --> crashed: Process exits unexpectedly
    running --> stopping: Stop / Restart / Quit
    externalAttached --> stopping: Explicit Stop or Restart
    running --> crashed: Runtime crash
    stopping --> idle: Process group reclaimed
    portConflict --> starting: Port freed or changed in Preferences
    crashed --> starting: User triggers Restart
```

---

## 5. Key Contracts & Invariants

### 5.1 JS ↔ Swift Bridge (`window.webkit.messageHandlers.invokeNative`)
| `action` | Payload | Purpose |
| :--- | :--- | :--- |
| `restart` | — | Trigger backend restart from diagnostic page |
| `openConsole` | — | Open live log console |
| `openPrefs` | — | Open Preferences (e.g. from port conflict or onboarding page) |
| `pickRootDir` | — | Open folder picker from first-run onboarding page |
| `setMirrors` | `pypi`, `hf` | Persist optional PyPI/HF mirror presets selected on onboarding page |
| `setLanguage` | `lang` | Live-switch UI language directly from the onboarding page |
| `installInvokeAI` | `pypi`, `hf` | Persist mirrors, pick target folder, and run fresh InvokeAI install with live progress & resume support |
| `cancelInstall` | — | Gracefully cancel the active install/upgrade process while preserving downloaded package cache |
| `resumeInstall` | — | Resume an interrupted/failed InvokeAI install reusing existing `.venv` and wheel cache |
| `workspaceReady` | `gen` | Signal that React SPA root is mounted and painted (2× `requestAnimationFrame`) to trigger splash cross-dissolve |
| `themeChanged` | `r`, `g`, `b` (0..1), `hex`, `isDark` | Sync frontend theme color to native window & titlebar (deduplicated in Swift) |
| `saveBlob` | `filename`, `base64` | Save frontend `blob:` canvas exports via native `NSSavePanel` |

### 5.2 Queue Activity, Smart Caffeinate & Non-Intrusive Signals
- `ServiceState` stays strictly focused on backend process health; generation progress is tracked independently via `QueueActivityState` (`idle`, `busy(inProgress, pending)`, `completedUnread(count)`).
- While `QueueActivityState` is `.busy` (and `preventSleepWhileBusy` is enabled), `PowerAssertionManager` holds `kIOPMAssertionTypePreventUserIdleSystemSleep` and automatically releases it on idle or shutdown.
- Menu bar 18×18pt minimalist calligraphic Ensō ring icon (tapered stroke weight with a 45° bottom-right gap cradling the signal dot) maps 6 states: stopped (42% ring, no dot), starting/stopping (amber breathing), running idle (green steady), generating (sky blue breathing), completed unread (Bistre caramel gold steady), error/conflict (coral red steady).
- Silent Dock badge (`NSApp.dockTile.badgeLabel`) shows finished count only when the main window is not frontmost, never calls `requestUserAttention` (no bouncing), and clears automatically when the main window becomes key.

### 5.3 Decoupled Auxiliary Panels
- `PreferencesWindowController` and `ConsoleWindowController` use `NonactivatingPanel` (`NSPanel` with `.nonactivatingPanel` + `orderFrontRegardless()`), ensuring opening or closing them from the menu bar never pulls the background main window forward.

### 5.4 Process Group Cleanup & External Boundary
- Managed backends are placed in their own POSIX process group (`setpgid`) and terminated via `killpg(pgid, SIGTERM)` (with a 5 s `SIGKILL` fallback) so PyTorch/MPS workers never leak.
- On `⌘Q`, managed processes are always reclaimed; externally attached processes trigger a prompt allowing the user to either keep or stop them.

### 5.5 Context Menu Pruning
- Never block `contextmenu` globally in JS (which would break InvokeAI's own canvas context menus).
- Instead, prune browser-centric items (`WKMenuItemIdentifierReload`, `GoBack`, `GoForward`, etc.) natively inside `InvokeWebView.willOpenMenu(_:with:)`.

### 5.6 Mirror Injection, Download Proxy & Rate-Limit-Free Updates
- `ConfigStore.mirrorEnvironmentVariables()` serves as the single source of truth for `PIP_INDEX_URL`, `UV_INDEX_URL`, `UV_DEFAULT_INDEX`, `HF_ENDPOINT`, and optional `INVOKEAI_DOWNLOAD_PROXY`, consumed consistently by `BackendProcessManager`, `InvokeUpdater`, and `TerminalLauncher`. HF Mirror and Download Proxy are complementary (HF Mirror accelerates Hugging Face directly without consuming proxy traffic, while `INVOKEAI_DOWNLOAD_PROXY` non-invasively covers Civitai/direct URLs without touching `invokeai.yaml`).
- `InvokeUpdater` never calls `api.github.com` (avoiding the 60 req/hr anonymous IP limit on shared proxies): it queries the configured PyPI mirror's PEP 503 Simple index first, falls back to `pypi.org/pypi/invokeai/json`, and uses a `HEAD` redirect on `github.com/.../releases/latest` as a final fallback.
- Before executing `uv pip install --upgrade invokeai` (or `python -m pip` fallback), `InvokeUpdater` backs up `databases/invokeai.db` with the previous version and timestamp.

---

## 6. Upgrade Compatibility & Signing

- **Two-tier health check**: Probes `GET /api/v1/app/version`; if `404` in a future InvokeAI release, automatically falls back to `HEAD /`.
- **Safe queue check**: Bounded to 1 s; returns `nil` on error/schema change so quitting is never blocked.
- **Future CLI flexibility**: Passes host/port via `INVOKEAI_HOST` / `INVOKEAI_PORT` env vars and exposes `extraLaunchArgs` in Preferences.
- **Code signing**: Uses ad-hoc signing (`-`) by default; set `BISTRE_SIGN_IDENTITY="Your Local Cert"` when running `./Scripts/bundle.sh` to keep a stable app identity across rebuilds.
- **Lean unit testing**: `Tests/BistreCoreTests` covers deterministic, side-effect-free `BistreCore` logic (SemVer, ANSI/ring buffer, mirror env derivation, PyPI/GitHub/lsof/API parsers) via table-driven tests running in `< 1 s`. Run targeted suites during development (`swift test --filter <SuiteName>`) and reserve full `swift test` for multi-module `BistreCore` commits or releases.
