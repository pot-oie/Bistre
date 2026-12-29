# Bistre 架构设计文档

[English](ARCHITECTURE.md) | [简体中文](ARCHITECTURE.zh-CN.md)

本文档记录 **Bistre**（非官方 InvokeAI 原生 macOS 桌面端）的分层架构、模块职责边界、核心状态机、桥接协议以及跨版本兼容约定，作为后续迭代开发的一致性基准。

---

## 1. 设计目标与工程原则

1. **松耦合壳子**：桌面端只负责进程生命周期、原生窗口体验与系统集成，不内嵌 Python 运行时或 InvokeAI 业务代码，确保后端自由升级。
2. **单一状态源**：所有 UI（菜单栏图标、窗口标题、控制台按钮、错误诊断页）由 `AppCoordinator.state: ServiceState` 单向驱动，禁止跨模块私自修改 UI 状态。
3. **优雅降级**：所有面向 InvokeAI API 或前端 DOM 的集成均须具备兜底逻辑与 `try/catch` 隔离，绝不因后端接口变更阻塞启动、画布交互或退出。
4. **原生克制**：遵循 macOS HIG——纯文字菜单、隐藏关闭不销毁画布、按需拦截退出、零第三方依赖。

---

## 2. 系统分层架构

```mermaid
flowchart TB
    subgraph UI["UI 层 (Sources/Bistre/UI)"]
        StatusBar["StatusBarController\n矢量状态图标 · 纯文字菜单"]
        Console["ConsoleWindowController\n实时日志 · 级别高亮 · 关键字过滤"]
        Prefs["PreferencesWindowController\n路径实时校验 · 偏好配置"]
        Term["TerminalLauncher\nGhostty / Terminal / iTerm2 / Warp"]
    end

    subgraph Web["Web 层 (Sources/Bistre/Web)"]
        MainWin["MainWebWindowController\nInvokeWebView · 隐藏常驻 · 紧凑顶栏"]
        Bridge["WebViewBridge\nblob 导出 · 主题同步 · 文件上传 · 外链分流"]
        Loading["LoadingPageHTML\n启动骨架页 · 端口冲突/异常诊断页"]
    end

    subgraph App["App 协调层 (Sources/Bistre/App)"]
        Delegate["AppDelegate\nNSApplication 生命周期入口"]
        Coord["AppCoordinator\n单一状态源 · 事件路由 · 退出决策"]
    end

    subgraph Core["Core 核心层 (Sources/Bistre/Core)"]
        Proc["BackendProcessManager\nPOSIX 进程组托管 (setpgid/killpg)"]
        Health["HealthMonitor\n双级健康探针 · TCP 端口探测 · 队列查询"]
        SysEv["SystemEventMonitor\n休眠唤醒监听 · Carbon 全局热键"]
        Log["LogRingBuffer\n有界环形缓冲 · 10MB 异步落盘轮转"]
        Cfg["ConfigStore\nUserDefaults 配置持久化"]
    end

    Backend["本地 invokeai-web (Python 3.12)"]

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

## 3. 模块职责边界（开发一致性约定）

后续新增功能时，请严格按以下边界归位，避免向 `AppDelegate` 或 `AppCoordinator` 堆砌具体实现细节：

| 目录 | 模块 | 负责 | 禁止 |
| :--- | :--- | :--- | :--- |
| `App/` | `AppDelegate.swift` | 承接 macOS 系统生命周期回调并转发给 `AppCoordinator` | 禁止包含任何业务逻辑或 UI 构建 |
| `App/` | `AppCoordinator.swift` | 维护唯一 `ServiceState`、串联模块回调、构建主菜单/Dock 菜单、处理启动/休眠/退出流程 | 禁止直接操作底层 `Process`、`URLSession` 或 `WKWebView` 内部配置 |
| `Core/` | `ConfigStore.swift` | 所有持久化键定义、默认值、衍生路径与 URL 计算 | 禁止依赖 UI 层 |
| `Core/` | `BackendProcessManager.swift` | 进程组拉起、环境变量注入、`Pipe` 采集、同步优雅停止 (`SIGTERM` → `SIGKILL`) | 禁止持有窗口或弹 `NSAlert` |
| `Core/` | `HealthMonitor.swift` | 所有本地 HTTP/TCP 探测（健康检查、端口占用检测、队列状态查询） | 禁止直接操作进程启停 |
| `Core/` | `LogRingBuffer.swift` | 线程安全环形缓存（上限 5,000 行）、异步文件落盘与轮转、订阅者分发 | 禁止在主线程执行磁盘写入 |
| `Core/` | `SystemEventMonitor.swift` | `NSWorkspace.didWakeNotification` 与 Carbon 全局热键（`⌃⌥I`）注册/注销 | 禁止直接操作窗口显隐 |
| `Web/` | `MainWebWindowController.swift` | `InvokeWebView` 子类（右键菜单精简）、主窗口生命周期（关闭仅 `orderOut`）、顶栏样式与主题色应用 | 禁止管理后端进程 |
| `Web/` | `WebViewBridge.swift` | `WKUIDelegate`、`WKNavigationDelegate`、`WKDownloadDelegate`、`WKScriptMessageHandler` 与注入脚本 | 禁止依赖 InvokeAI 私有 React/CSS 类名 |
| `Web/` | `LoadingPageHTML.swift` | 无外部依赖的内联 HTML 模板（启动页、错误/端口冲突页） | 禁止硬编码与用户主题冲突的固定背景色 |
| `UI/` | `StatusBarController.swift` | 矢量状态图标绘制、纯文字下拉菜单、状态文案同步 | 禁止在菜单项中混入冗余图标或 emoji |
| `UI/` | `ConsoleWindowController.swift` | 订阅 `LogRingBuffer`、按日志级别着色、关键字实时过滤 | 禁止保存全量无界日志副本 |
| `UI/` | `PreferencesWindowController.swift` | 偏好表单展示、根目录可执行文件实时校验、保存并通知重启需求 | 禁止直接重启后端进程（应通过 `onSettingsChanged` 交由协调器） |
| `UI/` | `TerminalLauncher.swift` | 根据用户偏好拉起 Ghostty / Terminal / iTerm2 / Warp 并激活 `.venv` | 禁止阻塞主线程 |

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
| `openPrefs` | 无 | 端口冲突/异常页直接打开偏好设置 |
| `themeChanged` | `r`, `g`, `b` (0..1), `hex`, `isDark` | 实时同步前端主题底色到原生窗口与标题栏 |
| `saveBlob` | `filename`, `base64` | 将前端 `blob:` 导出数据转交原生 `NSSavePanel` 保存 |

### 5.2 进程组回收与外部进程边界
- 启动 `invokeai-web` 后立即调用 `setpgid(childPid, childPid)` 创建独立进程组；停止时通过 `killpg(pgid, SIGTERM)` 回收整个进程树（防止 PyTorch/MPS worker 泄漏），超时 5 秒后 `killpg(pgid, SIGKILL)` 兜底。
- 应用退出（`⌘Q`）时：
  - 若处于 `running`（本应用托管），自动清理托管进程组；
  - 若处于 `externalAttached`（外部手动启动），弹窗让用户选择「仅退出桌面端」或「退出并停止外部服务」。

### 5.3 右键菜单精简原则
- 严禁通过 JS 全局屏蔽 `contextmenu` 事件（会破坏 InvokeAI 画布自身的自定义右键菜单）。
- 必须通过 `InvokeWebView.willOpenMenu(_:with:)` 在 AppKit 层按 `WKMenuItemIdentifier` 精准剔除浏览器项（Reload、GoBack、GoForward 等），保留文本编辑与调试模式下的“检查元素”。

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
- [ ] **发布前验证**：执行 `./Scripts/bundle.sh` 确认零警告编译、签名校验通过，并验证冷启动、隐藏/唤起、`⌃⌥I`、`⌘Q` 进程组彻底回收。
