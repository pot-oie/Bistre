# Bistre 架构设计文档

本文档是 **Bistre**（非官方 InvokeAI 原生 macOS 桌面端）的顶层架构概览。逐文件模块职责、桥接/文件契约及构建发版细节已拆解至 [`docs/architecture/`](architecture/) 专题目录。

---

## 1. 设计目标与工程原则

1. **性能与资源克制优先**：服务于重度占用 Apple Silicon 统一内存与 GPU/CPU 的本地 InvokeAI 负载，坚持闲时降频轮询（`Timer.tolerance`）、按需子树采样（`proc_listchildpids`）、隐藏控制台跳过排版、严格有界缓冲与图标帧缓存。
2. **松耦合壳子**：仅负责进程生命周期、原生窗口体验与系统集成，不内嵌 Python 运行时或 InvokeAI 业务代码。
3. **单一状态源**：所有 UI 统一由 `AppCoordinator.state: ServiceState` 驱动（生图任务进度由 `QueueActivityState` 独立追踪）。
4. **优雅降级**：所有 REST 探测、DOM 注入脚本、YAML 改写与前端语言补丁均具备超时/回退兜底，绝不阻塞启动、画布交互或退出。
5. **原生克制**：遵循 macOS HIG 与 [DESIGN.md](DESIGN.md)——纯文字菜单、隐藏关闭不销毁画布、按需拦截退出、零第三方运行期依赖。

---

## 2. 系统分层架构

> **运行入口**：下图描述正式版（`Release`）架构。`Debug` 构建通过独立的 `DevAppDelegate` 复用同一套窗口与本地页面，并使用独立应用标识（`dev.bistre.invoke.dev`）、非持久化 WebKit 存储与内存日志，专用于离线预览而不实例化 `AppCoordinator`。

```mermaid
flowchart TB
    subgraph UI["UI 层 (Sources/Bistre/UI)"]
        StatusBar["StatusBarController"]
        Console["ConsoleWindowController"]
        Prefs["PreferencesWindowController\n+ PreferencesSwiftUIView"]
        Menu["MenuBuilder · About · UpdateUI · Terminal"]
    end

    subgraph Web["Web 层 (Sources/Bistre/Web)"]
        MainWin["MainWebWindowController"]
        Bridge["WebViewBridge"]
        Loading["LoadingPageHTML & OnboardingPageHTML"]
    end

    subgraph App["App 协调层 (Sources/Bistre/App)"]
        Delegate["AppDelegate"]
        Coord["AppCoordinator"]
        Flows["InvokeInstallFlow · MultiuserPromptFlow"]
        SysEv["SystemEventMonitor · UpdateScheduler · Sparkle"]
    end

    subgraph Core["BistreCore 核心层 (零 AppKit 依赖)"]
        Proc["BackendProcessManager"]
        Updater["InvokeUpdater · AppUpdateChecker · SemVer"]
        Config["ConfigStore · InvokeYamlConfig · WebUILocalePatcher"]
        Health["HealthMonitor · PowerAndMetrics · RuntimeTelemetryParser · Diagnostics"]
        Log["LogRingBuffer · L10n · UpdatePolicy"]
    end

    Backend["本地 invokeai-web (Python 3.12)"]

    Delegate --> Coord
    Coord --> StatusBar & Console & Prefs & Menu & Flows & SysEv
    Coord --> MainWin
    Coord --> Proc & Updater & Config & Health & Log
    Flows --> Proc & Updater & Config & MainWin
    MainWin --> Bridge & Loading
    Prefs --> Config
    Console --> Log
    Proc -->|"POSIX 进程组"| Backend
    Health -->|"HTTP / TCP"| Backend
    MainWin <-->|"HTTP / WebSocket"| Backend
```

### 各层职责摘要
- **`BistreCore/`**：零 UI 依赖的核心逻辑、进程/配置/YAML/语言补丁管理、健康探针、指标采集、有界日志与纯逻辑表驱动单测。
- **`Bistre/App/`**：唯一状态源 `AppCoordinator`、系统事件监听、更新调度，以及多步交互流程（`InvokeInstallFlow`、`MultiuserPromptFlow`）。
- **`Bistre/Web/`**：`InvokeWebView` 壳子、双层启动遮罩交叉淡出、JS ↔ Swift 桥接与内联 HTML 模板。
- **`Bistre/UI/`**：菜单栏、非激活辅助浮窗（控制台、SwiftUI 分组卡片偏好设置）、主菜单、关于/更新浮窗与终端启动器。菜单栏仅在服务运行或已连接外部服务时显示重启入口，交互终端归入「工具与更新」。Dock 右键菜单由 macOS 提供。

每个进程通过非阻塞 `LogPipe` 拼接 UTF-8 记录，`LogHistory` 同时限制行数和字节数。`LogPresentation` 在后台合并状态，控制台可见时按游标增量过滤和排版。`WindowToasts` 统一管理通知，性能提示优先。内置服务页区分正常停止、暂停、端口冲突和失败。

---

## 3. 服务状态机

```mermaid
stateDiagram-v2
    [*] --> idle
    starting --> externalAttached: 启动检测端口已是 InvokeAI
    starting --> portConflict: 启动前 TCP 探测被其他程序占用
    idle --> starting: 冻结运行配置，检测端口与服务身份
    starting --> idle: 未安装引擎
    starting --> running: 健康探针通过
    starting --> crashed: 进程异常退出
    running --> stopping: 停止 / 重启 / 退出应用
    externalAttached --> stopping: 用户显式停止或重启
    externalAttached --> idle: 连续失联
    running --> crashed: 运行中意外崩溃
    stopping --> idle: 进程组回收完成
    portConflict --> starting: 释放端口或修改端口后重试
    crashed --> starting: 用户点击重启
```

每次启动的 `RuntimeSession` 固定目录、端口和代次。生命周期回调与界面接线分别位于 `AppCoordinator+Lifecycle` 和 `+Wiring`。队列未知时需要确认停服。临时页面与工作台在独立 WebView 中运行，桥接按页面授权。后台串行队列负责设置快照提交，升级和语言补丁分别校验 SQLite 快照及前端构建清单。

---

## 4. 专题文档索引

- **完整模块职责与边界**：[architecture/modules.md](architecture/modules.md)
- **JS ↔ Swift 桥接、进程/信号契约、`invokeai.yaml` 与中文补丁规范**：[architecture/contracts.md](architecture/contracts.md)
- **构建、签名、Sparkle 2、版号发版节奏与开发清单**：[architecture/build-and-compat.md](architecture/build-and-compat.md)
- **视觉与 UI 设计护栏**：[DESIGN.md](DESIGN.md)
- **滚动 Next Up 待办队列**：[ROADMAP.md](ROADMAP.md)
