import BistreCore
import Cocoa
import WebKit

final class WebViewBridge: NSObject, WKUIDelegate, WKNavigationDelegate, WKDownloadDelegate, WKScriptMessageHandler {
    static let messageHandlerName = "invokeNative"

    var onRequestRestart: (() -> Void)?
    var onRequestOpenConsole: (() -> Void)?
    var onRequestOpenPreferences: (() -> Void)?
    var onRequestPickRootDir: (() -> Void)?
    var onRequestInstallInvokeAI: ((String?, String?) -> Void)?
    var onRequestSetMirrors: ((String?, String?) -> Void)?
    var onRequestSetLanguage: ((String) -> Void)?
    var onRequestCancelInstall: (() -> Void)?
    var onRequestResumeInstall: (() -> Void)?
    var onDidFinishNavigation: (() -> Void)?
    var onWorkspaceReady: ((UInt64) -> Void)?
    var onThemeChanged: ((NSColor, String, Bool) -> Void)?
    weak var hostWindow: NSWindow?

    /// Injected script that intercepts `blob:` downloads (commonly used by Canvas export)
    /// and forwards the binary payload to native macOS NSSavePanel.
    static var blobDownloadUserScript: WKUserScript {
        let js = """
        (function() {
            if (window.__invokeBlobBridgeInstalled) return;
            window.__invokeBlobBridgeInstalled = true;

            document.addEventListener('click', function(event) {
                const anchor = event.target && event.target.closest ? event.target.closest('a[href^="blob:"]') : null;
                if (!anchor) return;
                const href = anchor.getAttribute('href');
                if (!href || !href.startsWith('blob:')) return;

                event.preventDefault();
                event.stopPropagation();

                const filename = anchor.getAttribute('download') || 'invokeai-image.png';
                fetch(href)
                    .then(res => res.blob())
                    .then(blob => {
                        const reader = new FileReader();
                        reader.onloadend = function() {
                            const dataUrl = reader.result || '';
                            const commaIdx = dataUrl.indexOf(',');
                            const base64 = commaIdx >= 0 ? dataUrl.slice(commaIdx + 1) : '';
                            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.invokeNative) {
                                window.webkit.messageHandlers.invokeNative.postMessage({
                                    action: 'saveBlob',
                                    filename: filename,
                                    base64: base64
                                });
                            }
                        };
                        reader.readAsDataURL(blob);
                    })
                    .catch(err => console.error('[InvokeAI Desktop] blob download failed:', err));
            }, true);
        })();
        """
        return WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }

    /// Injected script that observes InvokeAI theme changes (e.g. Mocha / Dark / Light)
    /// across html, body, #root, and head style mutations with debounce & full try/catch isolation.
    static var themeSyncUserScript: WKUserScript {
        let js = """
        (function() {
            if (window.__invokeThemeSyncInstalled) return;
            window.__invokeThemeSyncInstalled = true;

            let lastSent = '';
            let debounceTimer = null;
            let colorCtx = null;

            function parseRGB(str) {
                if (!str || str === 'transparent') return null;
                const m = str.match(/rgba?\\(\\s*(\\d+)\\s*,\\s*(\\d+)\\s*,\\s*(\\d+)(?:\\s*,\\s*([\\d.]+))?\\s*\\)/i);
                if (m) {
                    const a = m[4] !== undefined ? parseFloat(m[4]) : 1;
                    if (a === 0) return null;
                    return [parseInt(m[1], 10), parseInt(m[2], 10), parseInt(m[3], 10)];
                }
                try {
                    if (!colorCtx) {
                        const c = document.createElement('canvas');
                        c.width = 1;
                        c.height = 1;
                        colorCtx = c.getContext('2d', { willReadFrequently: true });
                    }
                    if (!colorCtx) return null;
                    colorCtx.clearRect(0, 0, 1, 1);
                    colorCtx.fillStyle = 'rgba(0, 0, 0, 0)';
                    colorCtx.fillStyle = str;
                    colorCtx.fillRect(0, 0, 1, 1);
                    const d = colorCtx.getImageData(0, 0, 1, 1).data;
                    if (d[3] === 0) return null;
                    return [d[0], d[1], d[2]];
                } catch (_) {
                    return null;
                }
            }

            function sampleBackground() {
                try {
                    const candidates = [
                        document.querySelector('header'),
                        document.querySelector('[data-theme]'),
                        document.getElementById('root')?.firstElementChild,
                        document.getElementById('root'),
                        document.body,
                        document.documentElement
                    ];
                    for (const el of candidates) {
                        if (!el) continue;
                        const rgb = parseRGB(getComputedStyle(el).backgroundColor);
                        if (rgb) return rgb;
                    }
                } catch (_) {}
                return null;
            }

            function syncTheme() {
                try {
                    const rgb = sampleBackground();
                    if (!rgb) return;
                    const [r, g, b] = rgb;
                    const hex = '#' + [r, g, b].map(v => v.toString(16).padStart(2, '0')).join('');
                    if (hex === lastSent) return;
                    lastSent = hex;
                    const luminance = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0;
                    const isDark = luminance < 0.5;
                    if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.invokeNative) {
                        window.webkit.messageHandlers.invokeNative.postMessage({
                            action: 'themeChanged',
                            r: r / 255.0,
                            g: g / 255.0,
                            b: b / 255.0,
                            hex: hex,
                            isDark: isDark
                        });
                    }
                } catch (_) {}
            }

            function scheduleSync() {
                if (debounceTimer) clearTimeout(debounceTimer);
                debounceTimer = setTimeout(syncTheme, 60);
            }

            const observer = new MutationObserver(scheduleSync);

            function startObserving() {
                try {
                    const attrOpts = { attributes: true, attributeFilter: ['class', 'style', 'data-theme', 'data-color-mode'] };
                    if (document.documentElement) observer.observe(document.documentElement, attrOpts);
                    if (document.body) observer.observe(document.body, attrOpts);
                    if (document.head) observer.observe(document.head, { childList: true, subtree: false });
                    const root = document.getElementById('root');
                    if (root) observer.observe(root, { attributes: true, childList: true, attributeFilter: ['class', 'style', 'data-theme'] });
                } catch (_) {}
                syncTheme();
                setTimeout(syncTheme, 400);
                setTimeout(syncTheme, 1200);
            }

            if (document.readyState === 'loading') {
                document.addEventListener('DOMContentLoaded', startObserving);
            } else {
                startObserving();
            }
            window.addEventListener('load', syncTheme);
        })();
        """
        return WKUserScript(source: js, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
    }

    // MARK: - WKScriptMessageHandler
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.messageHandlerName,
              let body = message.body as? [String: Any],
              let action = body["action"] as? String else { return }

        switch action {
        case "restart":
            onRequestRestart?()
        case "openConsole":
            onRequestOpenConsole?()
        case "openPrefs":
            onRequestOpenPreferences?()
        case "pickRootDir":
            onRequestPickRootDir?()
        case "setMirrors":
            onRequestSetMirrors?(body["pypi"] as? String, body["hf"] as? String)
        case "setLanguage":
            if let lang = body["lang"] as? String {
                onRequestSetLanguage?(lang)
            }
        case "installInvokeAI":
            onRequestInstallInvokeAI?(body["pypi"] as? String, body["hf"] as? String)
        case "cancelInstall":
            onRequestCancelInstall?()
        case "resumeInstall":
            onRequestResumeInstall?()
        case "workspaceReady":
            if let genNum = body["gen"] as? NSNumber {
                onWorkspaceReady?(genNum.uint64Value)
            }
        case "themeChanged":
            guard let r = body["r"] as? Double,
                  let g = body["g"] as? Double,
                  let b = body["b"] as? Double,
                  let hex = body["hex"] as? String,
                  let isDark = body["isDark"] as? Bool else { return }
            let color = NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1.0)
            onThemeChanged?(color, hex, isDark)
        case "saveBlob":
            guard let filename = body["filename"] as? String,
                  let base64 = body["base64"] as? String,
                  let data = Data(base64Encoded: base64) else { return }
            presentSavePanel(suggestedFilename: filename, data: data)
        default:
            break
        }
    }

    private func presentSavePanel(suggestedFilename: String, data: Data) {
        let savePanel = NSSavePanel()
        savePanel.nameFieldStringValue = suggestedFilename
        savePanel.canCreateDirectories = true
        if let dir = ConfigStore.shared.lastExportDirectory,
           FileManager.default.fileExists(atPath: dir) {
            savePanel.directoryURL = URL(fileURLWithPath: dir, isDirectory: true)
        }

        let completion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let destURL = savePanel.url else { return }
            ConfigStore.shared.lastExportDirectory = destURL.deletingLastPathComponent().path
            try? data.write(to: destURL, options: .atomic)
        }

        if let win = hostWindow {
            savePanel.beginSheetModal(for: win, completionHandler: completion)
        } else {
            savePanel.begin(completionHandler: completion)
        }
    }

    // MARK: - WKUIDelegate (File Uploads, JS Dialogs, New Windows)
    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping ([URL]?) -> Void
    ) {
        let openPanel = NSOpenPanel()
        openPanel.canChooseFiles = true
        openPanel.canChooseDirectories = parameters.allowsDirectories
        openPanel.allowsMultipleSelection = parameters.allowsMultipleSelection
        if let dir = ConfigStore.shared.lastUploadDirectory,
           FileManager.default.fileExists(atPath: dir) {
            openPanel.directoryURL = URL(fileURLWithPath: dir, isDirectory: true)
        }

        let finish: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let first = openPanel.urls.first {
                ConfigStore.shared.lastUploadDirectory = first.deletingLastPathComponent().path
                completionHandler(openPanel.urls)
            } else {
                completionHandler(nil)
            }
        }

        if let win = hostWindow {
            openPanel.beginSheetModal(for: win, completionHandler: finish)
        } else {
            openPanel.begin(completionHandler: finish)
        }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = "Bistre"
        alert.informativeText = message
        alert.addButton(withTitle: L10n.t("好的", "OK"))
        alert.runModal()
        completionHandler()
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = "Bistre"
        alert.informativeText = message
        alert.addButton(withTitle: L10n.t("确定", "OK"))
        alert.addButton(withTitle: L10n.t("取消", "Cancel"))
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = "Bistre"
        alert.informativeText = prompt
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        input.stringValue = defaultText ?? ""
        alert.accessoryView = input
        alert.addButton(withTitle: L10n.t("确定", "OK"))
        alert.addButton(withTitle: L10n.t("取消", "Cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            completionHandler(input.stringValue)
        } else {
            completionHandler(nil)
        }
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            if isLocalInvokeURL(url) {
                webView.load(navigationAction.request)
            } else {
                NSWorkspace.shared.open(url)
            }
        }
        return nil
    }

    // MARK: - WKNavigationDelegate (External Links & Downloads)
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download)
            return
        }

        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }

        // Allow local InvokeAI, about:blank, data:, blob:
        if isLocalInvokeURL(url) || url.scheme == "about" || url.scheme == "data" || url.scheme == "blob" {
            decisionHandler(.allow)
            return
        }

        // Open external links in default system browser
        if navigationAction.navigationType == .linkActivated {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }

        decisionHandler(.allow)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if !navigationResponse.canShowMIMEType {
            decisionHandler(.download)
            return
        }
        if let http = navigationResponse.response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
           disposition.lowercased().contains("attachment") {
            decisionHandler(.download)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        onDidFinishNavigation?()
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    // MARK: - WKDownloadDelegate
    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        let savePanel = NSSavePanel()
        savePanel.nameFieldStringValue = suggestedFilename
        savePanel.canCreateDirectories = true
        if let dir = ConfigStore.shared.lastExportDirectory,
           FileManager.default.fileExists(atPath: dir) {
            savePanel.directoryURL = URL(fileURLWithPath: dir, isDirectory: true)
        }

        let finish: (NSApplication.ModalResponse) -> Void = { response in
            if response == .OK, let url = savePanel.url {
                ConfigStore.shared.lastExportDirectory = url.deletingLastPathComponent().path
                completionHandler(url)
            } else {
                completionHandler(nil)
            }
        }

        if let win = hostWindow {
            savePanel.beginSheetModal(for: win, completionHandler: finish)
        } else {
            savePanel.begin(completionHandler: finish)
        }
    }

    private func isLocalInvokeURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let configuredHost = ConfigStore.shared.host.lowercased()
        let isLocalHost = (host == "127.0.0.1" || host == "localhost" || host == configuredHost)
        let portMatches = (url.port == ConfigStore.shared.port)
        return isLocalHost && portMatches
    }
}
