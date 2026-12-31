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

    weak var workspace: WKWebView?
    weak var overlay: WKWebView?
    var overlayRole: WebPageRole = .inactive
    var workspaceURL: URL?
    var onQueueSnapshot: ((QueueBusyStatus) -> Void)?
    private var exporting = false

    private func trusted(_ frame: WKFrameInfo) -> Bool {
        guard frame.isMainFrame, let base = workspaceURL, let url = frame.request.url,
              WebPageRole.matchesOrigin(url, base: base) else { return false }
        let origin = frame.securityOrigin
        return origin.protocol == base.scheme && origin.host == base.host && origin.port == base.port
    }

    // MARK: - WKScriptMessageHandler
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == Self.messageHandlerName,
              let body = message.body as? [String: Any],
              let action = body["action"] as? String else { return }

        guard let view = message.webView, message.frameInfo.isMainFrame else { return }
        if view === overlay {
            guard overlayRole.allows(action), view.url?.absoluteString == "about:blank" else { return }
        } else {
            guard view === workspace, trusted(message.frameInfo), WebPageRole.workspace.allows(action) else { return }
        }

        switch action {
        case "queueSnapshot":
            guard let payload = body["queue"] as? [String: Any], payload.count == 3,
                  payload.values.allSatisfy({ $0 is Int }),
                  let data = try? JSONSerialization.data(withJSONObject: ["queue": payload]),
                  let status = HealthMonitor.parseQueueStatus(from: data) else { return }
            onQueueSnapshot?(status)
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
                  let isDark = body["isDark"] as? Bool,
                  WebPageRole.validTheme(hex), [r,g,b].allSatisfy({ (0...1).contains($0) }) else { return }
            let color = NSColor(srgbRed: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1.0)
            onThemeChanged?(color, hex, isDark)
        case "saveBlob":
            guard !exporting else { return }
            if body["tooLarge"] as? Bool == true {
                showExportError(L10n.t("导出超过 64 MiB，请在浏览器中保存。", "Export exceeds 64 MiB. Save in your browser."))
                return
            }
            guard let filename = body["filename"] as? String, filename.utf8.count <= 255,
                  let base64 = body["base64"] as? String, base64.utf8.count <= 89_478_488 else { return }
            exporting = true
            DispatchQueue.global(qos: .userInitiated).async {
                let bytes = Data(base64Encoded: base64)
                DispatchQueue.main.async {
                    guard let bytes, bytes.count <= 64 * 1024 * 1024 else { self.exporting = false; return }
                    self.presentSavePanel(suggestedFilename: (filename as NSString).lastPathComponent, data: bytes)
                }
            }
        default:
            break
        }
    }

    private func showExportError(_ detail: String) {
        let alert = NSAlert()
        alert.messageText = L10n.t("无法导出", "Export Failed")
        alert.informativeText = detail
        alert.runModal()
    }

    private func presentSavePanel(suggestedFilename: String, data: Data) {
        let savePanel = NSSavePanel()
        savePanel.nameFieldStringValue = suggestedFilename
        savePanel.canCreateDirectories = true
        if let dir = ConfigStore.shared.lastExportDirectory {
            savePanel.directoryURL = URL(fileURLWithPath: dir, isDirectory: true)
        }

        let completion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let destURL = savePanel.url else { self.exporting = false; return }
            ConfigStore.shared.lastExportDirectory = destURL.deletingLastPathComponent().path
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { try data.write(to: destURL, options: .atomic) }
                DispatchQueue.main.async {
                    self.exporting = false
                    if case .failure(let error) = result { self.showExportError(error.localizedDescription) }
                }
            }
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
        guard webView === workspace, trusted(frame) else { completionHandler(nil); return }
        let openPanel = NSOpenPanel()
        openPanel.canChooseFiles = true
        openPanel.canChooseDirectories = parameters.allowsDirectories
        openPanel.allowsMultipleSelection = parameters.allowsMultipleSelection
        if let dir = ConfigStore.shared.lastUploadDirectory {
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
        guard webView === workspace, trusted(frame) else { completionHandler(); return }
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
        guard webView === workspace, trusted(frame) else { completionHandler(false); return }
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
        guard webView === workspace, trusted(frame) else { completionHandler(nil); return }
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
        guard webView === workspace, trusted(navigationAction.sourceFrame),
              let url = navigationAction.request.url else { return nil }
        if isLocalInvokeURL(url) { webView.load(navigationAction.request) }
        else if navigationAction.navigationType == .linkActivated, ["https", "http"].contains(url.scheme) {
            NSWorkspace.shared.open(url)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if webView === overlay || (webView === workspace && workspaceURL == nil) {
            decisionHandler(url.absoluteString == "about:blank" && action.targetFrame?.isMainFrame == true ? .allow : .cancel)
            return
        }
        guard webView === workspace else { decisionHandler(.cancel); return }
        if action.shouldPerformDownload && trusted(action.sourceFrame) && (isLocalInvokeURL(url) || url.scheme == "blob") {
            decisionHandler(.download)
        } else if isLocalInvokeURL(url) {
            decisionHandler(.allow)
        } else {
            if action.navigationType == .linkActivated && trusted(action.sourceFrame) && ["https", "http"].contains(url.scheme) {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(.cancel)
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        guard let url = navigationResponse.response.url else { decisionHandler(.cancel); return }
        if webView === overlay || (webView === workspace && workspaceURL == nil) {
            decisionHandler(url.absoluteString == "about:blank" ? .allow : .cancel)
            return
        }
        guard webView === workspace, isLocalInvokeURL(url) else { decisionHandler(.cancel); return }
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
        if webView === workspace, let url = webView.url, isLocalInvokeURL(url) { onDidFinishNavigation?() }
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
        if let dir = ConfigStore.shared.lastExportDirectory {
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
        guard let workspaceURL else { return false }
        return WebPageRole.matchesOrigin(url, base: workspaceURL)
    }
}
