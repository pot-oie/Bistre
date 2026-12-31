# Bistre — InvokeAI 原生 macOS 桌面端

[简体中文](README.md) | [English](README.en.md)

> **非官方、轻量级原生 macOS 桌面客户端，专为 [InvokeAI](https://github.com/invoke-ai/InvokeAI) 打造。**
> 基于纯 SwiftPM + AppKit + `WKWebView` 构建（约 1.2 MB 原生二进制，零 Electron / Node 内存开销）。

*免责声明：Bistre 是面向个人工作流痛点独立构建并开源分享的社区 macOS 桌面端，与 InvokeAI 官方无隶属、背书或官方支持关系。桌面端相关问题请在本仓库反馈，而非 InvokeAI 官方渠道。*

<p align="center">
  <img src="docs/assets/preview-startup.png" alt="Bistre 首次引导与启动页" width="920" />
</p>
<p align="center">
  <img src="docs/assets/preview-panels.png" alt="Bistre 原生留白关于浮窗、更新浮窗与应用内 Toast" width="920" />
</p>

---

## 核心特性

- **资源使用**　设置和控制台按需创建。控制台不可见时取消日志订阅，后台按批过滤日志，菜单栏复用图标动画帧。生图期间的 Swap 检查与完整进程树采样分开执行。
- **原生单进程桌面体验**：主窗口、Dock 图标、`⌘Tab` 切换、主菜单栏、全屏、页面缩放记忆（`⌘+`/`⌘-`/`⌘0`）与窗口尺寸/全屏状态记忆完全归属同一应用；关闭主窗口（`⌘W` / 红叉）仅隐藏不销毁画布状态，再点 Dock 图标可返回画布。
- **自适应主题顶栏与无闪烁双层启动**：自动监听 InvokeAI 前端主题切换（如 Mocha / Dark / Light），实时同步原生窗口底色与深浅外观；启动页作为独立顶层遮罩运行，探测 React 工作台真实挂载并经双帧 `requestAnimationFrame` 绘制就绪后再柔和交叉淡出。
- **POSIX 进程组托管、智能防休眠与安全退出**：
  - 在 `posix_spawn` 时创建独立进程组，停服时等待整组退出。设置里的新目录、端口会在下次启动生效。
  - **生图期间自动防休眠**：队列忙碌时自动持有 `IOPMAssertion` 阻止 Mac 休眠，队列空闲后立刻释放。
  - **智能退出保护**　停止、重启、升级和启用保护时的退出都会重新查询队列。任务繁忙或状态未知时默认取消。多用户模式可从工作台接收队列计数，不传递登录凭据。
  - **外部服务**　退出默认保留外部实例。只有在明确确认并复核监听进程身份后才能请求停服。
- **诊断、资源监控与终端工作流**：
  - **快捷操作**　从菜单栏显示主窗口、打开日志与控制台或启停服务。服务运行时可直接重启。交互终端位于「工具与更新」中。右键点击 Dock 图标可使用 macOS 标准菜单。
  - **菜单栏与性能提示**　打开菜单查看生图步数、进程内存、采样峰值、最近加载的模型和 Swap 用量。悬停模型摘要可查看总大小和加载时上报的设备占用。性能提示优先显示，关闭后再显示更新提示。
  - **内置 InvokeAI 安装/升级器、双镜像与模型下载代理**：
    - **首次引导一键安装**：首次启动未检测到 InvokeAI 时，引导页支持直接选择 PyPI / HF 镜像并一键从零创建标准 Python 3.12 `.venv` 安装 InvokeAI（优先 `uv`，回退 `pip`），也支持关联已有目录，零目录锁定。
    - **自动静默检查更新、应用内 Toast 与 Sparkle 2 自更新**：启动后延迟静默检测 Bistre 与 InvokeAI 新版本（每 24 小时节流、带 `Timer.tolerance` 合并唤醒、支持开关与忽略版本）；发现新版本时在主窗口角落浮现可一键关闭的应用内 Toast 并在菜单栏挂载入口，点击展开居中留白原生更新浮窗；Bistre 自身集成 **Sparkle 2**（支持 EdDSA 签名校验、应用内自动下载替换与重启，未配置公钥时自动回退 GitHub Releases）。
    - **免限流版本检测**：优先通过所选 PyPI 镜像（PEP 503 Simple API）或官方 PyPI JSON API（含 GitHub 网页重定向兜底）查询最新正式版，彻底绕开共享代理节点下 GitHub API 60 次/小时匿名限流问题。
    - **一键升级**　确认停服后，按数据库目录配置生成包含已提交 WAL 数据的 SQLite 快照并校验。已有库备份失败时中止。用 `uv` 或 `pip` 安装选定版本，核对实际版本后重启。安装页可打开日志或取消。
    - **进度和恢复**　安装页展示阶段与耗时。正常停止、暂停和失败提供不同的下一步操作。端口冲突可直接打开连接设置，错误详情可展开复制。
    - **PyPI / Hugging Face 镜像与模型下载代理（互补分工）**：在引导页或偏好设置（`⌘,`）中一键切换官方源、清华 TUNA、阿里云、中科大 USTC、HF-Mirror 或自定义地址，自动注入 `PIP_INDEX_URL` / `UV_INDEX_URL` / `HF_ENDPOINT`（HF 镜像加速 Hugging Face 下载且不消耗代理流量）；偏好设置还提供可选的**模型下载代理**（支持一键读取 macOS 系统代理），通过 `INVOKEAI_DOWNLOAD_PROXY` 环境变量无侵入注入，覆盖 Civitai / 直链等非镜像来源（留空即直连，不修改 `invokeai.yaml`）。
  - **偏好设置**　「连接与目录」集中管理服务连接、模型和出图路径，「生成与内存」管理内存和启动选项。「工具与更新」中的「打开输出目录」使用当前会话的输出路径。切换根目录重新加载配置，文件冲突会阻止保存。仅写入编辑过的字段，清空文本或恢复默认值才会移除对应项。
  - **增强简体中文界面**　在「偏好设置 → 高级」安装以 [InvokeAI 7.0.1 中文包](https://github.com/invoke-ai/InvokeAI/blob/v7.0.1/invokeai/frontend/webv2/public/locales/zh-CN.json) 为基础的 AI 补译，未经人工校对。恢复时核验分构建备份。对于完全匹配的旧版 7.0.1 补丁，可按官方发行包还原。手动改动或版本不符时停止覆盖。
  - **独立浮窗日志控制台（`⌘L`）**：非激活浮窗（`NSPanel`，不抢主窗口焦点，记忆上次位置与尺寸）、有界环形内存缓冲（最多 5,000 行且不超过 2 MiB，单行上限 16 KiB）+ 10 MB 自动轮转落盘至 `~/Library/Logs/Bistre/`（不污染 InvokeAI 目录）+ 级别高亮 + 关键字过滤 + 实时内存占用 + 一键**复制诊断报告**（省略原始日志、私有路径和参数值）。
  - **交互式终端入口（`⌘T`）**：默认支持 **Ghostty**（并兼容系统 Terminal / iTerm2 / Warp），一键进入 InvokeAI 目录并自动激活 `.venv` 与已配置的镜像环境变量。
- **系统级细节**：
  - 内置中英文双语界面，支持偏好设置内即时热切换。
  - 全局快捷键 **`⌃⌥I` (`Control + Option + I`)** 一键呼出/隐藏主窗口（免辅助功能权限）。
  - 合盖休眠唤醒自检、启动前端口冲突溯源（`lsof` 识别占用进程名与 PID）、原生 `NSOpenPanel` 上传与 `blob:` 画布图片导出（分别记忆上次上传与导出目录）。

---

## 环境要求

- macOS 14.0+（Apple Silicon / Intel）
- Swift 5.9+（Xcode Command Line Tools）
- 本地已有 InvokeAI 环境，或首次启动时通过引导页一键新建安装（推荐本机安装 `uv` 以获得最快速度）

---

## 下载与安装

### 方式一：直接下载（推荐）

前往 [GitHub Releases](https://github.com/pot-oie/Bistre/releases/latest) 下载 `Bistre-macOS-arm64.zip`，解压后将 `Bistre.app` 拖入 `/Applications` 即可。

> **首次打开提示**：由于开源个人分发暂未经过 Apple 公证，如 macOS 提示“无法验证开发者”，在 `/Applications/Bistre.app` 上右键选择「打开」，或在终端执行一次 `xattr -cr /Applications/Bistre.app` 即可。后续版本支持应用内 Sparkle 自动更新。

### 方式二：从源码构建

```bash
./Scripts/bundle.sh
```

脚本会编译 Release 二进制并组装签名安装至 `/Applications/Bistre.app`。如需使用钥匙串中的本地自签名证书保持跨版本权限一致：

```bash
BISTRE_SIGN_IDENTITY="Bistre Local Dev" ./Scripts/bundle.sh
```

---

## 常用快捷键

| 快捷键 | 功能 |
| :--- | :--- |
| `⌃⌥I` | 全局呼出 / 隐藏 Bistre 主窗口（任意应用下可用） |
| `⌘1` | 显示并前置主窗口 |
| `⌘L` | 打开日志与控制台 |
| `⌘T` | 打开已激活 `.venv` 的交互式终端（默认 Ghostty） |
| `⌘,` | 打开偏好设置 |
| `⌘W` | 隐藏当前窗口（后端与画布保持常驻） |
| `⌘Q` | 退出 Bistre 并优雅停止托管的后端进程 |
| `⌘R` / `⌘⇧R` | 刷新 / 强制刷新工作台 |
| `⌘+` / `⌘-` / `⌘0` | 放大 / 缩小 / 恢复默认页面缩放 |

---

## 目录结构

```text
Bistre/
├── Package.swift                  # SwiftPM 工程定义
├── LICENSE                        # MIT License
├── README.md                      # 项目说明（默认中文）
├── README.en.md                   # English README
├── docs/
│   ├── ARCHITECTURE.zh-CN.md      # 架构顶层概览（中文）
│   ├── ARCHITECTURE.md            # Architecture overview (EN)
│   ├── architecture/              # 专题文档：模块职责、契约规范、构建发版策略
│   └── DESIGN.md                  # Sparkle / macOS 原生留白视觉与交互设计规范
├── Resources/
│   ├── Info.plist                 # macOS 应用元数据 (dev.bistre.app)
│   ├── AppIcon.icns               # 原创浅底棉纸水墨高清图标
│   └── WebUILocales/zh-CN/        # 可选增强简体中文 WebUI 静态译文（基准 7.0.1）
├── Scripts/
│   └── bundle.sh                  # 编译、打包与签名脚本
├── Sources/
│   ├── BistreCore/                # 零 AppKit 依赖核心库：进程托管、更新器与策略、SemVer、健康探针、电源/内存/网络诊断、日志缓冲、双语、配置
│   └── Bistre/
│       ├── App/                   # 入口、AppDelegate、AppCoordinator、安装/更新交互流、自动更新调度、Sparkle 2 桥接、系统休眠与全局热键监听
│       ├── Web/                   # WKWebView 主窗口、双层启动遮罩、JS 桥接、启动/引导/诊断页模板
│       └── UI/                    # 菜单栏、主菜单构建、非激活日志/偏好/更新/关于浮窗、应用内更新 Toast、终端启动器
└── Tests/
    └── BistreCoreTests/           # 轻量表驱动核心逻辑单元测试（< 1s，零网络/零 UI Mock）
```

详细模块职责边界、状态机、JS Bridge 协议与跨版本兼容约定请参见 [docs/ARCHITECTURE.zh-CN.md](docs/ARCHITECTURE.zh-CN.md)（[English](docs/ARCHITECTURE.md)）。
