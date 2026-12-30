# Bistre 关键契约与技术约束

本文档记录跨层通信协议、进程生命周期边界与本地文件改写契约。顶层概览见 [ARCHITECTURE.zh-CN.md](../ARCHITECTURE.zh-CN.md) / [ARCHITECTURE.md](../ARCHITECTURE.md)。

---

## 1. JS ↔ Swift 桥接协议（`window.webkit.messageHandlers.invokeNative`）

所有从页面发往原生的消息统一使用 `{ action: String, ... }` 字典格式：

| `action` | 载荷字段 | 用途 |
| :--- | :--- | :--- |
| `restart` | 无 | 诊断页触发重启 InvokeAI |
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

---

## 2. 队列状态、智能防休眠与静默信号

- `ServiceState` 仅描述后端进程健康状态；生图任务进度由 `QueueActivityState`（`idle`、`busy(inProgress, pending)`、`completedUnread(count)`）独立追踪。
- 当 `QueueActivityState` 为 `.busy` 且开启防休眠保护时，`PowerAssertionManager` 自动持有 `kIOPMAssertionTypePreventUserIdleSystemSleep`，队列清空或退出时自动释放。
- 菜单栏 18×18pt 极简水墨禅圆图标（粗细渐变、右下 45° 缺口自然怀抱信号点）搭配 6 态信号点：已停止（42% 禅圆无点）、启停中（琥珀呼吸）、运行空闲（苹果绿常亮）、生图中（天蓝呼吸）、后台完成待查看（Bistre 焦糖金常亮）、错误/端口冲突（珊瑚红常亮）。
- 仅当主窗口未处于前台时才设置 Dock 静默数字角标（`NSApp.dockTile.badgeLabel`），严禁调用 `requestUserAttention` 弹跳图标，窗口重新激活后自动清零。

---

## 3. 独立非激活辅助浮窗

- `PreferencesWindowController` 与 `ConsoleWindowController` 均基于 `NonactivatingPanel`（`.nonactivatingPanel` + `orderFrontRegardless()`），从菜单栏呼出或关闭时不会将后台主窗口误带到前台。
- 承载 SwiftUI `Form` 的 `PreferencesWindowController` 使用 `FirstMouseHostingView`（`acceptsFirstMouse -> true`）、`becomesKeyOnlyIfNeeded = false` 与 `isMovableByWindowBackground = false`，在绝不调用 `NSApp.activate()` 的前提下保证所有按钮、开关与页签首击即响。

---

## 4. 进程组回收与外部进程边界

- 启动 `invokeai-web` 后立即调用 `setpgid(childPid, childPid)` 创建独立进程组；停止时通过 `killpg(pgid, SIGTERM)` 回收整个进程树（防止 PyTorch/MPS worker 泄漏），超时 5 秒后 `killpg(pgid, SIGKILL)` 兜底。
- 应用退出（`⌘Q`）时：
  - 若处于 `running`（本应用托管），自动清理托管进程组；
  - 若处于 `externalAttached`（外部手动启动），弹窗让用户选择「仅退出桌面端」或「退出并停止 InvokeAI」。

---

## 5. 右键菜单精简原则

- 严禁通过 JS 全局屏蔽 `contextmenu` 事件（会破坏 InvokeAI 画布自身的自定义右键菜单）。
- 必须通过 `InvokeWebView.willOpenMenu(_:with:)` 在 AppKit 层按 `WKMenuItemIdentifier` 精准剔除浏览器项（Reload、GoBack、GoForward 等），保留文本编辑与调试模式下的「检查元素」。

---

## 6. 镜像源、模型下载代理注入与免限流升级

- `ConfigStore.mirrorEnvironmentVariables()` 作为单一真源统一生成 `PIP_INDEX_URL`、`UV_INDEX_URL`、`UV_DEFAULT_INDEX`、`HF_ENDPOINT` 与可选的 `INVOKEAI_DOWNLOAD_PROXY`，由 `BackendProcessManager`、`InvokeUpdater` 与 `TerminalLauncher` 共享复用。
- HF 镜像与下载代理互补分工（前者直连加速 Hugging Face 且不耗代理流量，后者无侵入注入覆盖 Civitai / 直链等来源，绝不改写用户 `invokeai.yaml`）。
- `InvokeUpdater` 严禁依赖 `api.github.com`（规避共享代理出口 IP 60 次/小时的匿名限流）：若用户配置了 PyPI 镜像则直查镜像 PEP 503 Simple API，否则查 `pypi.org/pypi/invokeai/json`，并以 `github.com/.../releases/latest` 的 `HEAD` 重定向作为兜底。
- 执行 `uv pip install --upgrade invokeai`（无 `uv` 时回退 `python -m pip`）前，自动将 `databases/invokeai.db` 备份为带旧版本号与时间戳的 `.bak` 文件。

---

## 7. `invokeai.yaml` 无损编辑契约

- `InvokeYamlConfig` 采用零第三方依赖的行级安全读写器：
  - **保留**：原有注释、空行、缩进、行尾注释与未纳管字段原样保留。
  - **跳过保护**：`host`、`port`（由 Bistre 通过环境变量注入）与 `schema_version` 永不被表单覆写。
  - **原子写入**：先写同目录临时文件再原子替换，避免半截损坏。
  - **默认值清理**：通过纯函数 `diffChanges(loaded:desired:)` 计算最小变更——除 `multiuser` 始终保留显式 `true`/`false` 外，其他纳管字段切回默认值或留空时自动删除该行。
- **温和重启确认**：保存需重启的配置项时，若 InvokeAI 未运行则静默生效；若正在运行则弹窗询问「立即重启 InvokeAI / 稍后手动重启」（生图队列繁忙时默认建议稍后重启）。
- **首次使用模式引导**：启动前若 `invokeai.yaml` 未显式设置 `multiuser` 且用户未勾选不再提示，弹出双卡片原生留白引导（面向用户文案不暴露底层键名，单人本地默认推荐写入 `multiuser: false`）；若同时开启「允许局域网访问」则附加安全提示。

---

## 8. 增强简体中文界面补丁契约（`WebUILocalePatcher`）

- 译文静态资源随 `.app/Contents/Resources/WebUILocales/zh-CN/` 打包（基准版本 `7.0.1`，译文由 AI 生成、未经人工校对，UI 与文档均显式标注）。
- **动态探测**：扫描 `.venv/lib/python*/site-packages/invokeai/frontend/{webv2,web}/dist`，绝不写死 Python 次版本或前端 bundle hash 文件名。
- **备份与还原**：首次应用前将原始 `zh-CN*.json`、`index.html` 与 `shell-shared-*.js` 备份至 `<invokeRoot>/.bistre_locale_backup/orig/`，支持一键无损还原并清理新增的 `zh*.json`。
- **安全门禁解锁**：纯函数正则替换 `index.html` 中的 `var ready = ["en"];` 与 `shell-shared-*.js` 中的 `"zh-CN":{"translated":...}` 门禁。若未来 InvokeAI 前端结构变更导致未匹配到模式，安全跳过并返回结构化警告，绝不破坏前端资源。
- **前端刷新与升级提示**：应用或还原后无需重启后端，显式提示并提供一键「立即强制刷新」（清理 `WKWebsiteDataStore` 缓存并重载）；InvokeAI 升级完成后，若此前已应用该补丁，提示用户可前往偏好设置重新应用。

---

## 9. 零轮询运行期遥测与 Swap 预警契约

- **数据源**：通过 `RuntimeTelemetryParser` 直接从现有 `LogRingBuffer` 实时流纯函数解析常驻模型（`[MODEL CACHE] Loaded/Unloaded`）、tqdm 步数/步速（`s/it` / `it/s`）、显存预算不足（`VRAM budget ... short by ...`）与 MPS SDPA 溢出警告，**零额外 HTTP 轮询**。
- **Swap 采样**：通过微秒级 `sysctlbyname("vm.swapusage")` 仅在菜单打开、控制台可见或生图队列繁忙（每 10 秒低频）时于 `.utility` 队列采样；阈值 `≥ 4 GB` 视为高 Swap。
- **三层克制呈现**：
  1. 主窗口右下角 `PerformanceToastView`（同次会话按 `dedupeKey` 去重，提供一键直达「引擎配置」与「实时日志」）；
  2. 状态栏菜单动态展示生图步速、前 2 个最大常驻模型摘要与高 Swap 提示（正常态保持紧凑 48pt 高度）；
  3. 控制台顶栏摘要顺带标注高 Swap，不改动高速 `NSTextView` 内核。
