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
    private let containerView = NSView()
    let webView: InvokeWebView
    private var splashWebView: WKWebView?
    let bridge = WebViewBridge()

    private var hasLoadedApp = false
    private var awaitingReveal = false
    private var highestStartProgress: Int = 14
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
        webView.translatesAutoresizingMaskIntoConstraints = false
        self.webView = webView

        containerView.wantsLayer = true
        containerView.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: containerView.topAnchor),
            webView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor)
        ])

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
        window.contentView = containerView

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
            if self.awaitingReveal {
                self.revealWorkspaceFromSplash()
            }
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

    // MARK: - Overlay Splash Management
    private func ensureSplashOverlay() -> WKWebView {
        if let existing = splashWebView {
            existing.alphaValue = 1.0
            return existing
        }
        let cfg = WKWebViewConfiguration()
        let overlay = WKWebView(frame: .zero, configuration: cfg)
        overlay.setValue(false, forKey: "drawsBackground")
        overlay.translatesAutoresizingMaskIntoConstraints = false
        overlay.wantsLayer = true
        overlay.alphaValue = 1.0

        containerView.addSubview(overlay, positioned: .above, relativeTo: webView)
        NSLayoutConstraint.activate([
            overlay.topAnchor.constraint(equalTo: containerView.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            overlay.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: containerView.trailingAnchor)
        ])
        splashWebView = overlay
        return overlay
    }

    private func removeSplashImmediately() {
        awaitingReveal = false
        splashWebView?.removeFromSuperview()
        splashWebView = nil
    }

    private func revealWorkspaceFromSplash() {
        guard awaitingReveal else { return }
        awaitingReveal = false
        guard let overlay = splashWebView else { return }

        overlay.evaluateJavaScript(
            "if (window.__bistreSetProgress) window.__bistreSetProgress(100, null, '');",
            completionHandler: nil
        )

        // Allow React SPA a brief frame to paint its themed root before cross-dissolving the splash
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak self] in
            guard let self = self, let currentOverlay = self.splashWebView, currentOverlay === overlay else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.26
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                currentOverlay.animator().alphaValue = 0.0
            }, completionHandler: { [weak self] in
                guard let self = self, self.splashWebView === currentOverlay else { return }
                currentOverlay.removeFromSuperview()
                self.splashWebView = nil
            })
        }
    }

    // MARK: - Content Control
    func showStartingPage(status: String = L10n.t("正在唤醒本地引擎…", "Waking up local engine…")) {
        hasLoadedApp = false
        awaitingReveal = false
        highestStartProgress = 14
        let overlay = ensureSplashOverlay()
        overlay.loadHTMLString(LoadingPageHTML.startingHTML(stageText: status), baseURL: nil)
    }

    func updateStartingProgress(percent: Int, stageText: String?, rawLog: String) {
        guard let overlay = splashWebView else { return }
        let clamped = max(highestStartProgress, min(98, percent))
        highestStartProgress = clamped
        let cleanedLog = LogRingBuffer.stripANSI(rawLog)
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let payload: [Any] = [clamped, stageText ?? "", cleanedLog]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        overlay.evaluateJavaScript(
            "if (window.__bistreSetProgress) { var p = \(json); window.__bistreSetProgress(p[0], p[1] || null, p[2]); }",
            completionHandler: nil
        )
    }

    func showErrorPage(title: String, detail: String, showPreferencesButton: Bool = false) {
        hasLoadedApp = false
        removeSplashImmediately()
        webView.loadHTMLString(
            LoadingPageHTML.errorHTML(title: title, detail: detail, showPreferencesButton: showPreferencesButton),
            baseURL: nil
        )
    }

    func showOnboardingPage(currentPath: String) {
        hasLoadedApp = false
        removeSplashImmediately()
        webView.loadHTMLString(LoadingPageHTML.onboardingHTML(currentPath: currentPath), baseURL: nil)
    }

    func loadInvokeAppIfNeeded(force: Bool = false) {
        if hasLoadedApp && !force {
            return
        }
        hasLoadedApp = true
        webView.pageZoom = currentZoom

        if splashWebView != nil {
            awaitingReveal = true
            updateStartingProgress(
                percent: 96,
                stageText: L10n.t("画布就绪，正在进入…", "Canvas ready, entering workspace…"),
                rawLog: ""
            )
            // Safety fallback in case didFinish takes unexpectedly long
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                if self?.awaitingReveal == true {
                    self?.revealWorkspaceFromSplash()
                }
            }
        }

        // Load InvokeAI silently behind the splash overlay
        webView.load(URLRequest(url: ConfigStore.shared.baseURL))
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
