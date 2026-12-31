# Bistre 模块职责清单

本文档记录 `Sources/` 下各模块的职责与边界约定。顶层分层与状态机见 [ARCHITECTURE.md](../ARCHITECTURE.md)。

| 目录 | 模块 | 负责 | 禁止 |
| :--- | :--- | :--- | :--- |
| `Bistre/App/` | `main.swift` / `DevAppDelegate.swift` | 按编译配置选择运行入口；`Debug` 使用独立的离线预览菜单、真实 UI 视图与内存日志 | 在离线预览中触达正式后端、系统状态栏、全局热键、安装目录或更新流程 |
| `Bistre/App/` | `AppDelegate.swift` | 承接 macOS 系统生命周期回调并转发给 `AppCoordinator` | 包含任何业务逻辑或 UI 构建 |
| `Bistre/App/` | `AppCoordinator+Lifecycle.swift` / `AppCoordinator+Wiring.swift` / `AppCoordinator+Utilities.swift` / `AppCoordinator.swift` | 维护唯一 `ServiceState`、串联模块回调、处理启动/休眠/退出与资源同步流程 | 直接操作底层 `Process`、`URLSession`、`WKWebView` 或堆砌菜单/安装弹窗 |
| `Bistre/App/` | `LogPresentation.swift` | 后台解析进度、合并待展示的告警和步骤 | 在后台调用 AppKit |
| `Bistre/App/` | `InvokeInstallFlow.swift` | 编排首次选目录、从零安装/断点续装、InvokeAI 升级与 Bistre 更新结果弹窗（含「忽略此版本」） | 直接管理进程组或轮询健康状态 |
| `Bistre/App/` | `UpdateScheduler.swift` / `SparkleUpdaterBridge.swift` | 延迟启动静默检查与 24h 低频定时检查（带 `Timer.tolerance`），驱动菜单栏提示与应用内 Toast；封装 Sparkle 2 应用内自更新（按需激活、未配置 `SUPublicEDKey` 时自动降级） | 直接弹模态 `NSAlert` 或持有窗口控制器 |
| `Bistre/App/` | `SystemEventMonitor.swift` | `NSWorkspace.didWakeNotification` 与 Carbon 全局热键（`⌃⌥I`）注册/注销 | 直接操作窗口显隐 |
| `Bistre/App/` | `MultiuserPromptFlow.swift` | 启动前检测 `invokeai.yaml` 是否显式配置 `multiuser`，弹出单人/多人模式引导及局域网安全提示 | 直接读写底层 YAML 字符串或管理进程组 |
| `BistreCore/` | `ConfigStore.swift` | 持久化键定义、默认值、PyPI/HF 镜像与 `INVOKEAI_DOWNLOAD_PROXY` 环境变量构造、自动更新与忽略版本持久化、衍生路径与 URL 计算（支持注入 `UserDefaults`） | 依赖 AppKit/UI 层 |
| `BistreCore/` | `EngineSettings.swift` / `InvokeYamlConfig.swift` | 声明式 `invokeai.yaml` 字段元数据、零第三方依赖的注释无损行级安全读写器与原子写入 | 依赖 AppKit/UI 层或改写 `host`/`port`/`schema_version` |
| `BistreCore/` | `WebUILocalePatcher.swift` | 动态定位 InvokeAI 前端 `dist` 目录、正则 patch `index.html` 与 `shell-shared-*.js` 的 `zh-CN` 门禁、原始文件备份与一键还原 | 写死 hash 文件名或依赖 AppKit/UI 层 |
| `BistreCore/` | `RuntimeSession.swift` / `ExternalService.swift` / `BackendProcessManager.swift` | 会话快照、外部监听身份复查、锁保护的进程组拉起、镜像与运行环境变量注入、`Pipe` 采集、同步优雅停止 (`SIGTERM` → `SIGKILL`)、启动进度分类 | 持有窗口或弹 `NSAlert` |
| `BistreCore/` | `DatabaseBackup.swift` / `InvokeUpdater+Install.swift` / `InvokeUpdater.swift` | 从零安装 InvokeAI（`uv`/`pip`）、免限流版本检测（镜像 Simple API / PyPI JSON / GitHub 网页重定向）、升级前 SQLite 快照校验与目标版本核对、锁保护状态与纯解析函数 | 直接弹窗或操作 UI 窗口 |
| `BistreCore/` | `AppUpdateChecker.swift` / `UpdatePolicy.swift` | Bistre 自身免限流更新检测（优先 GitHub `/releases/latest` 重定向，API 兜底）及纯函数自动检查节流与忽略版本过滤策略 | `import Cocoa` 或弹 `NSAlert` |
| `BistreCore/` | `SemVer.swift` | 统一的语义化版本号比较工具（供 `InvokeUpdater` 与 `AppUpdateChecker` 共用） | 重复实现版本比较逻辑 |
| `BistreCore/` | `HealthMonitor.swift` | 所有本地 HTTP/TCP 探测（健康检查、端口占用检测、队列状态查询）与响应 JSON 纯解析 | 直接操作进程启停 |
| `BistreCore/` | `LogPipe.swift` / `LogHistory.swift` / `LogRingBuffer.swift` | 非阻塞管道、分行解码与环形缓存（5,000 行、2 MiB、单行 16 KiB）、异步落盘至 `~/Library/Logs/Bistre/invokeai.log` 与运行期 10 MB 轮转、订阅者分发 | 在主线程执行磁盘写入 |
| `BistreCore/` | `PowerAndMetrics.swift` | `IOPMAssertion` 防休眠、进程树 `ri_phys_footprint`（含 CPU + Metal/MPS）与峰值追踪、Mach `host_statistics64` 系统内存与压力、`sysctl vm.swapusage` Swap 采样 | 直接操作 UI 控件 |
| `BistreCore/` | `RuntimeTelemetryParser.swift` | 零网络开销的纯函数日志遥测解析器（最近加载的模型及加载时设备占用、tqdm 步数/步速、VRAM 缺口、MPS SDPA 注意力溢出）与有界会话去重追踪器 | 发起网络请求或依赖 AppKit/UI 层 |
| `BistreCore/` | `NetworkAndDiagnostics.swift` | 局域网 IP、macOS 系统 HTTP/SOCKS 代理读取与纯解析、`lsof` 端口占用溯源及纯解析、诊断报告构建（省略原始日志、私有路径及参数值） | 依赖 `NSPasteboard` 或 UI 控件 |
| `BistreCore/` | `L10n.swift` | 中英文双语解析与热切换 | 依赖 UI 控制器 |
| `Bistre/Web/` | `MainWebWindowController.swift` | `InvokeWebView` 右键菜单精简、双层启动遮罩与 SPA 渲染就绪探测、主窗口隐藏常驻、窗口尺寸与全屏状态记忆、缩放记忆与浮层百分比 HUD、去重主题应用 | 管理后端进程 |
| `Bistre/Web/` | `WebViewBridge+Scripts.swift` / `WebViewBridge.swift` | `WKUIDelegate`、`WKNavigationDelegate`、`WKDownloadDelegate`、`WKScriptMessageHandler`、页面权限校验、注入脚本与上传/导出目录独立记忆 | 依赖 InvokeAI 私有 React/CSS 类名 |
| `Bistre/Web/` | `ServicePageHTML.swift` / `LoadingPageHTML.swift` / `OnboardingPageHTML.swift` | 无外部依赖的内联 HTML 模板（启动页、安装进度页、停止、暂停、失败与端口冲突页、首次引导页） | 硬编码与用户主题冲突的固定背景色 |
| `Bistre/UI/` | `NonactivatingPanel.swift` / `WindowToasts.swift` / `UpdateToastView.swift` / `PerformanceToastView.swift` / `UpdateWindowController.swift` | 通用 `.nonactivatingPanel` 浮窗基类、通知优先级与可见性、主窗口右下角毛玻璃更新/性能预警 Toast，以及居中 Sparkle 留白风格更新浮窗 | 包含业务逻辑 |
| `Bistre/UI/` | `MenuBuilder.swift` / `AboutWindowController.swift` | 主菜单构建、按需懒创建的原生留白风格「关于 Bistre」版本浮窗（遵循 [DESIGN.md](../DESIGN.md)） | 包含服务状态机逻辑 |
| `Bistre/UI/` | `StatusBarController.swift` | 矢量状态图标绘制、原生分段内存进度条视图（`menuWillOpen` 按需采样）、精简高频一级菜单与「工具与更新」二级菜单 | 在菜单项中混入冗余图标或 emoji |
| `Bistre/UI/` | `ConsoleWindowController.swift` | 订阅 `LogRingBuffer`、浮窗位置/尺寸记忆、按日志级别着色、关键字实时过滤、实时内存摘要与一键复制诊断报告 | 保存全量无界日志副本 |
| `Bistre/UI/` | `PreferencesWindowController.swift` | 轻量 `NonactivatingPanel` 宿主，托管 SwiftUI 分组卡片偏好设置，保存并通知重启需求 | 直接重启后端进程（应通过 `onSettingsChanged` 交由协调器） |
| `Bistre/UI/` | `PreferencesViewModel.swift` / `PreferencesSwiftUIView.swift` | 4 页签现代 SwiftUI `FormStyle.grouped` 偏好设置（通用 / 连接与目录 / 生成与内存 / 高级）、`invokeai.yaml` 精选编辑与增强中文补丁入口 | 在主线程同步读写磁盘或直接重启后端 |
| `Bistre/UI/` | `TerminalLauncher.swift` | 根据用户偏好拉起 Ghostty / Terminal / iTerm2 / Warp，激活 `.venv` 并导出镜像环境变量 | 阻塞主线程 |
