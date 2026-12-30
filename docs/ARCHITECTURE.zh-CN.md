# Bistre 架构设计文档

[English](ARCHITECTURE.md) | [简体中文](ARCHITECTURE.zh-CN.md)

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
- **`Bistre/UI/`**：菜单栏、非激活辅助浮窗（控制台、SwiftUI 分组卡片偏好设置）、主菜单、关于/更新浮窗与终端启动器。

---

## 3. 服务状态机

```mermaid
stateDiagram-v2
    [*] --> idle
    idle --> externalAttached: 启动检测端口已是 InvokeAI
    idle --> portConflict: 启动前 TCP 探测被其他程序占用
    idle --> starting: 拉起 invokeai-web 进程组
    starting --> running: 健康探针通过
    starting --> crashed: 进程异常退出
    running --> stopping: 停止 / 重启 / 退出应用
    externalAttached --> stopping: 用户显式停止或重启
    running --> crashed: 运行中意外崩溃
    stopping --> idle: 进程组回收完成
    portConflict --> starting: 释放端口或修改端口后重试
    crashed --> starting: 用户点击重启
```

---

## 4. 专题文档索引

- **完整模块职责与边界**：[architecture/modules.md](architecture/modules.md)
- **JS ↔ Swift 桥接、进程/信号契约、`invokeai.yaml` 与中文补丁规范**：[architecture/contracts.md](architecture/contracts.md)
- **构建、签名、Sparkle 2、版号发版节奏与开发清单**：[architecture/build-and-compat.md](architecture/build-and-compat.md)
- **视觉与 UI 设计护栏**：[DESIGN.md](DESIGN.md)
- **滚动 Next Up 待办队列**：[ROADMAP.md](ROADMAP.md)
