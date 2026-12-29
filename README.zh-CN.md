# Bistre — InvokeAI 原生 macOS 桌面端

[English](README.md) | [简体中文](README.zh-CN.md)

> **Unofficial, lightweight native macOS desktop client for [InvokeAI](https://github.com/invoke-ai/InvokeAI).**
> Built with pure SwiftPM + AppKit + `WKWebView` (~440 KB native binary, zero Electron/Node overhead).

*Disclaimer: Bistre is an independent, community-made macOS wrapper created to solve personal workflow needs and shared openly. It is not affiliated with, endorsed by, or officially supported by InvokeAI. Please report desktop wrapper issues in this repository rather than the official InvokeAI channels.*

---

## 核心特性

- **原生单进程桌面体验**：主窗口、Dock 图标、`⌘Tab` 切换、主菜单栏、全屏与窗口尺寸记忆完全归属同一应用；关闭主窗口（`⌘W` / 红叉）仅隐藏不销毁画布状态，再点 Dock 图标 **0ms 恢复原现场**。
- **自适应主题顶栏**：自动监听 InvokeAI 前端主题切换（如 Mocha / Dark / Light），实时同步原生窗口底色与深浅外观，并持久化供下次冷启动加载页复用；默认启用紧凑无文字标题栏，释放更多纵向画布空间。
- **POSIX 进程组托管与安全退出**：
  - 使用独立进程组（`setpgid` / `killpg`）托管本地 `invokeai-web`，退出时优雅回收主进程及所有 Python/MPS 子进程。
  - **智能退出保护**：退出前探测 `/api/v1/queue/default/status`，仅在存在生图或排队任务时弹窗确认，空闲时直接秒退。
  - **外部进程边界**：若连接的是外部手动启动的 InvokeAI 实例，退出时会询问保留或一并停止，避免误杀调试进程。
- **诊断与终端工作流**：
  - **顶部菜单栏**：18×18pt 极简取景画框矢量符号 + 微光状态点 + 纯文字极简菜单。
  - **实时日志控制台（`⌘L`）**：有界环形内存缓冲（5,000 行）+ 10 MB 自动轮转落盘 + 级别高亮与关键字过滤。
  - **交互式终端入口（`⌘T`）**：默认支持 **Ghostty**（并兼容系统 Terminal / iTerm2 / Warp），一键进入 InvokeAI 目录并自动激活 `.venv`。
- **系统级细节**：
  - 全局快捷键 **`⌃⌥I` (`Control + Option + I`)** 一键呼出/隐藏主窗口（免辅助功能权限）。
  - 合盖休眠唤醒自检、启动前端口冲突诊断、原生 `NSOpenPanel` 上传与 `blob:` 画布图片导出。

---

## 环境要求

- macOS 14.0+（Apple Silicon / Intel）
- Swift 5.9+（Xcode Command Line Tools）
- 本地已安装并可运行的 InvokeAI（默认检测 `~/InvokeAI/.venv/bin/invokeai-web`，可在 `⌘,` 偏好设置中自由修改）

---

## 快速构建与安装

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
├── README.md                      # 项目说明
├── docs/
│   └── ARCHITECTURE.md            # 架构设计、模块边界与演进规范
├── Resources/
│   ├── Info.plist                 # macOS 应用元数据 (dev.bistre.app)
│   └── AppIcon.icns               # 原创浅底棉纸水墨高清图标
├── Scripts/
│   └── bundle.sh                  # 编译、打包与签名脚本
└── Sources/Bistre/
    ├── App/                       # 入口、系统代理与全局协调器
    ├── Core/                      # 进程托管、健康探针、日志缓冲、系统事件、配置
    ├── Web/                       # WKWebView 主窗口、JS 桥接、加载/诊断页
    └── UI/                        # 菜单栏、日志控制台、偏好设置、终端启动器
```

详细模块职责边界、状态机、JS Bridge 协议与跨版本兼容约定请参见 [docs/ARCHITECTURE.zh-CN.md](docs/ARCHITECTURE.zh-CN.md)（[English](docs/ARCHITECTURE.md)）。
