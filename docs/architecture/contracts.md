# Bistre 关键契约与技术约束

本文档记录跨层通信协议、进程生命周期边界与本地文件改写契约。顶层概览见 [ARCHITECTURE.md](../ARCHITECTURE.md)。

---

## 1. JS ↔ Swift 桥接协议（`window.webkit.messageHandlers.invokeNative`）

> 下表为正式版（`Release`）的动作契约。`Debug` 离线预览入口仅将桥接消息路由到本地预览页、临时设置面板与内存日志控制台（其中安装/选目录动作回到预览首页，重试动作切回启动页）。

只接受当前 WebView 主框架的 `{ action: String, ... }` 消息。工作台须匹配当前运行会话的源，仅限主题、就绪、Blob 导出与队列计数。非持久化临时页按角色授权，安装页只允许查看日志与取消。

| `action` | 载荷字段 | 用途 |
| :--- | :--- | :--- |
| `restart` | 无 | 诊断页触发重启 InvokeAI |
| `openConsole` | 无 | 诊断页、安装页打开实时日志控制台 |
| `openPrefs` | 无 | 端口冲突/异常页或引导页直接打开偏好设置 |
| `pickRootDir` | 无 | 首次启动引导页打开目录选择器 |
| `setMirrors` | `pypi`, `hf` | 持久化引导页选择的可选 PyPI / HF 镜像预设 |
| `setLanguage` | `lang` | 在引导页直接实时切换中英文界面语言 |
| `installInvokeAI` | `pypi`, `hf` | 保存镜像配置、选择目标目录并展示实时进度卡从零安装 InvokeAI（支持断点续装） |
| `cancelInstall` | 无 | 优雅取消当前安装/更新进程，同时保留本地已下载包缓存 |
| `resumeInstall` | 无 | 复用已有 `.venv` 与本地包缓存继续未完成的 InvokeAI 安装 |
| `workspaceReady` | `gen` | 通知原生 React 工作台已挂载且经双帧 `requestAnimationFrame` 绘制完成，触发启动遮罩交叉淡出 |
| `themeChanged` | `r`, `g`, `b` (0..1), `hex`, `isDark` | 实时同步前端主题底色到原生窗口与标题栏（原生侧严格去重） |
| `saveBlob` | `filename`, `base64` | 将前端 `blob:` 导出数据转交原生 `NSSavePanel` 保存（最大 64 MiB） |
| `queueSnapshot` | `queue.in_progress`, `pending`, `completed` | 工作台已有的未过滤队列计数，不携带凭据 |

---

## 2. 队列状态、智能防休眠与静默信号

- `ServiceState` 与队列的空闲、忙碌、未知、完成未读独立维护。仅记录正的完成增量。停止、重启、升级以及启用保护的退出均重新查询队列。忙碌或未知时默认取消。
- 当 `QueueActivityState` 为 `.busy` 且开启防休眠保护时，`PowerAssertionManager` 自动持有 `kIOPMAssertionTypePreventUserIdleSystemSleep`，队列清空或退出时自动释放。 持续未知时，在最后一次忙碌读数 30 秒后的下一次检查释放。
- 菜单栏 18×18pt 极简水墨禅圆图标（粗细渐变、右下 45° 缺口自然怀抱信号点）搭配状态信号点：已停止（42% 禅圆无点）、启停中（琥珀呼吸）、队列未知（黄色）、运行空闲（苹果绿常亮）、生图中（天蓝呼吸）、后台完成待查看（Bistre 焦糖金常亮）、错误/端口冲突（珊瑚红常亮）。
- 仅当主窗口未处于前台时才设置 Dock 静默数字角标（`NSApp.dockTile.badgeLabel`），严禁调用 `requestUserAttention` 弹跳图标，窗口重新激活后自动清零。

---

## 3. 独立非激活辅助浮窗

- `PreferencesWindowController` 与 `ConsoleWindowController` 均基于 `NonactivatingPanel`（`.nonactivatingPanel` + `orderFrontRegardless()`），从菜单栏呼出或关闭时不会将后台主窗口误带到前台。
- 承载 SwiftUI `Form` 的 `PreferencesWindowController` 使用 `FirstMouseHostingView`（`acceptsFirstMouse -> true`）、`becomesKeyOnlyIfNeeded = false` 与 `isMovableByWindowBackground = false`，在绝不调用 `NSApp.activate()` 的前提下保证所有按钮、开关与页签首击即响。

---

## 4. 进程组回收与外部进程边界

- `RuntimeSession` 在启动或附着时冻结根目录、主机、端口与代次。通过 `posix_spawn` 的 `POSIX_SPAWN_SETPGROUP` 在执行前创建独立组。托管组先收 SIGTERM，5 秒后未退出则发 SIGKILL。后台确认回收及端口释放后才进入下一步。
- 外部实例仅在用户同意、原监听 PID、UID、启动时间和启动路径通过复核时发送 SIGTERM。失败时中止，不按命令行批量清理。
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
- 按环境变量、YAML 中的 `db_dir`、默认目录的顺序定位数据库。通过 SQLite 在线备份获取一致快照，切换到 DELETE 日志模式并执行 `quick_check(1)` 后发布。已有库备份失败时中止。升级锁定目标版本，安装前后读取本地包元数据。

---

## 7. `invokeai.yaml` 无损编辑契约

- `InvokeYamlConfig` 采用零第三方依赖的行级安全读写器：
  - **保留**：原有注释、空行、缩进、行尾注释与未纳管字段原样保留。
  - **跳过保护**：`host`、`port`（由 Bistre 通过环境变量注入）与 `schema_version` 永不被表单覆写。
  - **原子写入**：先写同目录临时文件再原子替换，避免半截损坏。
  - **按修改提交**　切换根目录使旧请求与基线失效。后台串行检查原文件内容、原子写入，成功后更新应用设置。只有明确清空或恢复默认才删除对应键，显式 `multiuser` 保留。
- **温和重启确认**：保存需重启的配置项时，若 InvokeAI 未运行则静默生效；若正在运行则弹窗询问「立即重启 InvokeAI / 稍后手动重启」（生图队列繁忙时默认建议稍后重启）。
- **首次使用模式引导**：启动前若 `invokeai.yaml` 未显式设置 `multiuser` 且用户未勾选不再提示，弹出双卡片原生留白引导（面向用户文案不暴露底层键名，单人本地默认推荐写入 `multiuser: false`）；若同时开启「允许局域网访问」则附加安全提示。

---

## 8. 增强简体中文界面补丁契约（`WebUILocalePatcher`）

- 译文静态资源随 `.app/Contents/Resources/WebUILocales/zh-CN/` 打包（基准版本 `7.0.1`，译文由 AI 生成、未经人工校对，UI 与文档均显式标注）。
- **动态探测**：扫描 `.venv/lib/python*/site-packages/invokeai/frontend/{webv2,web}/dist`，绝不写死 Python 次版本或前端 bundle hash 文件名。
- **备份与还原**　按构建存放于 `<invokeRoot>/.bistre_locale_backup/builds/<id>/`，清单包含原始文件存在性及应用前后摘要，覆盖 `zh`、`zh-CN`、入口与脚本。还原前核对全部文件。只删除本次新增且未改动的文件。旧 `orig/` 不直接套用。无清单的 7.0.1 仅在版本、入口与脚本逆向替换后的摘要、三份增强译文及三个别名均匹配时，使用官方 wheel 资源恢复。
- **安全门禁解锁**：纯函数正则替换 `index.html` 中的 `var ready = ["en"];` 与 `shell-shared-*.js` 中的 `"zh-CN":{"translated":...}` 门禁。若未来 InvokeAI 前端结构变更导致未匹配到模式，安全跳过并返回结构化警告，绝不破坏前端资源。
- **前端刷新与升级提示**：应用或还原后无需重启后端，显式提示并提供一键「立即强制刷新」（清理 `WKWebsiteDataStore` 缓存并重载）；InvokeAI 升级完成后，若此前已应用该补丁，提示用户可前往偏好设置重新应用。

---

## 9. 零轮询运行期遥测与 Swap 预警契约

- **数据源**：通过 `RuntimeTelemetryParser` 直接从现有 `LogRingBuffer` 实时流纯函数解析最近加载的模型（`[MODEL CACHE] Loaded/Unloaded`）、tqdm 步数/步速（`s/it` / `it/s`）、显存预算不足（`VRAM budget ... short by ...`）与 MPS SDPA 溢出警告，**零额外 HTTP 轮询**。
- **Swap 采样**：通过微秒级 `sysctlbyname("vm.swapusage")` 仅在菜单打开、控制台可见或主窗口可见且生图队列繁忙（每 10 秒低频）时于 `.utility` 队列采样；阈值 `≥ 4 GB` 视为高 Swap。
- **三层克制呈现**：
  1. 主窗口右下角 `PerformanceToastView`（同次会话按 `dedupeKey` 去重，提供一键直达「生成与内存」与「实时日志」）；
  2. 状态栏菜单动态展示生图步速、最近 2 个加载事件摘要与高 Swap 提示（正常态保持紧凑 48pt 高度）；
  3. 控制台顶栏摘要顺带标注高 Swap，不改动高速 `NSTextView` 内核。

## 10. 日志、采样与界面更新

- 管道按进程拼接 UTF-8、CRLF 和回车进度，单行上限 16 KiB。历史记录同时受 5,000 行、2 MiB 限制。写盘和遥测共用约 100 ms 的批次，等待区上限 512 KiB。积压溢出时优先保留新数据，并记录丢弃字节数。
- 关闭或遮挡控制台时取消订阅。重新显示时根据游标补齐记录，历史已淘汰则重建。搜索与级别过滤在后台执行，显示区上限 420,000 个 UTF-16 单元。
- 生成步数变化只更新已打开的菜单文字。模型总大小和加载时设备占用分开显示。Swap 只报告用量与压力，压力升高且使用量达到阈值才提示。
- 一个窗口同时只展示一条浮动提示。性能提示优先，更新提示延后。正常停止、暂停、端口冲突和错误按状态提供不同动作。
