# Bistre 视觉与交互设计规范（Design System）

> **定位基准**：**Sparkle / macOS 原生留白风格（Native macOS Whitespace & Restraint）**
> 以首次引导页（`OnboardingPageHTML`）与启动/安装进度页（`LoadingPageHTML`）为视觉锚点，所有原生窗口、浮窗与内联页面共享同一套克制、通透、低噪点的美学语言。

---

## 1. 核心审美原则

1. **大量留白，克制聚焦**：单视图只承载一个核心焦点（图标 → 标题/版本 → 少量关键信息 → 1–2 个主次动作），避免把面板塞满卡片、嵌套边框与装饰线。
2. **原生优先，拒绝网页塑料感**：优先使用 macOS 原生控件、`NSVisualEffectView`（`.hudWindow` / `.behindWindow`）、系统字体（SF Pro / 等宽数字）与系统语义色（`labelColor`、`secondaryLabelColor`、`tertiaryLabelColor`），自然跟随深浅模式与用户主题。
3. **单一品牌强调色**：全应用仅保留 **Bistre 焦糖棕** 作为主视觉印记，其余交互严格保持中性灰阶与系统语义色，绝不堆砌五颜六色的渐变或霓虹光晕。
4. **静默克制，零打扰**：不弹跳 Dock 图标、不在菜单项中混入 emoji 或花哨图标、辅助窗口采用 `.nonactivatingPanel` 不抢占画布焦点。

---

## 2. 色彩系统（Color Tokens）

| 角色 | 深色模式 (Dark) | 浅色模式 (Light) | 用途 |
| :--- | :--- | :--- | :--- |
| **品牌主色 (Bistre Ink)** | `#b56d3d`（Hover `#c17746`） | `#b56d3d`（Hover `#c17746`） | 进度条高光渐变（`#9e5e3b` → `#c6834d`）、后台完成状态点 |
| **深墨按钮底色** | `#9e5e3b` | `#9e5e3b` | 小字号主按钮使用同色系深墨，悬停 `#98562d`，文字 `#faf8f4` |
| **画布底色** | 跟随 `savedThemeHex`（默认 `#1e1e2e`） | 跟随 `savedThemeHex` | 主窗口、启动页、引导页与安装页底色（原生浮窗使用系统 `windowBackgroundColor` / 毛玻璃） |
| **主文字** | `#eceef5` / `NSColor.labelColor` | `#1c1e26` / `NSColor.labelColor` | 标题、核心数值、主要选项 |
| **次文字** | `#9aa0b2` / `NSColor.secondaryLabelColor` | `#5a6070` / `NSColor.secondaryLabelColor` | 副标题、标签、状态说明 |
| **弱文字** | `rgba(176,182,200,0.54)` / `NSColor.tertiaryLabelColor` | `rgba(70,76,92,0.58)` / `NSColor.tertiaryLabelColor` | 版本号、路径提示、次要辅助链接 |
| **细分割线** | `rgba(255,255,255,0.08)` / `NSColor.separatorColor` | `rgba(0,0,0,0.08)` / `NSColor.separatorColor` | 1px 轻分割，仅用于必要分区 |
| **轻量控件底** | `rgba(255,255,255,0.065)` | `rgba(0,0,0,0.05)` | 无边框圆角下拉框、次按钮、版本胶囊 |

**状态信号点（仅用于 18×18pt 菜单栏图标与控制台状态点）**：
- 已停止：42% 不透明度线框无点
- 启停中：`systemOrange`（慢速呼吸）
- 队列未知使用常亮琥珀色及文字说明。
- 运行空闲：`systemGreen`（常亮）
- 生图中：`#38bdf8`（天蓝慢速呼吸）
- 后台完成待查看：`#c7824d`（Bistre 焦糖金常亮）
- 异常 / 端口冲突：`systemRed`（常亮）

---

## 3. 排版与留白节奏（Typography & Spacing）

- **字体**：正文与标题统一使用系统 SF Pro（`-apple-system` / `NSFont.systemFont`）；版本号、端口号、内存数值、日志与路径统一使用等宽字体（`ui-monospace` / `NSFont.monospacedSystemFont` 或 `monospacedDigitSystemFont`）。
- **字号阶梯**：
  - 品牌标题：`19–21pt` Semibold，紧字距（`-0.015em`）
  - 副标题 / 说明：`12.5–13pt` Regular
  - 辅助信息 / 表单标签：`11.5–12pt` Regular
  - 版本胶囊 / 脚注：`11pt` Medium / Regular
- **留白规范**：
  - 居中壳体宽度：`340–420pt`（如引导页 `400px`、关于窗口 `340pt`）
  - 图标尺寸：启动页 `88pt`，引导页与关于窗口 `72pt`
  - 内边距：窗口外边距 `24–28pt`，区块间距 `16–22pt`，紧凑行距 `8–10pt`
  - 按钮与下拉圆角：`7–8pt`；胶囊徽标：`999px`（全圆角）

---

## 4. 材质、微动效与窗口形态

- **棉纸纹理**：内联 HTML 页面可叠加极低不透明度（`0.022–0.032`）的内联 SVG 噪声纹理，呼应 Bistre 浅底棉纸水墨图标，零外部图片请求。
- **克制动效**：仅在状态切换与遮罩淡出使用 `150–200ms ease-out` 过渡；呼吸动画保持 `~1.5–3s` 慢节奏并使用预缓存帧或 CSS 动画，杜绝高频主线程重绘。
- **辅助窗口规范**：关于窗口、偏好设置、实时日志均继承 `NonactivatingPanel`（隐藏标题栏文字或使用通透标题栏、点击关闭仅 `orderOut`），从菜单栏呼出时绝不把后台主窗口拉到前台。

---

## 5. 反模式清单（严禁出现）

- 禁止使用默认纯文本 `NSAlert` 承载品牌级界面（如「关于 Bistre」）。
- 禁止在菜单栏、主菜单、按钮文案中混入 emoji。
- 禁止为了装饰堆砌多层嵌套卡片、粗描边（`> 1px`）或高饱和重阴影。
- 禁止硬编码纯白/纯黑背景导致浅色或深色主题下文字失焦或闪烁。
