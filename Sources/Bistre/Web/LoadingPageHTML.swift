import BistreCore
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

    static var appIconTag: String {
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
            ("按 ⌘W 隐藏窗口并保留画布，点程序坞图标即可返回", "Closing with ⌘W hides the window while keeping your canvas alive"),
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
        let logFg = subFg
        let trackBg = isDark ? "rgba(255, 255, 255, 0.08)" : "rgba(0, 0, 0, 0.08)"
        let tipFg = subFg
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
                min-height: 100vh;
                overflow-y: auto;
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
            :focus-visible { outline: 2px solid #b56d3d; outline-offset: 3px; }
            @media (max-height: 430px) { .tip { display: none; } }
            @media (prefers-reduced-motion: reduce) {
                * { transition: none !important; animation: none !important; }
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
        let mutedFg = subFg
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
                min-height: 100vh;
                display: flex;
                align-items: center;
                justify-content: center;
                user-select: none;
                position: relative;
                overflow-y: auto;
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
                overflow-wrap: anywhere;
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
                width: 100%;
                background: #b56d3d;
                border-radius: 999px;
                transition: width 0.45s cubic-bezier(0.22, 1, 0.36, 1);
            }
            @keyframes travel { from { transform: translateX(-105%); } to { transform: translateX(300%); } }
            @media (prefers-reduced-motion: no-preference) {
                .bar-fill { width: 34%; animation: travel 2.4s ease-in-out infinite; }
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
                overflow-wrap: anywhere;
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
            :focus-visible { outline: 2px solid #b56d3d; outline-offset: 3px; }
            @media (max-height: 430px) { .tip { display: none; } }
            @media (prefers-reduced-motion: reduce) {
                * { transition: none !important; animation: none !important; }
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
                    <div class="stats"><span id="elapsed">00:00</span></div>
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
                let ticker;
                function updateElapsed() {
                    document.getElementById('elapsed').textContent = fmtElapsed(Math.floor((Date.now() - startedAt) / 1000));
                }
                function syncTimer() {
                    clearInterval(ticker);
                    document.getElementById("ink-fill").style.animationPlayState = document.hidden ? "paused" : "running";
                    if (!document.hidden) {
                        updateElapsed();
                        ticker = setInterval(updateElapsed, 1000);
                    }
                }
                document.addEventListener('visibilitychange', syncTimer);
                syncTimer();
                window.__bistreSetProgress = function(percent, stageText, rawLog) {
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
        OnboardingPageHTML.render(currentPath: currentPath)
    }

    static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
