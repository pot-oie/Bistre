# Bistre — InvokeAI 原生 macOS 桌面端

[English](README.md) | **简体中文**

> **非官方、轻量级原生 macOS 桌面客户端，专为 [InvokeAI](https://github.com/invoke-ai/InvokeAI) 打造。**
> 基于 SwiftPM、AppKit 与 `WKWebView` 构建（约 1.2 MB 原生二进制，零 Electron / Node 内存开销）。

*免责声明：Bistre 是面向个人工作流独立构建并开源分享的社区 macOS 桌面端，与 InvokeAI 官方无隶属、背书或官方支持关系。桌面端相关问题请在本仓库反馈，而非 InvokeAI 官方渠道。*

<p align="center">
  <img src="docs/assets/preview-startup.png" alt="Bistre 首次引导与启动页" width="920" />
</p>
<p align="center">
  <img src="docs/assets/preview-panels.png" alt="Bistre 原生关于浮窗、更新浮窗与应用内 Toast" width="920" />
</p>

---

## 核心特性

- **原生 macOS 桌面体验**：拥有独立 Dock 图标、`⌘Tab` 切换、标准菜单栏和全屏模式，自动记住窗口位置与页面缩放；关闭窗口（`⌘W`）仅隐藏，不中断画布状态。
- **丝滑启动与主题跟随**：启动页会在 InvokeAI 真正就绪后柔和淡出，窗口顶栏也会自动跟随深浅色主题切换。
- **省心托管与安全退出**：自动启停本地服务，生图期间防止 Mac 休眠，队列忙碌时退出会先提醒确认；外部启动的服务默认不会被误关。
- **内置安装、更新与镜像**：支持关联已有目录或首次引导一键新建环境，升级前自动备份数据库；内置 PyPI / Hugging Face 镜像与可选下载代理，应用本身支持 Sparkle 自动更新。
- **轻量监控与排障**：菜单栏可查看生图进度、内存占用、最近加载的模型和 Swap 情况；需要排查问题时可随时打开日志浮窗（`⌘L`）或一键复制脱敏诊断报告。
- **顺手的工作流细节**：内置中英文界面、全局快捷键 `⌃⌥I` 随时呼出/隐藏窗口、一键打开已激活 `.venv` 的终端（默认 Ghostty）、端口冲突提示、原生上传/导出面板，以及可选的增强简体中文界面。

---

## 环境要求

- macOS 14.0 或更高版本（Apple Silicon / Intel）
- 本地已有 InvokeAI 环境，或首次启动时通过引导页一键新建（推荐安装 `uv` 以获得更快的安装速度）
- Swift 5.9+（仅从源码构建时需要）

---

## 下载与安装

### 方式一：直接下载（推荐）

前往 [GitHub Releases](https://github.com/pot-oie/Bistre/releases/latest) 下载 `Bistre-macOS-arm64.zip`，解压后将 `Bistre.app` 拖入 `/Applications` 即可。

**从 1.4.3 或更早版本升级时**，请先退出 Bistre，再按上面的步骤手动安装。macOS 会将 1.4.4 识别为独立应用，请在引导页重新关联已有的 InvokeAI 目录，并检查偏好设置。

> **首次打开提示**：由于开源个人分发暂未经过 Apple 公证，如 macOS 提示“无法验证开发者”，在 `/Applications/Bistre.app` 上右键选择「打开」，或在终端执行一次 `xattr -cr /Applications/Bistre.app`。后续版本可通过应用内 Sparkle 自动更新。

### 方式二：从源码构建

```bash
# 离线界面预览包（可边跑图边开发）
./Scripts/bundle.sh
open "$PWD/dist/Bistre Dev.app"

# 正式候选包（仅输出到 dist/Bistre.app，不覆盖已安装版本）
./Scripts/bundle.sh release
```

离线预览快捷键、构建选项与发版规范详见 [docs/architecture/build-and-compat.md](docs/architecture/build-and-compat.md)。

---

## 常用快捷键

| 快捷键 | 功能 |
| :--- | :--- |
| `⌃⌥I` | 全局呼出 / 隐藏 Bistre 主窗口（任意应用下可用） |
| `⌘1` | 显示并前置主窗口 |
| `⌘L` | 打开日志与控制台 |
| `⌘T` | 打开已激活 `.venv` 的终端（默认 Ghostty） |
| `⌘,` | 打开偏好设置 |
| `⌘W` | 隐藏窗口（后端与画布保持运行） |
| `⌘Q` | 退出 Bistre 并停止托管的后端进程 |
| `⌘R` / `⌘⇧R` | 刷新 / 强制刷新工作台 |
| `⌘+` / `⌘-` / `⌘0` | 放大 / 缩小 / 恢复默认页面缩放 |

---

## 文档导航

想了解内部实现、模块职责或参与开发，可以查看以下文档：

- [架构设计概览](docs/ARCHITECTURE.md) — 设计原则、分层结构与状态机
- [模块职责说明](docs/architecture/modules.md) — `Sources/` 下各模块的分工
- [契约与兼容规范](docs/architecture/contracts.md) — 桥接、配置、备份与升级规则
- [构建与发版说明](docs/architecture/build-and-compat.md) — 打包方式、离线调试与发版策略
- [视觉设计规范](docs/DESIGN.md) — 原生 macOS 留白风格指南
