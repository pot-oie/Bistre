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
- 默认构建脚本 `Scripts/bundle.sh` 使用 ad-hoc 签名（`codesign --sign -`）。
- 打包时自动将 `Resources/WebUILocales/`（若存在）与 `Sparkle.framework` 拷贝进 `.app` 并逐层签名校验。
- 如需跨版本保留 macOS 权限身份（如登录项授权），可在「钥匙串访问」创建本地代码签名证书并通过 `BISTRE_SIGN_IDENTITY="Bistre Local Dev" ./Scripts/bundle.sh` 签名。
- CI/CD（`.github/workflows/release.yml`）仅在推送 `v*` tag 时构建归档、用 `SPARKLE_ED_PRIVATE_KEY` 签发 `appcast.xml` 并发布 GitHub Release。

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
- [ ] **发布前验证**：执行 `swift test` 与 `./Scripts/bundle.sh` 确认零警告编译、签名校验通过，并验证冷启动、隐藏/唤起、`⌃⌥I`、`⌘Q` 进程组彻底回收。
