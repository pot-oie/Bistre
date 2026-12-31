import BistreCore
import Foundation

/// Inline HTML template for the first-run onboarding page.
enum OnboardingPageHTML {
    static func render(currentPath: String) -> String {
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
            "在 Mac 上运行本地 InvokeAI",
            "Run InvokeAI locally on your Mac"
        )
        let statusLine = L10n.t(
            "未在 <span class=\"mono\">\(LoadingPageHTML.escapeHTML(displayPath))</span> 检测到本地环境",
            "No local environment found at <span class=\"mono\">\(LoadingPageHTML.escapeHTML(displayPath))</span>"
        )
        let pypiLabel = L10n.t("PyPI 镜像", "PyPI Mirror")
        let hfLabel = L10n.t("模型镜像 (HF)", "HF Mirror")
        let installBtn = L10n.t("新建并安装 InvokeAI…", "Install InvokeAI…")
        let pickBtn = L10n.t("选择已有目录…", "Select Existing…")
        let prefsBtn = L10n.t("偏好设置", "Settings")

        let langOptions = AppLanguage.allCases.map { lang in
            let sel = (cfg.appLanguage == lang) ? " selected" : ""
            return "<option value=\"\(lang.rawValue)\"\(sel)>\(LoadingPageHTML.escapeHTML(lang.displayName))</option>"
        }.joined()

        let pypiOptions = [
            (PyPIMirrorPreset.official, L10n.t("官方默认 (pypi.org)", "Official (pypi.org)")),
            (PyPIMirrorPreset.tuna, L10n.t("清华 TUNA 镜像", "Tsinghua TUNA")),
            (PyPIMirrorPreset.aliyun, L10n.t("阿里云镜像", "Aliyun")),
            (PyPIMirrorPreset.ustc, L10n.t("中科大 USTC 镜像", "USTC"))
        ].map { preset, label in
            let sel = (cfg.pypiMirrorPreset == preset) ? " selected" : ""
            return "<option value=\"\(preset.rawValue)\"\(sel)>\(LoadingPageHTML.escapeHTML(label))</option>"
        }.joined()

        let hfOptions = [
            (HFMirrorPreset.official, L10n.t("官方默认 (huggingface.co)", "Official (huggingface.co)")),
            (HFMirrorPreset.hfMirror, L10n.t("HF-Mirror 国内镜像", "HF-Mirror"))
        ].map { preset, label in
            let sel = (cfg.hfMirrorPreset == preset) ? " selected" : ""
            return "<option value=\"\(preset.rawValue)\"\(sel)>\(LoadingPageHTML.escapeHTML(label))</option>"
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
                min-height: 100vh;
                padding: 44px 0;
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
            .lang-switch {
                position: absolute;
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
                overflow-wrap: anywhere;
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
                background: #9e5e3b;
                color: #faf8f4;
                font-weight: 600;
            }
            button.primary:hover { background: #98562d; }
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
            :is(select,button):focus-visible { outline: 2px solid #b56d3d; outline-offset: 3px; }
            .status-line, .footer-link { color: \(subFg); }
            @media (max-width: 390px) {
                .form-row { flex-direction: column; align-items: stretch; gap: 5px; text-align: left; }
                .form-row select { width: 100%; }
                .actions { grid-template-columns: 1fr; }
            }
            @media (prefers-reduced-motion: reduce) {
                * { transition: none !important; transform: none !important; }
            }
        </style>
        </head>
        <body>
            <div class="paper-grain"></div>
            <select class="lang-switch" id="appLang" onchange="changeLanguage()">\(langOptions)</select>
            <div class="shell">
                \(LoadingPageHTML.appIconTag)
                <h1>\(LoadingPageHTML.escapeHTML(title))</h1>
                <div class="tagline">\(LoadingPageHTML.escapeHTML(tagline))</div>
                <div class="status-line">\(statusLine)</div>
                <div class="divider"></div>
                <div class="form-rows">
                    <div class="form-row">
                        <label for="pypiMirror">\(LoadingPageHTML.escapeHTML(pypiLabel))</label>
                        <select id="pypiMirror" onchange="syncMirrors()">\(pypiOptions)</select>
                    </div>
                    <div class="form-row">
                        <label for="hfMirror">\(LoadingPageHTML.escapeHTML(hfLabel))</label>
                        <select id="hfMirror" onchange="syncMirrors()">\(hfOptions)</select>
                    </div>
                </div>
                <div class="actions">
                    <button class="primary" onclick="triggerInstall()">\(LoadingPageHTML.escapeHTML(installBtn))</button>
                    <button onclick="triggerPickRoot()">\(LoadingPageHTML.escapeHTML(pickBtn))</button>
                </div>
                <button class="footer-link" onclick="window.webkit.messageHandlers.invokeNative.postMessage({action:'openPrefs'})">\(LoadingPageHTML.escapeHTML(prefsBtn))</button>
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
}
