# 构建、签名、发版与兼容策略

本文档记录 Bistre 的构建打包、Sparkle 2 自更新、版号发版节奏、InvokeAI 跨版本兼容兜底以及新增功能开发清单。

---

## 1. 面向 InvokeAI 后端升级的兼容兜底

1. **本地服务识别**　首次连接与失联重试要求版本 JSON 和有效的认证状态或队列响应。拒绝重定向，单个请求超时 1.5 秒，响应上限 128 KiB。
2. **队列兼容**　缺少字段、接口不可达及未授权分别标记为未知。401/403 后常规队列轮询退避 60 秒。停服前独立复查，无法确认时默认取消。
3. **环境变量与额外参数**：通过 `INVOKEAI_HOST` / `INVOKEAI_PORT` 传递监听地址（不硬编码易变更的 CLI flag），并在偏好设置提供 `extraLaunchArgs` 供未来按需传入新参数。

---

## 2. 桌面端构建、签名与 Sparkle 2

- `WebUILocales/Official-7.0.1` 保留 [PyPI 官方 7.0.1 wheel](https://pypi.org/project/InvokeAI/7.0.1/#files) 的三份原始中文资源和 LICENSE、NOTICE。来源为 `invokeai/frontend/webv2/dist/locales/zh-CN*.json`。wheel 的 SHA-256 为 `cb8b5aca80b02ab7e4e5e0acbc9af904519b0c8a5319aa294aa00b9608e9ebca`，仅用于匹配旧安装。

- SQLite 在线备份使用系统 `libsqlite3`，前端文件摘要使用系统 CryptoKit。首次安装选择 Python 3.12。

### 开发、候选包与本机安装

| 阶段 | 命令或操作 | 职责与边界 |
| :--- | :--- | :--- |
| 日常调试 | `./Scripts/bundle.sh` 或 `./Scripts/bundle.sh dev` | 构建 Debug 离线预览包至 `dist/Bistre Dev.app`（`dev.bistre.invoke.dev`），可与正式版并行运行。 |
| 发版候选 | `./Scripts/bundle.sh release` | 构建 Release 正式候选包至 `dist/Bistre.app`（`dev.bistre.invoke`，含 Sparkle 更新源），仅输出构建产物。 |
| 正式发布 | 主分支 CI 通过后推送经授权的 `vX.Y.Z` 标签 | 仅归档并签名正式包；发布前校验标签、双版本号一致性与 Sparkle 签名。 |
| 本机升级 | 经用户确认后优先通过 Sparkle 更新，或退出后手动替换 | 升级前应确认队列空闲且画布已保存（队列状态未知时应保留当前会话）；替换后核对安装路径、版本号、菜单栏图标、全局热键与后端归属。 |

- **离线预览边界**：应使用 `open "$PWD/dist/Bistre Dev.app"` 按绝对路径启动。`Debug` 入口独立保存窗口布局与引导页语言，设置表单为临时预览，日志保存在内存，WebKit 使用非持久化存储，保持与正式后端、状态栏、全局热键及登录项完全隔离。`Release` 入口要求以正式 `.app` 身份启动。
- **构建资源预算**：脚本默认使用 2 个并发编译任务；InvokeAI 跑图期间建议指定 `BISTRE_BUILD_JOBS=1`，优先做定向增量编译，待空闲后再执行全量验证。
- **产物路径保护**：脚本固定写入 `dist/` 下的目标路径（若显式设置 `BISTRE_APP_DEST`，须与目标路径一致），先在同文件系统的临时目录完成打包与签名校验，再原子替换旧产物，并校验目标路径非符号链接、身份一致且未处于运行状态。
- **代码签名**：两种构建均嵌入 `WebUILocales` 与 `Sparkle.framework` 并逐层签名（Dev 移除 Sparkle 更新配置）。默认使用 ad-hoc 签名；需要跨版本保留 macOS 权限身份时，应使用钥匙串中已有的签名证书，例如 `BISTRE_SIGN_IDENTITY="Bistre Local Dev" ./Scripts/bundle.sh dev`。
- **集成验证**：正式候选包与 `/Applications/Bistre.app` 共用应用身份，涉及真实后端、登录项、全局热键与更新流程的验证应在隔离账户或当前正式会话安全退出后单独进行。发版汇报应同时注明线上版本、本机安装版本及未实测项。

<a id="menu-bar-attribution"></a>
### 应用启动与菜单栏归属

- **通过 Launch Services 启动**：所有 `.app` 包都应通过访达或 `/usr/bin/open` 按绝对路径启动，让 macOS 为其分配独立的责任进程（Responsible Process）与菜单栏归属。自动化脚本在交互前应先核对运行路径与 Bundle ID，按精确路径定位实例。直接执行 `Contents/MacOS/*` 会继承调用方宿主应用的 TCC 与控制中心归属（即使更换 `HOME` 也无法隔离）。
- **误归属现象说明**：若直接执行包内二进制，macOS 控制中心可能把 `dev.bistre.invoke` 写入宿主应用的 `trackedApplications` 菜单栏列表中；此后即使单独启动正式版，宿主应用的菜单栏开关仍会影响 Bistre 图标的显隐。
- **只读排查步骤**：正式版图标缺失时，应先核对运行路径、版本和进程号，再用以下只读命令检查控制中心的归属与屏蔽记录：

```sh
/usr/bin/log show --last 24h --style compact --predicate 'process == "ControlCenter" AND (category == "SystemItemMenuBarPreferences" OR category == "appStatusItems") AND eventMessage CONTAINS[c] "dev.bistre.invoke"'
```

- **日志判读与处置**：`clientRequestsVisibility: true` 表示应用已正常请求显示；结合 `Adding menu item` 与 `Moving host to blocked list` 可定位实际控制显隐的宿主应用。调整宿主开关前应明确告知其对两个应用的影响，`Unblocking host` 仅代表解除屏蔽而非清除关联；排查与恢复过程应保持正在运行的后端和画布不受干扰，优先采用针对性修复而非重置控制中心全局配置。

---

## 3. 版号与发版节奏（SemVer 护栏）

- **Patch (`X.Y.Z`)**：默认首选。Bug 修复、性能优化、文案统一、UI 细节打磨与小型体验增量一律升 `Z`。
- **Minor (`X.Y.0`)**：高门槛。仅在多项成体系的新能力组成完整里程碑批次后抬升 `Y`。
- **Major (`X.0.0`)**：不兼容的代际变更（最低 macOS 版本上调、破坏性配置重构等）。
- **双号一致**：`CFBundleShortVersionString` 与 `CFBundleVersion` 始终保持一致（同为 `X.Y.Z`），与 `vX.Y.Z` tag 一一对应。
- **攒批切版**：日常功能与修复验收完只合入 `main`（本地通过 `./Scripts/bundle.sh` 验证），不改版号、不打 Pre-release；仅在急修、攒批小优化或完整里程碑时切版发 Release。
- Minor 版本发布前按[周期性红队审计清单](../AUDIT.md)完成全面审计。已有审计覆盖同一候选版本时可复用结果。

---

## 4. 新增功能开发 Checklist

- [ ] **新增配置项**：先在 `ConfigStore` 声明键与带默认值的计算属性 → 再绑定到对应偏好页签 → 在 `AppCoordinator` 回调中响应热更新或标记需要重启。
- [ ] **新增系统级监听**：放入 `SystemEventMonitor`，通过回调暴露给 `AppCoordinator`，不要直接写在 `AppDelegate`。
- [ ] **新增页面注入脚本**：写入 `WebViewBridge` 并全程包裹 `try/catch`，使用防抖避免高频 DOM 回调。
- [ ] **新增本地 API 探测**：统一放在 `HealthMonitor` 中，必须设置显式超时（≤ 1.5s）并具备失败降级路径。
- [ ] **核心纯逻辑单测**：仅在 `Tests/BistreCoreTests` 中为无副作用的解析器、版本比较、环形缓冲、配置推导、YAML 改写、locale patcher 编写表驱动测试（总耗时 < 1 秒）；开发期用 `swift test --filter <SuiteName>` 定向验证。
- [ ] **发布前验证**：执行 `swift test`、`./Scripts/bundle.sh dev` 和 `./Scripts/bundle.sh release`，确认零警告编译、签名校验通过，并验证冷启动、隐藏/唤起、`⌃⌥I`、`⌘Q` 进程组彻底回收。
