# Bistre 架构设计文档

[English](ARCHITECTURE.md) | [简体中文](ARCHITECTURE.zh-CN.md)

本文档记录 **Bistre**（非官方 InvokeAI 原生 macOS 桌面端）的分层架构、模块职责边界、核心状态机、桥接协议以及跨版本兼容约定，作为后续迭代开发的一致性基准。

---

## 1. 设计目标与工程原则

1. **性能与资源克制优先（最高宗旨）**：Bistre 服务于重度占用 Apple Silicon 统一内存与 GPU/CPU 的本地 InvokeAI 生图负载，桌面端本身必须做到“零感存在”——闲时降频轮询（含 `Timer.tolerance` 合并唤醒）、按需后台异步采样（`proc_listchildpids` 子树查询而非全系统进程扫描）、隐藏控制台跳过富文本排版、严格有界内存缓冲与呼吸图标帧缓存，绝不与生图引擎争抢资源。
2. **松耦合壳子**：桌面端只负责进程生命周期、原生窗口体验与系统集成，不内嵌 Python 运行时或 InvokeAI 业务代码，确保后端自由升级。
3. **单一状态源**：所有 UI（菜单栏图标、窗口标题、控制台按钮、错误诊断页）由 `AppCoordinator.state: ServiceState` 单向驱动，禁止跨模块私自修改 UI 状态。
4. **优雅降级**：所有面向 InvokeAI API 或前端 DOM 的集成均须具备兜底逻辑与 `try/catch` 隔离，绝不因后端接口变更阻塞启动、画布交互或退出。
5. **原生克制**：遵循 macOS HIG——纯文字菜单、隐藏关闭不销毁画布、按需拦截退出、零第三方依赖。

---

## 2. 系统分层架构

```mermaid
flowchart TB
    subgraph UI["UI 层 (Sources/Bistre/UI)"]
        StatusBar["StatusBarController\n6 态矢量图标 · 内存/局域网 · 最近出图"]
        Console["ConsoleWindowController\n非激活浮窗 · 实时日志 · 诊断报告"]
        Prefs["PreferencesWindowController\n非激活浮窗 · 路径校验 · 偏好配置"]
        Menu["MenuBuilder & OutputPasteboard\n主菜单/Dock 菜单 · 出图剪贴板"]
        Term["TerminalLauncher\nGhostty / Terminal / iTerm2 / Warp"]
    end

    subgraph Web["Web 层 (Sources/Bistre/Web)"]
        MainWin["MainWebWindowController\nInvokeWebView · 双层遮罩 · SPA 就绪探测"]
        Bridge["WebViewBridge\nblob 导出 · 主题同步 · 就绪信号 · 上传"]
        Loading["LoadingPageHTML & OnboardingPageHTML\n4 阶段启动页 · 引导页 · 诊断页"]
    end

    subgraph App["App 协调层 (Sources/Bistre/App)"]
        Delegate["AppDelegate\nNSApplication 生命周期入口"]
        Coord["AppCoordinator\n单一状态源 · 防休眠 · 事件路由 · 退出决策"]
        Flow["InvokeInstallFlow\n安装/续装/更新交互编排"]
        SysEv["SystemEventMonitor\n休眠唤醒监听 · Carbon 全局热键"]
    end

    subgraph Core["BistreCore 核心层 (Sources/BistreCore · 零 AppKit 依赖)"]
        Proc["BackendProcessManager\nPOSIX 进程组托管 · 局域网绑定 · 镜像注入"]
        Updater["InvokeUpdater & AppUpdateChecker\n免限流版本检测 · DB 备份 · uv/pip · SemVer"]
        Health["HealthMonitor\n双级健康探针 · TCP 端口探测 · 队列查询"]
        Metrics["PowerAndMetrics & NetworkAndDiagnostics\nIOPMAssertion · RSS/压力 · 出图 · lsof · 报告"]
        Log["LogRingBuffer\n有界环形缓冲 · 10MB 运行期异步轮转"]
        Cfg["ConfigStore & L10n\nUserDefaults · 镜像预设 · 中英双语热切换"]
    end

    Backend["本地 invokeai-web (Python 3.12)"]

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

## 3. 模块职责边界（开发一致性约定）

后续新增功能时，请严格按以下边界归位，避免向 `AppDelegate` 或 `AppCoordinator` 堆砌具体实现细节：

| 目录 | 模块 | 负责 | 禁止 |
| :--- | :--- | :--- | :--- |
| `Bistre/App/` | `AppDelegate.swift` | 承接 macOS 系统生命周期回调并转发给 `AppCoordinator` | 禁止包含任何业务逻辑或 UI 构建 |
| `Bistre/App/` | `AppCoordinator.swift` | 维护唯一 `ServiceState`、串联模块回调、处理启动/休眠/退出与资源同步流程 | 禁止直接操作底层 `Process`、`URLSession`、`WKWebView` 或堆砌菜单/安装弹窗 |
| `Bistre/App/` | `InvokeInstallFlow.swift` | 编排首次选目录、从零安装/断点续装、InvokeAI 升级与 Bistre 更新结果弹窗（含「忽略此版本」） | 禁止直接管理进程组或轮询健康状态 |
| `Bistre/App/` | `UpdateScheduler.swift` / `SparkleUpdaterBridge.swift` | 延迟启动静默检查与 24h 低频定时检查（带 `Timer.tolerance`），驱动菜单栏提示与应用内 Toast；封装 Sparkle 2 应用内自更新（按需激活、未配置 `SUPublicEDKey` 时自动降级） | 禁止直接弹模态 `NSAlert` 或持有窗口控制器 |
| `Bistre/App/` | `SystemEventMonitor.swift` | `NSWorkspace.didWakeNotification` 与 Carbon 全局热键（`⌃⌥I`）注册/注销 | 禁止直接操作窗口显隐 |
| `BistreCore/` | `ConfigStore.swift` | 所有持久化键定义、默认值、PyPI/HF 镜像与 `INVOKEAI_DOWNLOAD_PROXY` 代理环境变量构造、自动更新与忽略版本持久化、衍生路径与 URL 计算（支持注入 `UserDefaults`） | 禁止依赖 AppKit/UI 层 |
| `BistreCore/` | `BackendProcessManager.swift` | 锁保护的进程组拉起、镜像与运行环境变量注入、`Pipe` 采集、同步优雅停止 (`SIGTERM` → `SIGKILL`)、启动进度分类 | 禁止持有窗口或弹 `NSAlert` |
| `BistreCore/` | `InvokeUpdater.swift` | 从零安装 InvokeAI（`uv`/`pip`）、免限流版本检测（镜像 Simple API / PyPI JSON / GitHub 网页重定向）、升级前 `invokeai.db` 备份、锁保护状态与纯解析函数 | 禁止直接弹窗或操作 UI 窗口 |
| `BistreCore/` | `AppUpdateChecker.swift` / `UpdatePolicy.swift` | Bistre 自身免限流更新检测（优先 GitHub `/releases/latest` 重定向，API 兜底）及纯函数自动检查节流与忽略版本过滤策略 | 禁止 `import Cocoa` 或弹 `NSAlert` |
| `BistreCore/` | `SemVer.swift` | 统一的语义化版本号比较工具（供 `InvokeUpdater` 与 `AppUpdateChecker` 共用） | 禁止重复实现版本比较逻辑 |
| `BistreCore/` | `HealthMonitor.swift` | 所有本地 HTTP/TCP 探测（健康检查、端口占用检测、队列状态查询）与响应 JSON 纯解析 | 禁止直接操作进程启停 |
| `BistreCore/` | `LogRingBuffer.swift` | 线程安全环形缓存（上限 5,000 行）、异步落盘至 `~/Library/Logs/Bistre/invokeai.log` 与运行期 10 MB 轮转、订阅者分发 | 禁止在主线程执行磁盘写入 |
| `BistreCore/` | `PowerAndMetrics.swift` | `IOPMAssertion` 防休眠、进程树 `ri_phys_footprint`（含 CPU + Metal/MPS）与峰值追踪、Mach `host_statistics64` 系统内存与压力 | 禁止直接操作 UI 控件 |
| `BistreCore/` | `NetworkAndDiagnostics.swift` | 纯文件系统最新出图发现、局域网 IP、macOS 系统 HTTP/SOCKS 代理读取与纯解析、`lsof` 端口占用溯源及纯解析、诊断报告构建 | 禁止依赖 `NSPasteboard` 或 UI 控件 |
| `BistreCore/` | `L10n.swift` | 中英文双语解析与热切换 | 禁止依赖 UI 控制器 |
| `Bistre/Web/` | `MainWebWindowController.swift` | `InvokeWebView` 右键菜单精简、双层启动遮罩与 SPA 渲染就绪探测、主窗口隐藏常驻、窗口尺寸与全屏状态记忆、缩放记忆与浮层百分比 HUD、去重主题应用 | 禁止管理后端进程 |
| `Bistre/Web/` | `WebViewBridge.swift` | `WKUIDelegate`、`WKNavigationDelegate`、`WKDownloadDelegate`、`WKScriptMessageHandler`、注入脚本与上传/导出目录独立记忆 | 禁止依赖 InvokeAI 私有 React/CSS 类名 |
| `Bistre/Web/` | `LoadingPageHTML.swift` / `OnboardingPageHTML.swift` | 无外部依赖的内联 HTML 模板（启动页、安装进度页、错误/端口冲突页、首次引导页） | 禁止硬编码与用户主题冲突的固定背景色 |
| `Bistre/UI/` | `NonactivatingPanel.swift` / `UpdateToastView.swift` / `UpdateWindowController.swift` | 通用 `.nonactivatingPanel` 浮窗基类、主窗口右下角毛玻璃应用内更新 Toast，以及居中 Sparkle 留白风格更新浮窗（统一单/双组件更新） | 禁止包含业务逻辑 |
| `Bistre/UI/` | `MenuBuilder.swift` / `OutputPasteboard.swift` / `AboutWindowController.swift` | 主菜单栏与 Dock 菜单构建、AppKit 图片剪贴板写入、按需懒创建的原生留白风格「关于 Bistre」版本浮窗（遵循 [DESIGN.md](DESIGN.md)） | 禁止包含服务状态机逻辑 |
| `Bistre/UI/` | `StatusBarController.swift` | 6 态矢量状态图标绘制、原生分段内存进度条视图（`menuWillOpen` 按需采样）、精简高频一级菜单与「工具与更新」二级菜单 | 禁止在菜单项中混入冗余图标或 emoji |
| `Bistre/UI/` | `ConsoleWindowController.swift` | 订阅 `LogRingBuffer`、浮窗位置/尺寸记忆、按日志级别着色、关键字实时过滤、实时内存摘要与一键复制诊断报告 | 禁止保存全量无界日志副本 |
| `Bistre/UI/` | `PreferencesWindowController.swift` | 3 页签原生偏好浮窗（通用 / 引擎与网络 / 高级）、根目录可执行文件实时校验、PyPI/HF 镜像配置、保存并通知重启需求 | 禁止直接重启后端进程（应通过 `onSettingsChanged` 交由协调器） |
| `Bistre/UI/` | `TerminalLauncher.swift` | 根据用户偏好拉起 Ghostty / Terminal / iTerm2 / Warp，激活 `.venv` 并导出镜像环境变量 | 禁止阻塞主线程 |

---

## 4. 服务状态机

```mermaid
stateDiagram-v2
    [*] --> idle
    idle --> externalAttached: 启动检测 9090 已是 InvokeAI
    idle --> portConflict: 启动前 TCP 探测被其他程序占用
    idle --> starting: 拉起 invokeai-web 进程组
    starting --> running: 健康探针通过
    starting --> crashed: 进程异常退出
    running --> stopping: 用户停止 / 重启 / 退出应用
    externalAttached --> stopping: 用户显式停止或重启
    running --> crashed: 运行中意外崩溃
    stopping --> idle: 进程组回收完成
    portConflict --> starting: 释放端口或修改端口后重试
    crashed --> starting: 用户点击重启
```

---

## 5. 关键契约与技术约束

### 5.1 JS ↔ Swift 桥接协议（`window.webkit.messageHandlers.invokeNative`）
所有从页面发往原生的消息统一使用 `{ action: String, ... }` 字典格式：

| `action` | 载荷字段 | 用途 |
| :--- | :--- | :--- |
| `restart` | 无 | 诊断页触发重启后端服务 |
| `openConsole` | 无 | 诊断页打开实时日志控制台 |
| `openPrefs` | 无 | 端口冲突/异常页或引导页直接打开偏好设置 |
| `pickRootDir` | 无 | 首次启动引导页打开目录选择器 |
| `setMirrors` | `pypi`, `hf` | 持久化引导页选择的可选 PyPI / HF 镜像预设 |
| `setLanguage` | `lang` | 在引导页直接实时切换中英文界面语言 |
| `installInvokeAI` | `pypi`, `hf` | 保存镜像配置、选择目标目录并展示实时进度卡从零安装 InvokeAI（支持断点续装） |
| `cancelInstall` | 无 | 优雅取消当前安装/更新进程，同时保留本地已下载包缓存 |
| `resumeInstall` | 无 | 复用已有 `.venv` 与本地包缓存继续未完成的 InvokeAI 安装 |
| `workspaceReady` | `gen` | 通知原生 React 工作台已挂载且经双帧 `requestAnimationFrame` 绘制完成，触发启动遮罩交叉淡出 |
| `themeChanged` | `r`, `g`, `b` (0..1), `hex`, `isDark` | 实时同步前端主题底色到原生窗口与标题栏（原生侧严格去重） |
| `saveBlob` | `filename`, `base64` | 将前端 `blob:` 导出数据转交原生 `NSSavePanel` 保存 |

### 5.2 队列状态、智能防休眠与静默信号
- `ServiceState` 仅描述后端进程健康状态；生图任务进度由 `QueueActivityState`（`idle`、`busy(inProgress, pending)`、`completedUnread(count)`）独立追踪。
- 当 `QueueActivityState` 为 `.busy` 且开启防休眠保护时，`PowerAssertionManager` 自动持有 `kIOPMAssertionTypePreventUserIdleSystemSleep`，队列清空或退出时自动释放。
- 菜单栏 18×18pt 极简水墨禅圆图标（粗细渐变、右下 45° 缺口自然怀抱信号点）搭配 6 态信号点：已停止（42% 禅圆无点）、启停中（琥珀呼吸）、运行空闲（苹果绿常亮）、生图中（天蓝呼吸）、后台完成待查看（Bistre 焦糖金常亮）、错误/端口冲突（珊瑚红常亮）。
- 仅当主窗口未处于前台时才设置 Dock 静默数字角标（`NSApp.dockTile.badgeLabel`），严禁调用 `requestUserAttention` 弹跳图标，窗口重新激活后自动清零。

### 5.3 独立非激活辅助浮窗
- `PreferencesWindowController` 与 `ConsoleWindowController` 均基于 `NonactivatingPanel`（`.nonactivatingPanel` + `orderFrontRegardless()`），从菜单栏呼出或关闭时不会将后台主窗口误带到前台。

### 5.4 进程组回收与外部进程边界
- 启动 `invokeai-web` 后立即调用 `setpgid(childPid, childPid)` 创建独立进程组；停止时通过 `killpg(pgid, SIGTERM)` 回收整个进程树（防止 PyTorch/MPS worker 泄漏），超时 5 秒后 `killpg(pgid, SIGKILL)` 兜底。
- 应用退出（`⌘Q`）时：
  - 若处于 `running`（本应用托管），自动清理托管进程组；
  - 若处于 `externalAttached`（外部手动启动），弹窗让用户选择「仅退出桌面端」或「退出并停止外部服务」。

### 5.5 右键菜单精简原则
- 严禁通过 JS 全局屏蔽 `contextmenu` 事件（会破坏 InvokeAI 画布自身的自定义右键菜单）。
- 必须通过 `InvokeWebView.willOpenMenu(_:with:)` 在 AppKit 层按 `WKMenuItemIdentifier` 精准剔除浏览器项（Reload、GoBack、GoForward 等），保留文本编辑与调试模式下的“检查元素”。

### 5.6 镜像源、模型下载代理注入与免限流升级
- `ConfigStore.mirrorEnvironmentVariables()` 作为单一真源统一生成 `PIP_INDEX_URL`、`UV_INDEX_URL`、`UV_DEFAULT_INDEX`、`HF_ENDPOINT` 与可选的 `INVOKEAI_DOWNLOAD_PROXY`，由 `BackendProcessManager`、`InvokeUpdater` 与 `TerminalLauncher` 共享复用。HF 镜像与下载代理互补分工（前者直连加速 Hugging Face 且不耗代理流量，后者无侵入注入覆盖 Civitai / 直链等来源，绝不改写用户 `invokeai.yaml`）。
- `InvokeUpdater` 严禁依赖 `api.github.com`（规避共享代理出口 IP 60 次/小时的匿名限流）：若用户配置了 PyPI 镜像则直查镜像 PEP 503 Simple API，否则查 `pypi.org/pypi/invokeai/json`，并以 `github.com/.../releases/latest` 的 `HEAD` 重定向作为兜底。
- 执行 `uv pip install --upgrade invokeai`（无 `uv` 时回退 `python -m pip`）前，自动将 `databases/invokeai.db` 备份为带旧版本号与时间戳的 `.bak` 文件。

---

## 6. 构建、签名与版本兼容策略

### 6.1 面向 InvokeAI 后端升级的兼容兜底
1. **双级健康探针**：优先请求 `GET /api/v1/app/version`（提取版本号）；若未来大版本移除该路径返回 `404`，自动降级为 `HEAD /` 返回 `< 500` 即判定健康。
2. **队列接口降级**：`fetchQueueBusyStatusSync` 限时 1 秒；若接口不可用或字段变更，返回 `nil` 并静默放行退出，绝不卡死应用。
3. **环境变量与额外参数**：通过 `INVOKEAI_HOST` / `INVOKEAI_PORT` 传递监听地址（不硬编码易变更的 CLI flag），并在偏好设置提供 `extraLaunchArgs` 供未来按需传入新参数（如 `--web-legacy`）。

### 6.2 桌面端自身迭代与本地签名
- 默认构建脚本 `Scripts/bundle.sh` 使用 ad-hoc 签名（`codesign --sign -`），开发迭代最快（增量构建 ~2 秒）。
- 如需让 macOS 跨版本永久识别为同一应用身份（避免「开机自启」等授权在重编后重置），可在「钥匙串访问」创建本地自签名代码签名证书，并通过环境变量 `BISTRE_SIGN_IDENTITY="Bistre Local Dev" ./Scripts/bundle.sh` 签名。

---

## 7. 新增功能开发 Checklist

在后续迭代中扩展新能力时，请按以下清单保持架构一致：
- [ ] **新增配置项**：先在 `ConfigStore` 声明键与带默认值的计算属性 → 再绑定到 `PreferencesWindowController` → 在 `AppCoordinator.preferencesWindowController.onSettingsChanged` 中响应热更新或标记 `needsRestart`。
- [ ] **新增系统级监听**：放入 `SystemEventMonitor`，通过回调暴露给 `AppCoordinator`，不要直接写在 `AppDelegate`。
- [ ] **新增页面注入脚本**：写入 `WebViewBridge` 并全程包裹 `try/catch`，使用防抖避免高频 DOM 回调。
- [ ] **新增本地 API 探测**：统一放在 `HealthMonitor` 中，必须设置显式超时（≤ 1.5s）并具备失败降级路径。
- [ ] **核心纯逻辑单测**：仅在 `Tests/BistreCoreTests` 中为无副作用的解析器、版本比较、环形缓冲、配置推导编写表驱动测试（总耗时 < 1 秒）；开发期用 `swift test --filter <SuiteName>` 定向验证，禁止为 AppKit UI 或系统调用堆砌 Mock 测试。
- [ ] **发布前验证**：执行 `swift test` 与 `./Scripts/bundle.sh` 确认零警告编译、签名校验通过，并验证冷启动、隐藏/唤起、`⌃⌥I`、`⌘Q` 进程组彻底回收。
