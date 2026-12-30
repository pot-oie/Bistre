# Bistre Architecture

[English](ARCHITECTURE.md) | [简体中文](ARCHITECTURE.zh-CN.md)

This document defines the layered architecture, module boundaries, service state machine, bridge contracts, and compatibility guarantees for **Bistre** (an unofficial native macOS desktop client for InvokeAI).

---

## 1. Design Principles

1. **Loosely Coupled Shell**: Bistre manages process lifecycle, native windowing, and macOS integration without bundling Python or InvokeAI internals—allowing InvokeAI to upgrade independently.
2. **Single Source of Truth**: All UI surfaces (menu bar icon, window title, console controls, diagnostic pages) are driven strictly by `AppCoordinator.state: ServiceState`.
3. **Graceful Degradation**: Every InvokeAI REST probe and injected DOM script must have bounded timeouts, fallback paths, and `try/catch` isolation so backend changes never break startup, canvas interaction, or shutdown.
4. **Native Restraint**: Follows macOS HIG—text-only menus, hide-on-close window persistence, smart quit protection, and zero third-party runtime dependencies.

---

## 2. Layered Architecture

```mermaid
flowchart TB
    subgraph UI["UI Layer (Sources/Bistre/UI)"]
        StatusBar["StatusBarController\nVector status icon · Text-only menu"]
        Console["ConsoleWindowController\nLive logs · Highlighting · Filter"]
        Prefs["PreferencesWindowController\nLive path validation · Settings"]
        Term["TerminalLauncher\nGhostty / Terminal / iTerm2 / Warp"]
    end

    subgraph Web["Web Layer (Sources/Bistre/Web)"]
        MainWin["MainWebWindowController\nInvokeWebView · Hide-on-close · Compact bar"]
        Bridge["WebViewBridge\nBlob export · Theme sync · Uploads · Links"]
        Loading["LoadingPageHTML\nStartup screen · Port conflict & crash pages"]
    end

    subgraph App["App Coordination Layer (Sources/Bistre/App)"]
        Delegate["AppDelegate\nNSApplication lifecycle hooks"]
        Coord["AppCoordinator\nState machine · Event routing · Quit guard"]
    end

    subgraph Core["Core Layer (Sources/Bistre/Core)"]
        Proc["BackendProcessManager\nPOSIX process group (setpgid/killpg)"]
        Health["HealthMonitor\nTwo-tier probe · TCP port check · Queue API"]
        SysEv["SystemEventMonitor\nWake observer · Carbon global hotkey"]
        Log["LogRingBuffer\nBounded ring buffer · 10MB async rotation"]
        Cfg["ConfigStore\nUserDefaults persistence"]
    end

    Backend["Local invokeai-web (Python 3.12)"]

    Delegate --> Coord
    Coord --> StatusBar & Console & Prefs & Term
    Coord --> MainWin
    Coord --> Proc & Health & SysEv & Log
    MainWin --> Bridge & Loading
    Console --> Log
    Prefs --> Cfg
    Proc -->|"POSIX Process Group"| Backend
    Proc -->|"stdout/stderr Pipe"| Log
    Health -->|"HTTP / TCP"| Backend
    MainWin <-->|"HTTP / WebSocket"| Backend
```

---

## 3. Module Boundaries

| Layer | Module | Responsibilities | Must Not |
| :--- | :--- | :--- | :--- |
| `App/` | `AppDelegate.swift` | Forward macOS application lifecycle hooks to `AppCoordinator` | Contain business logic or UI layout |
| `App/` | `AppCoordinator.swift` | Own `ServiceState`, wire callbacks, build main/Dock menus, coordinate startup/wake/quit | Directly manipulate `Process`, `URLSession`, or `WKWebView` internals |
| `Core/` | `ConfigStore.swift` | Define persistence keys, defaults (`~/InvokeAI`), and derived URLs/paths | Depend on `UI` or `Web` layers |
| `Core/` | `BackendProcessManager.swift` | Spawn `invokeai-web` in its own process group, capture pipes, graceful stop (`SIGTERM` → `SIGKILL`) | Hold windows or present alerts |
| `Core/` | `HealthMonitor.swift` | All local HTTP/TCP probes (health, port conflict, queue busy status) | Start or stop processes directly |
| `Core/` | `LogRingBuffer.swift` | Thread-safe bounded ring buffer (5,000 lines), async disk writes with 10 MB rotation | Perform file I/O on the main thread |
| `Core/` | `SystemEventMonitor.swift` | Observe `NSWorkspace.didWakeNotification` and manage Carbon global hotkey (`⌃⌥I`) | Manipulate windows directly |
| `Web/` | `MainWebWindowController.swift` | `InvokeWebView` context menu pruning, hide-on-close lifecycle, compact titlebar, theme application | Manage backend processes |
| `Web/` | `WebViewBridge.swift` | `WKUIDelegate`, `WKNavigationDelegate`, `WKDownloadDelegate`, `WKScriptMessageHandler`, injected scripts | Rely on private InvokeAI React/CSS class names |
| `Web/` | `LoadingPageHTML.swift` | Dependency-free inline HTML templates for startup and error states | Hardcode backgrounds that ignore saved theme |
| `UI/` | `StatusBarController.swift` | Vector 18×18pt status icon rendering and minimalist text-only dropdown menu | Add noisy menu item icons or emojis |
| `UI/` | `ConsoleWindowController.swift` | Subscribe to `LogRingBuffer`, colorize log levels, filter by keyword | Store unbounded log copies |
| `UI/` | `PreferencesWindowController.swift` | Settings form, live `.venv/bin/invokeai-web` validation, notify coordinator on save | Restart backend directly |
| `UI/` | `TerminalLauncher.swift` | Launch Ghostty / Terminal / iTerm2 / Warp with `.venv` activated | Block the main thread |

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
| `themeChanged` | `r`, `g`, `b` (0..1), `hex`, `isDark` | Sync frontend theme color to native window & titlebar |
| `saveBlob` | `filename`, `base64` | Save frontend `blob:` canvas exports via native `NSSavePanel` |

### 5.2 Queue Activity & Non-Intrusive Completion Signals
- `ServiceState` stays strictly focused on backend process health; generation progress is tracked independently via `QueueActivityState` (`idle`, `busy(inProgress, pending)`, `completedUnread(count)`).
- Menu bar 18×18pt signal dot maps 6 states: stopped (42% frame, no dot), starting/stopping (amber breathing), running idle (green steady), generating (sky blue breathing), completed unread (Bistre caramel gold steady), error/conflict (coral red steady).
- Silent Dock badge (`NSApp.dockTile.badgeLabel`) shows finished count only when the main window is not frontmost, never calls `requestUserAttention` (no bouncing), and clears automatically when the main window becomes key.

### 5.3 Decoupled Auxiliary Panels
- `PreferencesWindowController` and `ConsoleWindowController` use `.nonactivatingPanel` `NSPanel` windows and track `returnFocusApp`, ensuring opening or closing them from the menu bar never pulls the background main window forward.

### 5.2 Process Group Cleanup & External Boundary
- Managed backends are placed in their own POSIX process group (`setpgid`) and terminated via `killpg(pgid, SIGTERM)` (with a 5 s `SIGKILL` fallback) so PyTorch/MPS workers never leak.
- On `⌘Q`, managed processes are always reclaimed; externally attached processes trigger a prompt allowing the user to either keep or stop them.

### 5.3 Context Menu Pruning
- Never block `contextmenu` globally in JS (which would break InvokeAI's own canvas context menus).
- Instead, prune browser-centric items (`WKMenuItemIdentifierReload`, `GoBack`, `GoForward`, etc.) natively inside `InvokeWebView.willOpenMenu(_:with:)`.

---

## 6. Upgrade Compatibility & Signing

- **Two-tier health check**: Probes `GET /api/v1/app/version`; if `404` in a future InvokeAI release, automatically falls back to `HEAD /`.
- **Safe queue check**: Bounded to 1 s; returns `nil` on error/schema change so quitting is never blocked.
- **Future CLI flexibility**: Passes host/port via `INVOKEAI_HOST` / `INVOKEAI_PORT` env vars and exposes `extraLaunchArgs` in Preferences.
- **Code signing**: Uses ad-hoc signing (`-`) by default; set `BISTRE_SIGN_IDENTITY="Your Local Cert"` when running `./Scripts/bundle.sh` to keep a stable app identity across rebuilds.
