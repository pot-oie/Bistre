import BistreCore
import Foundation

enum ServicePageKind { case stopped, paused, conflict, failed, disconnected, preview }

enum ServicePageHTML {
    static func render(kind: ServicePageKind, title: String, detail: String, settings: Bool, resume: Bool) -> String {
        let config = ConfigStore.shared
        let dark = config.savedThemeIsDark
        let ink = dark ? "#eceef5" : "#1c1e26"
        let secondary = dark ? "#adb2c3" : "#5a6070"
        let surface = dark ? "rgba(255,255,255,.075)" : "rgba(0,0,0,.055)"
        let errorColor = dark ? "#ff938b" : "#aa362e"
        let failure = kind == .failed
        let retry = resume ? L10n.t("继续安装", "Resume Install") :
            (kind == .stopped || kind == .paused ? L10n.t("启动 InvokeAI", "Start InvokeAI") : L10n.t("重试", "Retry"))
        let action = resume ? "resumeInstall" : "restart"
        func button(_ label: String, _ action: String, primary: Bool = false) -> String {
            "<button class=\"\(primary ? "primary" : "secondary")\" onclick=\"send('\(action)')\">\(LoadingPageHTML.escapeHTML(label))</button>"
        }
        var controls = [String]()
        if kind == .conflict { controls.append(button(L10n.t("更改端口", "Change Port"), "openPrefs", primary: true)) }
        if kind == .preview {
            controls.append(button(L10n.t("预览启动页", "Preview Startup"), "restart", primary: true))
        } else {
            controls.append(button(retry, action, primary: kind != .conflict))
        }
        if settings && kind != .conflict { controls.append(button(L10n.t("偏好设置", "Settings"), "openPrefs")) }
        let text = LoadingPageHTML.escapeHTML(String(detail.prefix(4096)))
        let description = failure && !text.isEmpty ? """
            <details>
                <summary>\(L10n.t("查看错误详情", "Show error details"))</summary>
                <pre id="details">\(text)</pre>
                <button class="link" onclick="copyDetails(this)">\(L10n.t("复制详情", "Copy details"))</button>
            </details>
            """ : "<p>\(text)</p>"
        return """
        <!doctype html>
        <html lang="\(L10n.isChinese ? "zh-CN" : "en")"><head><meta charset="utf-8">
        <style>
        :root { color-scheme: \(dark ? "dark" : "light"); }
        * { box-sizing: border-box; }
        body { margin: 0; min-height: 100vh; background: \(config.savedThemeHex); color: \(ink);
               font: 13px -apple-system, system-ui, sans-serif; display: grid; place-items: center; }
        main { width: min(100%,420px); min-width: 0; padding: 36px 24px; text-align: center; overflow-wrap: anywhere; }
        .app-icon { width: 72px; height: 72px; }
        h1 { font-size: 20px; font-weight: 600; letter-spacing: -.015em; margin: 18px 0 8px; color: \(failure ? errorColor : ink); }
        p, details { color: \(secondary); line-height: 1.6; margin: 0; white-space: pre-line; }
        details { white-space: normal; }
        summary, button { cursor: pointer; }
        pre { font: 11.5px/1.55 ui-monospace, Menlo, monospace; padding: 12px; background: \(surface);
              text-align: left; white-space: pre-wrap; max-height: 26vh; overflow: auto; border-radius: 8px; }
        nav { margin-top: 24px; display: flex; flex-wrap: wrap; gap: 10px; justify-content: center; }
        button { border: 0; color: inherit; font: inherit; border-radius: 8px; padding: 9px 18px; background: \(surface); }
        button:hover { background: \(dark ? "rgba(255,255,255,.13)" : "rgba(0,0,0,.09)"); }
        button.primary { color: #faf8f4; background: #9e5e3b; font-weight: 600; }
        button.primary:hover { background: #98562d; }
        button.link { font-size: 12px; color: \(secondary); margin-top: 10px; background: transparent; }
        button.link:hover { color: \(ink); text-decoration: underline; }
        :focus-visible { outline: 2px solid #b56d3d; outline-offset: 3px; }
        </style></head><body><main>
        \(LoadingPageHTML.appIconTag)
        <h1>\(LoadingPageHTML.escapeHTML(title))</h1>
        \(description)
        <nav>\(controls.joined())</nav>
        <button class="link" onclick="send('openConsole')">\(L10n.t("查看日志", "View Logs"))</button>
        </main><script>
        function send(action) { window.webkit.messageHandlers.invokeNative.postMessage({action}); }
        function copyDetails(button) {
            const range = document.createRange();
            range.selectNodeContents(document.getElementById('details'));
            const selection = getSelection();
            selection.removeAllRanges(); selection.addRange(range);
            if (document.execCommand('copy')) {
                selection.removeAllRanges();
                button.textContent = '\(L10n.t("已复制", "Copied"))';
            } else { button.textContent = '\(L10n.t("请按 ⌘C 复制", "Press ⌘C to copy"))'; }
        }
        </script></body></html>
        """
    }
}
