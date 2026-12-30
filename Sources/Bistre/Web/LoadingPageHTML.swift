import Cocoa
import Foundation

enum LoadingPageHTML {
    private static let cachedAppIconDataURI: String = {
        guard let icon = NSApp.applicationIconImage else { return "" }
        let size = NSSize(width: 176, height: 176)
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 176,
            pixelsHigh: 176,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return "" }
        bitmap.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        icon.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return "" }
        return "data:image/png;base64," + png.base64EncodedString()
    }()

    private static var appIconTag: String {
        guard !cachedAppIconDataURI.isEmpty else { return "" }
        return """
        <div class="icon-wrap">
            <div class="icon-glow"></div>
            <img class="app-icon" src="\(cachedAppIconDataURI)" alt="Bistre" />
        </div>
        """
    }

    private static func randomTip() -> String {
        let tips: [(String, String)] = [
            ("按 ⌃⌥I 可在任意应用下快速呼出或隐藏 Bistre", "Press ⌃⌥I anytime to toggle Bistre from any app"),
            ("按 ⌘W 隐藏窗口后画布与后端保持常驻，点程序坞图标 0 延迟恢复", "Closing with ⌘W hides the window while keeping your canvas alive"),
            ("按 ⌘T 一键在终端中打开已激活 .venv 的 InvokeAI 环境", "Press ⌘T to open an interactive terminal with .venv activated"),
            ("按 ⌘+ / ⌘- 调整界面缩放，Bistre 会自动记住你的偏好", "Zoom with ⌘+ / ⌘- — Bistre remembers your zoom level"),
            ("后台生图完成时，程序坞角标与菜单栏焦糖信号点会静默提醒", "Background renders notify silently via the Dock badge & caramel menu dot"),
            ("按 ⌘L 可随时打开实时日志与诊断控制台", "Press ⌘L anytime to inspect live backend logs")
        ]
        let chosen = tips.randomElement() ?? tips[0]
        return L10n.t(chosen.0, chosen.1)
    }

    static func startingHTML(stageText: String = L10n.t("正在唤醒本地引擎…", "Waking up local engine…")) -> String {
        let escapedStage = escapeHTML(stageText)
        let bg = ConfigStore.shared.savedThemeHex
        let isDark = ConfigStore.shared.savedThemeIsDark
        let fg = isDark ? "#eceef5" : "#1c1e26"
        let subFg = isDark ? "#9aa0b2" : "#5a6070"
        let logFg = isDark ? "rgba(180, 186, 204, 0.48)" : "rgba(60, 66, 82, 0.52)"
        let trackBg = isDark ? "rgba(255, 255, 255, 0.08)" : "rgba(0, 0, 0, 0.08)"
        let tipFg = isDark ? "rgba(165, 172, 192, 0.58)" : "rgba(80, 86, 102, 0.65)"
        let tipText = escapeHTML(randomTip())
        let langAttr = L10n.isChinese ? "zh-CN" : "en"

        // Subtle inline SVG cotton-paper grain (zero external assets)
        let grainURI = "data:image/svg+xml,%3Csvg viewBox='0 0 200 200' xmlns='http://www.w3.org/2000/svg'%3E%3Cfilter id='n'%3E%3CfeTurbulence type='fractalNoise' baseFrequency='0.85' numOctaves='3' stitchTiles='stitch'/%3E%3C/filter%3E%3Crect width='100%25' height='100%25' filter='url(%23n)' opacity='1'/%3E%3C/svg%3E"

        return """
        <!DOCTYPE html>
        <html lang="\(langAttr)">
        <head>
        <meta charset="utf-8">
        <style>
            :root { color-scheme: \(isDark ? "dark" : "light"); }
            * { box-sizing: border-box; margin: 0; padding: 0; }
            body {
                background: \(bg);
                color: \(fg);
                font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
                height: 100vh;
                overflow: hidden;
                display: flex;
                align-items: center;
                justify-content: center;
                user-select: none;
                position: relative;
            }
            .paper-grain {
                position: fixed;
                inset: 0;
                background-image: url("\(grainURI)");
                opacity: \(isDark ? "0.028" : "0.032");
                pointer-events: none;
                mix-blend-mode: overlay;
            }
            .shell {
                width: 100%;
                max-width: 480px;
                padding: 36px 32px;
                text-align: center;
                transition: opacity 0.18s ease-out, transform 0.18s ease-out;
                position: relative;
                z-index: 1;
            }
            .shell.fade-out {
                opacity: 0;
                transform: scale(0.985);
            }
            .icon-wrap {
                position: relative;
                width: 88px;
                height: 88px;
                margin: 0 auto 22px;
                display: flex;
                align-items: center;
                justify-content: center;
            }
            .icon-glow {
                position: absolute;
                inset: -14px;
                border-radius: 50%;
                background: radial-gradient(circle, rgba(198, 131, 77, 0.24) 0%, rgba(198, 131, 77, 0) 68%);
                animation: breathe 3.4s ease-in-out infinite;
                pointer-events: none;
            }
            .app-icon {
                position: relative;
                width: 88px;
                height: 88px;
                display: block;
                object-fit: contain;
            }
            .brand {
                font-size: 19px;
                font-weight: 600;
                letter-spacing: -0.015em;
                margin-bottom: 6px;
            }
            .stage {
                font-size: 13px;
                color: \(subFg);
                margin-bottom: 20px;
                min-height: 19px;
                transition: opacity 0.2s ease;
            }
            .ink-track {
                width: 240px;
                height: 2px;
                margin: 0 auto 14px;
                background: \(trackBg);
                border-radius: 999px;
                overflow: hidden;
            }
            .ink-fill {
                height: 100%;
                width: 14%;
                border-radius: 999px;
                background: linear-gradient(90deg, #9e5e3b 0%, #c6834d 100%);
                transition: width 0.45s cubic-bezier(0.22, 1, 0.36, 1);
            }
            .log-line {
                font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
                font-size: 11px;
                color: \(logFg);
                height: 16px;
                line-height: 16px;
                max-width: 420px;
                margin: 0 auto;
                white-space: nowrap;
                overflow: hidden;
                text-overflow: ellipsis;
            }
            .tip {
                position: fixed;
                bottom: 26px;
                left: 0;
                right: 0;
                text-align: center;
                font-size: 11.5px;
                color: \(tipFg);
                padding: 0 24px;
                z-index: 1;
            }
            @keyframes breathe {
                0%, 100% { opacity: 0.55; transform: scale(0.96); }
                50% { opacity: 1.0; transform: scale(1.06); }
            }
        </style>
        </head>
        <body>
            <div class="paper-grain"></div>
            <div id="shell" class="shell">
                \(appIconTag)
                <div class="brand">Bistre</div>
                <div id="stage" class="stage">\(escapedStage)</div>
                <div class="ink-track"><div id="ink-fill" class="ink-fill"></div></div>
                <div id="log-line" class="log-line"></div>
            </div>
            <div class="tip">\(tipText)</div>
            <script>
                window.__bistreSetProgress = function(percent, stageText, rawLog) {
                    var fill = document.getElementById('ink-fill');
                    if (fill && typeof percent === 'number') {
                        fill.style.width = Math.max(8, Math.min(100, percent)) + '%';
                    }
                    var st = document.getElementById('stage');
                    if (st && stageText) {
                        st.textContent = stageText;
                    }
                    var lg = document.getElementById('log-line');
                    if (lg && typeof rawLog === 'string') {
                        lg.textContent = rawLog;
                    }
                };
                window.__bistreFadeOut = function() {
                    var fill = document.getElementById('ink-fill');
                    if (fill) fill.style.width = '100%';
                    var sh = document.getElementById('shell');
                    if (sh) sh.classList.add('fade-out');
                };
            </script>
        </body>
        </html>
        """
    }

    static func errorHTML(
        title: String,
        detail: String,
        showPreferencesButton: Bool = false,
        showResumeInstallButton: Bool = false
    ) -> String {
        let escapedTitle = escapeHTML(title)
        let escapedDetail = escapeHTML(detail)
        let bg = ConfigStore.shared.savedThemeHex
        let restartLabel = L10n.t("重启服务", "Restart Backend")
        let resumeLabel = L10n.t("继续安装", "Resume Install")
        let consoleLabel = L10n.t("查看日志", "View Logs")
        let prefsLabel = L10n.t("偏好设置", "Settings")
        let primaryBtn = showResumeInstallButton
            ? "<button class=\"primary\" onclick=\"window.webkit.messageHandlers.invokeNative.postMessage({action:'resumeInstall'})\">\(resumeLabel)</button>"
            : "<button class=\"primary\" onclick=\"window.webkit.messageHandlers.invokeNative.postMessage({action:'restart'})\">\(restartLabel)</button>"
        let prefsBtn = showPreferencesButton
            ? "<button onclick=\"window.webkit.messageHandlers.invokeNative.postMessage({action:'openPrefs'})\">\(prefsLabel)</button>"
            : ""
        let langAttr = L10n.isChinese ? "zh-CN" : "en"
        return """
        <!DOCTYPE html>
        <html lang="\(langAttr)">
        <head>
        <meta charset="utf-8">
        <style>
            :root { color-scheme: dark; }
            * { box-sizing: border-box; margin: 0; padding: 0; }
            body {
                background: \(bg);
                color: #e6e8ef;
                font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
                height: 100vh;
                display: flex;
                align-items: center;
                justify-content: center;
            }
            .card {
                max-width: 560px;
                padding: 32px 36px;
                background: rgba(28, 30, 36, 0.92);
                border: 1px solid rgba(255, 255, 255, 0.08);
                border-radius: 14px;
            }
            h1 { font-size: 18px; color: #ff6b6b; margin-bottom: 12px; }
            p { font-size: 13px; color: #b5bac9; line-height: 1.6; white-space: pre-wrap; margin-bottom: 20px; }
            .actions { display: flex; gap: 10px; flex-wrap: wrap; }
            button {
                appearance: none;
                border: 1px solid #353947;
                background: #262934;
                color: #f0f2f7;
                padding: 8px 14px;
                border-radius: 8px;
                font-size: 13px;
                cursor: pointer;
            }
            button.primary {
                background: #b97147;
                color: #faf8f4;
                border-color: #b97147;
                font-weight: 600;
            }
            button:hover { opacity: 0.9; }
        </style>
        </head>
        <body>
            <div class="card">
                <h1>\(escapedTitle)</h1>
                <p>\(escapedDetail)</p>
                <div class="actions">
                    \(primaryBtn)
                    \(prefsBtn)
                    <button onclick="window.webkit.messageHandlers.invokeNative.postMessage({action:'openConsole'})">\(consoleLabel)</button>
                </div>
            </div>
        </body>
        </html>
        """
    }

    /// Unified borderless macOS-native install / upgrade progress screen (Sparkle-inspired).
    static func installProgressHTML(
        title: String,
        targetPath: String,
        mirrorLabel: String,
        isResumingVenv: Bool = false
    ) -> String {
        let cfg = ConfigStore.shared
        let bg = cfg.savedThemeHex
        let isDark = cfg.savedThemeIsDark
        let fg = isDark ? "#eceef5" : "#1c1e26"
        let subFg = isDark ? "#9aa0b2" : "#5a6070"
        let mutedFg = isDark ? "rgba(176, 182, 200, 0.52)" : "rgba(70, 76, 92, 0.55)"
        let btnBg = isDark ? "rgba(255, 255, 255, 0.07)" : "rgba(0, 0, 0, 0.055)"
        let btnHoverBg = isDark ? "rgba(255, 255, 255, 0.11)" : "rgba(0, 0, 0, 0.09)"
        let trackBg = isDark ? "rgba(255, 255, 255, 0.09)" : "rgba(0, 0, 0, 0.09)"
        let langAttr = L10n.isChinese ? "zh-CN" : "en"

        let home = NSHomeDirectory()
        let displayPath = targetPath.hasPrefix(home)
            ? "~" + targetPath.dropFirst(home.count)
            : targetPath

        let initialStage = isResumingVenv
            ? L10n.t("正在继续安装…", "Resuming installation…")
            : L10n.t("正在准备环境…", "Preparing environment…")
        let consoleBtn = L10n.t("查看日志", "View Logs")
        let cancelBtn = L10n.t("取消", "Cancel")

        let grainURI = "data:image/svg+xml,%3Csvg viewBox='0 0 200 200' xmlns='http://www.w3.org/2000/svg'%3E%3Cfilter id='n'%3E%3CfeTurbulence type='fractalNoise' baseFrequency='0.85' numOctaves='3' stitchTiles='stitch'/%3E%3C/filter%3E%3Crect width='100%25' height='100%25' filter='url(%23n)' opacity='1'/%3E%3C/svg%3E"

        return """
        <!DOCTYPE html>
        <html lang="\(langAttr)">
        <head>
        <meta charset="utf-8">
        <style>
            :root { color-scheme: \(isDark ? "dark" : "light"); }
            * { box-sizing: border-box; margin: 0; padding: 0; }
            body {
                background: \(bg);
                color: \(fg);
                font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
                height: 100vh;
                display: flex;
                align-items: center;
                justify-content: center;
                user-select: none;
                position: relative;
                overflow: hidden;
            }
            .paper-grain {
                position: fixed;
                inset: 0;
                background-image: url("\(grainURI)");
                opacity: \(isDark ? "0.022" : "0.026");
                pointer-events: none;
                mix-blend-mode: overlay;
            }
            .shell {
                position: relative;
                z-index: 1;
                width: 100%;
                max-width: 400px;
                padding: 24px 20px;
                text-align: center;
            }
            .icon-wrap {
                width: 72px;
                height: 72px;
                margin: 0 auto 18px;
                display: flex;
                align-items: center;
                justify-content: center;
            }
            .icon-glow { display: none; }
            .app-icon {
                width: 72px;
                height: 72px;
                display: block;
                object-fit: contain;
            }
            h1 {
                font-size: 20px;
                font-weight: 600;
                letter-spacing: -0.015em;
                margin-bottom: 6px;
            }
            .meta {
                font-size: 12.5px;
                color: \(subFg);
                margin-bottom: 28px;
            }
            .mono {
                font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
                font-size: 12px;
            }
            .bar-track {
                width: 100%;
                height: 4px;
                background: \(trackBg);
                border-radius: 999px;
                overflow: hidden;
                margin-bottom: 12px;
            }
            .bar-fill {
                height: 100%;
                width: \(isResumingVenv ? "26" : "12")%;
                background: #be7845;
                border-radius: 999px;
                transition: width 0.45s cubic-bezier(0.22, 1, 0.36, 1);
            }
            .progress-row {
                display: flex;
                align-items: baseline;
                justify-content: space-between;
                gap: 12px;
                margin-bottom: 8px;
            }
            .stage-text {
                font-size: 12.5px;
                color: \(fg);
                text-align: left;
                white-space: nowrap;
                overflow: hidden;
                text-overflow: ellipsis;
            }
            .stats {
                font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
                font-variant-numeric: tabular-nums;
                font-size: 11.5px;
                color: \(subFg);
                white-space: nowrap;
            }
            .log-line {
                font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
                font-size: 11px;
                color: \(mutedFg);
                text-align: left;
                height: 16px;
                line-height: 16px;
                white-space: nowrap;
                overflow: hidden;
                text-overflow: ellipsis;
                margin-bottom: 28px;
            }
            .actions {
                display: flex;
                align-items: center;
                justify-content: center;
                gap: 10px;
            }
            button {
                appearance: none;
                border: none;
                background: \(btnBg);
                color: \(fg);
                padding: 7px 16px;
                border-radius: 8px;
                font-size: 12.5px;
                font-weight: 500;
                cursor: pointer;
                transition: background 0.15s ease;
            }
            button:hover { background: \(btnHoverBg); }
            button.quiet {
                background: transparent;
                color: \(subFg);
            }
            button.quiet:hover {
                color: \(fg);
                background: \(btnBg);
            }
        </style>
        </head>
        <body>
            <div class="paper-grain"></div>
            <div class="shell">
                \(appIconTag)
                <h1>\(escapeHTML(title))</h1>
                <div class="meta"><span class="mono">\(escapeHTML(displayPath))</span> · \(escapeHTML(mirrorLabel))</div>

                <div class="bar-track"><div class="bar-fill" id="ink-fill"></div></div>
                <div class="progress-row">
                    <div class="stage-text" id="stage">\(escapeHTML(initialStage))</div>
                    <div class="stats"><span id="pct">\(isResumingVenv ? "26%" : "12%")</span> · <span id="elapsed">00:00</span></div>
                </div>
                <div class="log-line" id="log-line"></div>

                <div class="actions">
                    <button onclick="window.webkit.messageHandlers.invokeNative.postMessage({action:'openConsole'})">\(escapeHTML(consoleBtn))</button>
                    <button class="quiet" onclick="window.webkit.messageHandlers.invokeNative.postMessage({action:'cancelInstall'})">\(escapeHTML(cancelBtn))</button>
                </div>
            </div>
            <script>
                var startedAt = Date.now();
                function fmtElapsed(sec) {
                    var m = String(Math.floor(sec / 60)).padStart(2, '0');
                    var s = String(sec % 60).padStart(2, '0');
                    return m + ':' + s;
                }
                setInterval(function() {
                    var el = document.getElementById('elapsed');
                    if (el) el.textContent = fmtElapsed(Math.floor((Date.now() - startedAt) / 1000));
                }, 1000);

                window.__bistreSetProgress = function(percent, stageText, rawLog) {
                    var clamped = Math.max(8, Math.min(100, percent || 12));
                    var fill = document.getElementById('ink-fill');
                    if (fill) fill.style.width = clamped + '%';
                    var pctEl = document.getElementById('pct');
                    if (pctEl) pctEl.textContent = Math.round(clamped) + '%';
                    var st = document.getElementById('stage');
                    if (st && stageText) st.textContent = stageText;
                    var lg = document.getElementById('log-line');
                    if (lg && typeof rawLog === 'string' && rawLog.length > 0) {
                        lg.textContent = rawLog;
                    }
                };
            </script>
        </body>
        </html>
        """
    }

    static func onboardingHTML(currentPath: String) -> String {
        let cfg = ConfigStore.shared
        let bg = cfg.savedThemeHex
        let isDark = cfg.savedThemeIsDark
        let fg = isDark ? "#eceef5" : "#1c1e26"
        let subFg = isDark ? "#9aa0b2" : "#5a6070"
        let mutedFg = isDark ? "rgba(176, 182, 200, 0.54)" : "rgba(70, 76, 92, 0.58)"
        let divider = isDark ? "rgba(255, 255, 255, 0.08)" : "rgba(0, 0, 0, 0.08)"
        let controlBg = isDark ? "rgba(255, 255, 255, 0.065)" : "rgba(0, 0, 0, 0.05)"
        let controlHoverBg = isDark ? "rgba(255, 255, 255, 0.10)" : "rgba(0, 0, 0, 0.08)"
        let langAttr = L10n.isChinese ? "zh-CN" : "en"

        let home = NSHomeDirectory()
        let displayPath = currentPath.hasPrefix(home)
            ? "~" + currentPath.dropFirst(home.count)
            : currentPath

        let title = L10n.t("欢迎使用 Bistre", "Welcome to Bistre")
        let tagline = L10n.t(
            "InvokeAI 的轻量级原生 macOS 启动器与桌面壳",
            "Lightweight native macOS launcher & desktop shell for InvokeAI"
        )
        let statusLine = L10n.t(
            "未在 <span class=\"mono\">\(escapeHTML(displayPath))</span> 检测到本地环境",
            "No local environment found at <span class=\"mono\">\(escapeHTML(displayPath))</span>"
        )
        let pypiLabel = L10n.t("PyPI 镜像", "PyPI Mirror")
        let hfLabel = L10n.t("模型镜像 (HF)", "HF Mirror")
        let installBtn = L10n.t("新建并安装 InvokeAI…", "Install InvokeAI…")
        let pickBtn = L10n.t("选择已有目录…", "Select Existing…")
        let prefsBtn = L10n.t("偏好设置", "Settings")

        let langOptions = AppLanguage.allCases.map { lang in
            let sel = (cfg.appLanguage == lang) ? " selected" : ""
            return "<option value=\"\(lang.rawValue)\"\(sel)>\(escapeHTML(lang.displayName))</option>"
        }.joined()

        let pypiOptions = [
            (PyPIMirrorPreset.official, L10n.t("官方默认 (pypi.org)", "Official (pypi.org)")),
            (PyPIMirrorPreset.tuna, L10n.t("清华 TUNA 镜像", "Tsinghua TUNA")),
            (PyPIMirrorPreset.aliyun, L10n.t("阿里云镜像", "Aliyun")),
            (PyPIMirrorPreset.ustc, L10n.t("中科大 USTC 镜像", "USTC"))
        ].map { preset, label in
            let sel = (cfg.pypiMirrorPreset == preset) ? " selected" : ""
            return "<option value=\"\(preset.rawValue)\"\(sel)>\(escapeHTML(label))</option>"
        }.joined()

        let hfOptions = [
            (HFMirrorPreset.official, L10n.t("官方默认 (huggingface.co)", "Official (huggingface.co)")),
            (HFMirrorPreset.hfMirror, L10n.t("HF-Mirror 国内镜像", "HF-Mirror"))
        ].map { preset, label in
            let sel = (cfg.hfMirrorPreset == preset) ? " selected" : ""
            return "<option value=\"\(preset.rawValue)\"\(sel)>\(escapeHTML(label))</option>"
        }.joined()

        let chevronStroke = isDark ? "%239aa0b2" : "%235a6070"
        let chevronURI = "data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='12' height='12' viewBox='0 0 12 12' fill='none'%3E%3Cpath d='M3.5 4.5L6 2L8.5 4.5M3.5 7.5L6 10L8.5 7.5' stroke='\(chevronStroke)' stroke-width='1.35' stroke-linecap='round' stroke-linejoin='round'/%3E%3C/svg%3E"
        let grainURI = "data:image/svg+xml,%3Csvg viewBox='0 0 200 200' xmlns='http://www.w3.org/2000/svg'%3E%3Cfilter id='n'%3E%3CfeTurbulence type='fractalNoise' baseFrequency='0.85' numOctaves='3' stitchTiles='stitch'/%3E%3C/filter%3E%3Crect width='100%25' height='100%25' filter='url(%23n)' opacity='1'/%3E%3C/svg%3E"

        return """
        <!DOCTYPE html>
        <html lang="\(langAttr)">
        <head>
        <meta charset="utf-8">
        <style>
            :root { color-scheme: \(isDark ? "dark" : "light"); }
            * { box-sizing: border-box; margin: 0; padding: 0; }
            body {
                background: \(bg);
                color: \(fg);
                font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
                height: 100vh;
                display: flex;
                align-items: center;
                justify-content: center;
                user-select: none;
                position: relative;
                overflow: hidden;
            }
            .paper-grain {
                position: fixed;
                inset: 0;
                background-image: url("\(grainURI)");
                opacity: \(isDark ? "0.022" : "0.026");
                pointer-events: none;
                mix-blend-mode: overlay;
            }
            .lang-switch {
                position: fixed;
                top: 18px;
                right: 20px;
                z-index: 2;
                appearance: none;
                -webkit-appearance: none;
                background-color: transparent;
                background-image: url("\(chevronURI)");
                background-repeat: no-repeat;
                background-position: right 6px center;
                background-size: 10px 10px;
                color: \(subFg);
                border: none;
                border-radius: 6px;
                padding: 5px 22px 5px 8px;
                font-size: 11.5px;
                font-family: inherit;
                outline: none;
                cursor: pointer;
                transition: color 0.15s ease, background-color 0.15s ease;
            }
            .lang-switch:hover {
                color: \(fg);
                background-color: \(controlBg);
            }
            .shell {
                position: relative;
                z-index: 1;
                width: 100%;
                max-width: 400px;
                padding: 24px 20px;
                text-align: center;
            }
            .icon-wrap {
                width: 72px;
                height: 72px;
                margin: 0 auto 18px;
                display: flex;
                align-items: center;
                justify-content: center;
            }
            .icon-glow { display: none; }
            .app-icon {
                width: 72px;
                height: 72px;
                display: block;
                object-fit: contain;
            }
            h1 {
                font-size: 21px;
                font-weight: 600;
                letter-spacing: -0.015em;
                margin-bottom: 6px;
            }
            .tagline {
                font-size: 13px;
                color: \(subFg);
                margin-bottom: 10px;
            }
            .status-line {
                font-size: 12px;
                color: \(mutedFg);
                margin-bottom: 24px;
            }
            .mono {
                font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
                font-size: 11.5px;
                color: \(subFg);
            }
            .divider {
                height: 1px;
                background: \(divider);
                margin-bottom: 18px;
            }
            .form-rows {
                display: flex;
                flex-direction: column;
                gap: 10px;
                margin-bottom: 24px;
            }
            .form-row {
                display: flex;
                align-items: center;
                justify-content: space-between;
                gap: 12px;
            }
            .form-row label {
                font-size: 12.5px;
                color: \(subFg);
                white-space: nowrap;
            }
            .form-row select {
                width: 220px;
                appearance: none;
                -webkit-appearance: none;
                background-color: \(controlBg);
                background-image: url("\(chevronURI)");
                background-repeat: no-repeat;
                background-position: right 10px center;
                background-size: 10px 10px;
                color: \(fg);
                border: none;
                border-radius: 7px;
                padding: 6px 26px 6px 10px;
                font-size: 12px;
                font-family: inherit;
                outline: none;
                cursor: pointer;
                transition: background-color 0.15s ease;
            }
            .form-row select:hover {
                background-color: \(controlHoverBg);
            }
            .actions {
                display: grid;
                grid-template-columns: 1fr 1fr;
                gap: 10px;
                margin-bottom: 14px;
            }
            button {
                appearance: none;
                border: none;
                background: \(controlBg);
                color: \(fg);
                padding: 9px 14px;
                border-radius: 8px;
                font-size: 13px;
                font-weight: 500;
                cursor: pointer;
                transition: background-color 0.15s ease, transform 0.1s ease;
            }
            button:hover { background: \(controlHoverBg); }
            button.primary {
                background: #b56d3d;
                color: #faf8f4;
                font-weight: 600;
            }
            button.primary:hover { background: #c17746; }
            button:active { transform: scale(0.985); }
            .footer-link {
                display: inline-block;
                font-size: 12px;
                color: \(mutedFg);
                background: transparent;
                padding: 4px 10px;
            }
            .footer-link:hover {
                color: \(fg);
                background: transparent;
            }
        </style>
        </head>
        <body>
            <div class="paper-grain"></div>
            <select class="lang-switch" id="appLang" onchange="changeLanguage()">\(langOptions)</select>
            <div class="shell">
                \(appIconTag)
                <h1>\(escapeHTML(title))</h1>
                <div class="tagline">\(escapeHTML(tagline))</div>
                <div class="status-line">\(statusLine)</div>
                <div class="divider"></div>
                <div class="form-rows">
                    <div class="form-row">
                        <label for="pypiMirror">\(escapeHTML(pypiLabel))</label>
                        <select id="pypiMirror" onchange="syncMirrors()">\(pypiOptions)</select>
                    </div>
                    <div class="form-row">
                        <label for="hfMirror">\(escapeHTML(hfLabel))</label>
                        <select id="hfMirror" onchange="syncMirrors()">\(hfOptions)</select>
                    </div>
                </div>
                <div class="actions">
                    <button class="primary" onclick="triggerInstall()">\(escapeHTML(installBtn))</button>
                    <button onclick="triggerPickRoot()">\(escapeHTML(pickBtn))</button>
                </div>
                <button class="footer-link" onclick="window.webkit.messageHandlers.invokeNative.postMessage({action:'openPrefs'})">\(escapeHTML(prefsBtn))</button>
            </div>
            <script>
                function changeLanguage() {
                    var el = document.getElementById('appLang');
                    if (el && window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.invokeNative) {
                        window.webkit.messageHandlers.invokeNative.postMessage({
                            action: 'setLanguage',
                            lang: el.value
                        });
                    }
                }
                function currentMirrors() {
                    var pypi = document.getElementById('pypiMirror');
                    var hf = document.getElementById('hfMirror');
                    return {
                        pypi: pypi ? pypi.value : 'official',
                        hf: hf ? hf.value : 'official'
                    };
                }
                function syncMirrors() {
                    var m = currentMirrors();
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.invokeNative) {
                        window.webkit.messageHandlers.invokeNative.postMessage({
                            action: 'setMirrors',
                            pypi: m.pypi,
                            hf: m.hf
                        });
                    }
                }
                function triggerInstall() {
                    var m = currentMirrors();
                    window.webkit.messageHandlers.invokeNative.postMessage({
                        action: 'installInvokeAI',
                        pypi: m.pypi,
                        hf: m.hf
                    });
                }
                function triggerPickRoot() {
                    syncMirrors();
                    window.webkit.messageHandlers.invokeNative.postMessage({ action: 'pickRootDir' });
                }
            </script>
        </body>
        </html>
        """
    }

    private static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
