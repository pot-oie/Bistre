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

- **性能优先、不与生图抢资源**：后台健康探针按空闲/生图状态自适应退避、内存与局域网采样仅在菜单或控制台可见时在后台队列按需执行（`proc_listchildpids` 精准子树统计）、隐藏控制台自动暂停富文本排版并严格限制视图内存上限、菜单栏呼吸动画预缓存帧，确保长时间运行 CPU 与内存占用极低。
- **原生单进程桌面体验**：主窗口、Dock 图标、`⌘Tab` 切换、主菜单栏、全屏、页面缩放记忆（`⌘+`/`⌘-`/`⌘0`）与窗口尺寸/全屏状态记忆完全归属同一应用；关闭主窗口（`⌘W` / 红叉）仅隐藏不销毁画布状态，再点 Dock 图标 **0ms 恢复原现场**。
- **自适应主题顶栏与无闪烁双层启动**：自动监听 InvokeAI 前端主题切换（如 Mocha / Dark / Light），实时同步原生窗口底色与深浅外观；启动页作为独立顶层遮罩运行，探测 React 工作台真实挂载并经双帧 `requestAnimationFrame` 绘制就绪后再柔和交叉淡出。
- **POSIX 进程组托管、智能防休眠与安全退出**：
  - 使用独立进程组（`setpgid` / `killpg`）托管本地 `invokeai-web`，退出时优雅回收主进程及所有 Python/MPS 子进程。
  - **生图期间自动防休眠**：队列忙碌时自动持有 `IOPMAssertion` 阻止 Mac 休眠，队列空闲后立刻释放。
  - **智能退出保护**：退出前探测 `/api/v1/queue/default/status`，仅在存在生图或排队任务时弹窗确认，空闲时直接秒退。
  - **外部进程边界**：若连接的是外部手动启动的 InvokeAI 实例，退出时会询问保留或一并停止，避免误杀调试进程。
- **诊断、资源监控与终端工作流**：
  - **顶部菜单栏、6 态信号点与主动性能预警**：18×18pt 极简水墨禅圆矢量图标 + 6 态状态点；生图时状态行直接展示实时步数与单步耗时（如 `12/20 (3.3s/it)`）；内置原生**内存分段进度条视图**（基于 `ri_phys_footprint` 精确统计 CPU + Metal/MPS 统一内存、峰值、系统内存压力、**常驻模型占用摘要**以及 **Swap ≥ 4 GB 显式警告**）；当日志检测到显存预算不足（`VRAM budget short`）、PyTorch MPS 注意力溢出或生图期高 Swap 时，在主窗口右下角浮现可关闭毛玻璃预警 Toast（一键直达「引擎配置」或「实时日志」），零网络轮询开销。一键**复制最新出图**与**局域网地址**，低频入口折叠于「工具与更新」二级菜单。
  - **内置 InvokeAI 安装/升级器、双镜像与模型下载代理**：
    - **首次引导一键安装**：首次启动未检测到 InvokeAI 时，引导页支持直接选择 PyPI / HF 镜像并一键从零创建标准 Python 3.12 `.venv` 安装 InvokeAI（优先 `uv`，回退 `pip`），也支持关联已有目录，零目录锁定。
    - **自动静默检查更新、应用内 Toast 与 Sparkle 2 自更新**：启动后延迟静默检测 Bistre 与 InvokeAI 新版本（每 24 小时节流、带 `Timer.tolerance` 合并唤醒、支持开关与忽略版本）；发现新版本时在主窗口角落浮现可一键关闭的应用内 Toast 并在菜单栏挂载入口，点击展开居中留白原生更新浮窗；Bistre 自身集成 **Sparkle 2**（支持 EdDSA 签名校验、应用内自动下载替换与重启，未配置公钥时自动回退 GitHub Releases）。
    - **免限流版本检测**：优先通过所选 PyPI 镜像（PEP 503 Simple API）或官方 PyPI JSON API（含 GitHub 网页重定向兜底）查询最新正式版，彻底绕开共享代理节点下 GitHub API 60 次/小时匿名限流问题。
    - **安全一键升级**：升级前确认队列空闲、自动停服并备份 `databases/invokeai.db`，优先通过 `uv`（或回退 `pip`）在实时日志控制台透明执行升级，完成后自动重启后端。
    - **PyPI / Hugging Face 镜像与模型下载代理（互补分工）**：在引导页或偏好设置（`⌘,`）中一键切换官方源、清华 TUNA、阿里云、中科大 USTC、HF-Mirror 或自定义地址，自动注入 `PIP_INDEX_URL` / `UV_INDEX_URL` / `HF_ENDPOINT`（HF 镜像加速 Hugging Face 下载且不消耗代理流量）；偏好设置还提供可选的**模型下载代理**（支持一键读取 macOS 系统代理），通过 `INVOKEAI_DOWNLOAD_PROXY` 环境变量无侵入注入，覆盖 Civitai / 直链等非镜像来源（留空即直连，不修改 `invokeai.yaml`）。
  - **现代 SwiftUI 分组卡片偏好设置与 `invokeai.yaml` 可视化配置**：4 页签（通用 / 引擎与网络 / 引擎配置 / 高级）原生分组卡片界面；零第三方依赖的注释无损行级编辑器管理 `invokeai.yaml` 中 12 个 Apple Silicon 高频项（保留注释与未纳管字段、跳过 `host`/`port`，除 `multiuser` 外恢复默认值自动删除对应行），保存需重启的配置项时温和确认重启（生图队列繁忙时优先保护任务）；首次启动提供双卡片使用模式引导并与局域网访问做安全联动。
  - **可选内置增强简体中文界面补丁**：打包基于 InvokeAI 7.0.1 的 AI 生成 `zh-CN` 译文资源（未经人工校对），在「偏好设置 → 高级」提供一键应用与恢复官方原版；动态定位前端 `dist` 并正则解锁门禁、首次应用前自动备份原文件，完成后无需重启后端，支持一键清理缓存强制刷新前端页面。
  - **独立浮窗日志控制台（`⌘L`）**：非激活浮窗（`NSPanel`，不抢主窗口焦点，记忆上次位置与尺寸）、有界环形内存缓冲（5,000 行）+ 10 MB 自动轮转落盘至 `~/Library/Logs/Bistre/`（不污染 InvokeAI 目录）+ 级别高亮 + 关键字过滤 + 实时内存占用 + 一键**复制诊断报告**。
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
| `⌘L` | 打开实时日志与控制台 |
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
│       └── UI/                    # 菜单栏、主菜单/Dock 菜单构建、非激活日志/偏好/更新/关于浮窗、应用内更新 Toast、终端启动器、出图剪贴板
└── Tests/
    └── BistreCoreTests/           # 轻量表驱动核心逻辑单元测试（< 1s，零网络/零 UI Mock）
```

详细模块职责边界、状态机、JS Bridge 协议与跨版本兼容约定请参见 [docs/ARCHITECTURE.zh-CN.md](docs/ARCHITECTURE.zh-CN.md)（[English](docs/ARCHITECTURE.md)）。
