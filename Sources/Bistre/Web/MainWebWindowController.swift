import Cocoa
import WebKit

/// Custom WKWebView subclass that strips browser-centric context menu items
/// (Reload, Go Back, Go Forward, etc.) while preserving text editing & Inspector actions.
final class InvokeWebView: WKWebView {
    private static let blockedMenuIdentifiers: Set<String> = [
        "WKMenuItemIdentifierReload",
        "WKMenuItemIdentifierGoBack",
        "WKMenuItemIdentifierGoForward",
        "WKMenuItemIdentifierOpenLinkInNewWindow",
        "WKMenuItemIdentifierOpenFrameInNewWindow",
        "WKMenuItemIdentifierOpenImageInNewWindow",
        "WKMenuItemIdentifierOpenMediaInNewWindow",
        "WKMenuItemIdentifierDownloadLinkedFile"
    ]

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        menu.items.removeAll { item in
            guard let id = item.identifier?.rawValue else { return false }
            return Self.blockedMenuIdentifiers.contains(id)
        }
        // Clean up leading/trailing or duplicate separators left behind
        while let first = menu.items.first, first.isSeparatorItem {
            menu.removeItem(first)
        }
        while let last = menu.items.last, last.isSeparatorItem {
            menu.removeItem(last)
        }
        super.willOpenMenu(menu, with: event)
    }
}

final class MainWebWindowController: NSWindowController, NSWindowDelegate {
    let webView: InvokeWebView
    let bridge = WebViewBridge()

    private var hasLoadedApp = false
    private var currentZoom: CGFloat = CGFloat(ConfigStore.shared.webPageZoom)

    var onWindowDidBecomeKey: (() -> Void)?
    var onZoomChanged: ((Int) -> Void)?

    var currentZoomPercent: Int {
        Int((currentZoom * 100).rounded())
    }

    init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.isElementFullscreenEnabled = true
        config.userContentController.addUserScript(WebViewBridge.blobDownloadUserScript)
        config.userContentController.addUserScript(WebViewBridge.themeSyncUserScript)
        config.userContentController.add(bridge, name: WebViewBridge.messageHandlerName)

        let webView = InvokeWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = false
        webView.setValue(false, forKey: "drawsBackground")
        webView.isInspectable = ConfigStore.shared.webInspectorEnabled
        webView.pageZoom = CGFloat(ConfigStore.shared.webPageZoom)
        self.webView = webView

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1440, height: 920),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Bistre"
        window.minSize = NSSize(width: 960, height: 640)
        window.appearance = NSAppearance(named: ConfigStore.shared.savedThemeIsDark ? .darkAqua : .aqua)
        window.titlebarAppearsTransparent = true
        window.backgroundColor = Self.colorFromHex(ConfigStore.shared.savedThemeHex)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentView = webView

        if !window.setFrameUsingName("BistreMainWindow") {
            window.center()
        }
        window.setFrameAutosaveName("BistreMainWindow")

        super.init(window: window)

        applyTitlebarStyle()

        window.delegate = self
        bridge.hostWindow = window
        bridge.onThemeChanged = { [weak self] color, hex, isDark in
            self?.applyTheme(color: color, hex: hex, isDark: isDark)
        }
        bridge.onDidFinishNavigation = { [weak self] in
            guard let self = self else { return }
            self.webView.pageZoom = self.currentZoom
        }
        webView.uiDelegate = bridge
        webView.navigationDelegate = bridge
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyTitlebarStyle() {
        guard let window = window else { return }
        if ConfigStore.shared.compactTitlebar {
            window.titleVisibility = .hidden
            window.toolbarStyle = .unifiedCompact
        } else {
            window.titleVisibility = .visible
            window.toolbarStyle = .automatic
        }
    }

    private func applyTheme(color: NSColor, hex: String, isDark: Bool) {
        ConfigStore.shared.savedThemeHex = hex
        ConfigStore.shared.savedThemeIsDark = isDark
        window?.backgroundColor = color
        window?.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    }

    private static func colorFromHex(_ hex: String) -> NSColor {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        guard cleaned.count == 6 else {
            return NSColor(calibratedRed: 0.118, green: 0.118, blue: 0.180, alpha: 1.0)
        }
        let r = CGFloat((int >> 16) & 0xFF) / 255.0
        let g = CGFloat((int >> 8) & 0xFF) / 255.0
        let b = CGFloat(int & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    // MARK: - Window Lifecycle (Hide instead of destroying WKWebView)
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        onWindowDidBecomeKey?()
    }

    var isFrontmostVisible: Bool {
        guard let window = window else { return false }
        return NSApp.isActive && window.isVisible && !window.isMiniaturized
    }

    func showAndFocus() {
        guard let window = window else { return }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func toggleVisibility() {
        guard let window = window else { return }
        if window.isVisible && NSApp.isActive {
            window.orderOut(nil)
            NSApp.hide(nil)
        } else {
            showAndFocus()
        }
    }

    // MARK: - Content Control
    func showStartingPage(status: String = "正在启动本地推理引擎…") {
        hasLoadedApp = false
        webView.loadHTMLString(LoadingPageHTML.startingHTML(statusLine: status), baseURL: nil)
    }

    func updateStartingStatus(_ status: String) {
        guard !hasLoadedApp else { return }
        let cleaned = LogRingBuffer.stripANSI(status)
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = try? JSONSerialization.data(withJSONObject: [cleaned]),
              let jsonArray = String(data: data, encoding: .utf8) else { return }
        webView.evaluateJavaScript("var el = document.getElementById('status'); if (el) el.textContent = (\(jsonArray))[0];", completionHandler: nil)
    }

    func showErrorPage(title: String, detail: String, showPreferencesButton: Bool = false) {
        hasLoadedApp = false
        webView.loadHTMLString(
            LoadingPageHTML.errorHTML(title: title, detail: detail, showPreferencesButton: showPreferencesButton),
            baseURL: nil
        )
    }

    func showOnboardingPage(currentPath: String) {
        hasLoadedApp = false
        webView.loadHTMLString(LoadingPageHTML.onboardingHTML(currentPath: currentPath), baseURL: nil)
    }

    func loadInvokeAppIfNeeded(force: Bool = false) {
        if hasLoadedApp && !force {
            return
        }
        hasLoadedApp = true
        webView.pageZoom = currentZoom
        let request = URLRequest(url: ConfigStore.shared.baseURL)
        webView.load(request)
    }

    func reload() {
        if hasLoadedApp {
            webView.reload()
        } else {
            loadInvokeAppIfNeeded(force: true)
        }
    }

    func hardReload() {
        if hasLoadedApp {
            webView.reloadFromOrigin()
        } else {
            loadInvokeAppIfNeeded(force: true)
        }
    }

    func zoomIn() {
        applyZoom(min(2.0, currentZoom + 0.1))
    }

    func zoomOut() {
        applyZoom(max(0.6, currentZoom - 0.1))
    }

    func resetZoom() {
        applyZoom(1.0)
    }

    private func applyZoom(_ zoom: CGFloat) {
        let rounded = (zoom * 10).rounded() / 10
        currentZoom = rounded
        ConfigStore.shared.webPageZoom = Double(rounded)
        webView.pageZoom = rounded
        onZoomChanged?(currentZoomPercent)
    }

    func setWebInspectorEnabled(_ enabled: Bool) {
        webView.isInspectable = enabled
    }
}
