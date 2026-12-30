import Foundation

enum LoadingPageHTML {
    static func startingHTML(statusLine: String = L10n.t("正在启动本地推理引擎…", "Starting local InvokeAI engine…")) -> String {
        let escaped = escapeHTML(statusLine)
        let bg = ConfigStore.shared.savedThemeHex
        let isDark = ConfigStore.shared.savedThemeIsDark
        let fg = isDark ? "#e6e8ef" : "#1c1e26"
        let subFg = isDark ? "#9aa0b0" : "#5a6070"
        let heading = L10n.t("Bistre 正在启动", "Starting Bistre")
        let hint = L10n.t("按 ⌘L 可随时查看实时终端日志", "Press ⌘L anytime to view live backend logs")
        let langAttr = L10n.isChinese ? "zh-CN" : "en"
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
            }
            .card {
                text-align: center;
                max-width: 520px;
                padding: 36px 40px;
            }
            .badge {
                width: 60px;
                height: 60px;
                margin: 0 auto 20px;
                border-radius: 15px;
                background: #faf8f4;
                display: flex;
                align-items: center;
                justify-content: center;
                box-shadow: 0 10px 28px rgba(0, 0, 0, 0.22);
            }
            .badge svg { width: 34px; height: 34px; }
            h1 {
                font-size: 20px;
                font-weight: 600;
                letter-spacing: -0.01em;
                margin-bottom: 10px;
            }
            .status {
                font-size: 13px;
                color: \(subFg);
                margin-bottom: 24px;
                min-height: 20px;
            }
            .card .spinner {
                width: 24px;
                height: 24px;
                border: 2.5px solid rgba(185, 113, 71, 0.22);
                border-top-color: #b97147;
                border-radius: 50%;
                margin: 0 auto 20px;
                animation: spin 0.85s linear infinite;
            }
            .hint {
                font-size: 12px;
                color: #6b7182;
            }
            @keyframes spin { to { transform: rotate(360deg); } }
        </style>
        </head>
        <body>
            <div class="card">
                <div class="badge">
                    <svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">
                        <rect x="3" y="3" width="18" height="18" rx="4.5" fill="none" stroke="#1d1e21" stroke-width="2.2"/>
                        <circle cx="12" cy="12" r="3.4" fill="#b97147"/>
                    </svg>
                </div>
                <h1>\(heading)</h1>
                <div class="spinner"></div>
                <div id="status" class="status">\(escaped)</div>
                <div class="hint">\(hint)</div>
            </div>
        </body>
        </html>
        """
    }

    static func errorHTML(title: String, detail: String, showPreferencesButton: Bool = false) -> String {
        let escapedTitle = escapeHTML(title)
        let escapedDetail = escapeHTML(detail)
        let bg = ConfigStore.shared.savedThemeHex
        let restartLabel = L10n.t("重启服务", "Restart Backend")
        let consoleLabel = L10n.t("查看实时日志", "View Live Logs")
        let prefsLabel = L10n.t("打开偏好设置", "Open Settings")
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
                    <button class="primary" onclick="window.webkit.messageHandlers.invokeNative.postMessage({action:'restart'})">\(restartLabel)</button>
                    \(prefsBtn)
                    <button onclick="window.webkit.messageHandlers.invokeNative.postMessage({action:'openConsole'})">\(consoleLabel)</button>
                </div>
            </div>
        </body>
        </html>
        """
    }

    static func onboardingHTML(currentPath: String) -> String {
        let bg = ConfigStore.shared.savedThemeHex
        let isDark = ConfigStore.shared.savedThemeIsDark
        let fg = isDark ? "#e6e8ef" : "#1c1e26"
        let subFg = isDark ? "#9aa0b0" : "#5a6070"
        let cardBg = isDark ? "rgba(28, 30, 36, 0.92)" : "rgba(255, 255, 255, 0.92)"
        let border = isDark ? "rgba(255, 255, 255, 0.08)" : "rgba(0, 0, 0, 0.08)"
        let langAttr = L10n.isChinese ? "zh-CN" : "en"
        let title = L10n.t("欢迎使用 Bistre", "Welcome to Bistre")
        let desc = L10n.t(
            "未在默认路径检测到 InvokeAI 环境：\n\(currentPath)\n\n请选择你本地存放 InvokeAI（包含 .venv）的根目录即可开始使用。",
            "No InvokeAI installation was found at the default path:\n\(currentPath)\n\nSelect your local InvokeAI root folder (containing .venv) to get started."
        )
        let pickBtn = L10n.t("选择 InvokeAI 目录…", "Choose InvokeAI Folder…")
        let prefsBtn = L10n.t("打开偏好设置", "Open Settings")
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
            }
            .card {
                max-width: 500px;
                padding: 36px 40px;
                background: \(cardBg);
                border: 1px solid \(border);
                border-radius: 16px;
                text-align: center;
            }
            .badge {
                width: 56px;
                height: 56px;
                margin: 0 auto 18px;
                border-radius: 14px;
                background: #faf8f4;
                display: flex;
                align-items: center;
                justify-content: center;
                box-shadow: 0 8px 24px rgba(0, 0, 0, 0.16);
            }
            .badge svg { width: 32px; height: 32px; }
            h1 { font-size: 19px; font-weight: 600; margin-bottom: 12px; }
            p { font-size: 13px; color: \(subFg); line-height: 1.65; white-space: pre-wrap; margin-bottom: 24px; }
            .actions { display: flex; gap: 10px; justify-content: center; }
            button {
                appearance: none;
                border: 1px solid \(border);
                background: transparent;
                color: \(fg);
                padding: 9px 16px;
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
                <div class="badge">
                    <svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">
                        <rect x="3" y="3" width="18" height="18" rx="4.5" fill="none" stroke="#1d1e21" stroke-width="2.2"/>
                        <circle cx="12" cy="12" r="3.4" fill="#b97147"/>
                    </svg>
                </div>
                <h1>\(escapeHTML(title))</h1>
                <p>\(escapeHTML(desc))</p>
                <div class="actions">
                    <button class="primary" onclick="window.webkit.messageHandlers.invokeNative.postMessage({action:'pickRootDir'})">\(escapeHTML(pickBtn))</button>
                    <button onclick="window.webkit.messageHandlers.invokeNative.postMessage({action:'openPrefs'})">\(escapeHTML(prefsBtn))</button>
                </div>
            </div>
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
