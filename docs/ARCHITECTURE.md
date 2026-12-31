# Bistre Architecture

[English](ARCHITECTURE.md) | [简体中文](ARCHITECTURE.zh-CN.md)

This document is the high-level architectural overview for **Bistre** (an unofficial native macOS desktop client for InvokeAI). Detailed module catalogs, bridge/file contracts, and build/release procedures live in the focused internal specs under [`docs/architecture/`](architecture/).

---

## 1. Design Principles

1. **Performance & Resource Restraint First**: Bistre accompanies local InvokeAI workloads that saturate Apple Silicon unified memory and GPU/CPU. It uses adaptive idle polling with `Timer.tolerance`, on-demand subtree sampling (`proc_listchildpids`), lazy console rendering when hidden, bounded buffers, and frame-cached icons.
2. **Loosely Coupled Shell**: Bistre manages process lifecycle, native windowing, and macOS integration without bundling the Python runtime or model engine.
3. **Single Source of Truth**: All UI surfaces are driven strictly by `AppCoordinator.state: ServiceState` (with generation progress tracked separately by `QueueActivityState`).
4. **Graceful Degradation**: Every REST probe, DOM script, YAML edit, and locale patch has bounded timeouts or fallback paths so backend changes never break startup, canvas interaction, or shutdown.
5. **Native Restraint**: Follows macOS HIG and [DESIGN.md](DESIGN.md)—text-only menus, hide-on-close persistence, smart quit protection, and on-demand updates via Sparkle.

---

## 2. Layered Architecture

```mermaid
flowchart TB
    subgraph UI["UI Layer (Sources/Bistre/UI)"]
        StatusBar["StatusBarController"]
        Console["ConsoleWindowController"]
        Prefs["PreferencesWindowController\n+ PreferencesSwiftUIView"]
        Menu["MenuBuilder · About · UpdateUI · Terminal"]
    end

    subgraph Web["Web Layer (Sources/Bistre/Web)"]
        MainWin["MainWebWindowController"]
        Bridge["WebViewBridge"]
        Loading["LoadingPageHTML & OnboardingPageHTML"]
    end

    subgraph App["App Coordination Layer (Sources/Bistre/App)"]
        Delegate["AppDelegate"]
        Coord["AppCoordinator"]
        Flows["InvokeInstallFlow · MultiuserPromptFlow"]
        SysEv["SystemEventMonitor · UpdateScheduler · Sparkle"]
    end

    subgraph Core["BistreCore Library (UI-Free)"]
        Proc["BackendProcessManager"]
        Updater["InvokeUpdater · AppUpdateChecker · SemVer"]
        Config["ConfigStore · InvokeYamlConfig · WebUILocalePatcher"]
        Health["HealthMonitor · PowerAndMetrics · RuntimeTelemetryParser · Diagnostics"]
        Log["LogRingBuffer · L10n · UpdatePolicy"]
    end

    Backend["Local invokeai-web (Python 3.12)"]

    Delegate --> Coord
    Coord --> StatusBar & Console & Prefs & Menu & Flows & SysEv
    Coord --> MainWin
    Coord --> Proc & Updater & Config & Health & Log
    Flows --> Proc & Updater & Config & MainWin
    MainWin --> Bridge & Loading
    Prefs --> Config
    Console --> Log
    Proc -->|"POSIX Process Group"| Backend
    Health -->|"HTTP / TCP"| Backend
    MainWin <-->|"HTTP / WebSocket"| Backend
```

### Layer Responsibilities
- **`BistreCore/`**: UI-free business logic, process/config/YAML/locale management, probes, metrics, bounded logging, and table-driven unit tests.
- **`Bistre/App/`**: Single `ServiceState` owner (`AppCoordinator`), system events, update scheduling, and multi-step user flows (`InvokeInstallFlow`, `MultiuserPromptFlow`).
- **`Bistre/Web/`**: `InvokeWebView` shell, overlay splash cross-dissolve, JS ↔ Swift bridge, and inline HTML templates.
- **`Bistre/UI/`**: Status bar, non-activating panels (`Console`, `Preferences` via SwiftUI grouped cards), menus, About/Update windows, and terminal launcher. The status menu shows Restart only while connected to a running service and groups the terminal under Tools & Updates. macOS supplies the Dock menu.

A nonblocking `LogPipe` reader assembles UTF-8 records per process. `LogHistory` bounds lines and bytes. `LogPresentation` merges updates on a utility queue. Visible consoles filter from a cursor and render only new records. A single `WindowToasts` presenter prioritizes performance alerts. Transient service pages handle normal stops, pauses, conflicts and failures separately.

---

## 3. Service State Machine

```mermaid
stateDiagram-v2
    [*] --> idle
    starting --> externalAttached: Port already serves healthy InvokeAI
    starting --> portConflict: Pre-flight TCP detects non-InvokeAI listener
    idle --> starting: Capture runtime settings and verify listener
    starting --> idle: No local installation
    starting --> running: Health probe succeeds
    starting --> crashed: Process exits unexpectedly
    running --> stopping: Stop / Restart / Quit
    externalAttached --> stopping: Explicit Stop or Restart
    externalAttached --> idle: Repeated connection failures
    running --> crashed: Runtime crash
    stopping --> idle: Process group reclaimed
    portConflict --> starting: Port freed or changed in Preferences
    crashed --> starting: User triggers Restart
```

Each `RuntimeSession` fixes the root, port and session ID. `AppCoordinator+Lifecycle` coordinates transitions and `+Wiring` connects callbacks. An unknown queue requires confirmation before shutdown. Transient pages and the workspace use separate web views with distinct permissions. Settings snapshots commit on a serial background queue. Upgrades verify SQLite backups and locale restores verify build-specific manifests.

---

## 4. Detailed Architecture Docs

- **Module catalog & boundaries**: [architecture/modules.md](architecture/modules.md)
- **JS ↔ Swift bridge, process/signal contracts, `invokeai.yaml` & `zh-CN` patcher specs**: [architecture/contracts.md](architecture/contracts.md)
- **Build, signing, Sparkle 2, SemVer release policy & dev checklist**: [architecture/build-and-compat.md](architecture/build-and-compat.md)
- **Visual & UI design guardrails**: [DESIGN.md](DESIGN.md)
- **Rolling Next Up queue**: [ROADMAP.md](ROADMAP.md)
