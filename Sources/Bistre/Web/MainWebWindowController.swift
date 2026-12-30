import BistreCore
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
    private var splashContainer: NSView?
    private var splashWebView: WKWebView?
    private var updateToastView: UpdateToastView?
    private var updateToastBottomConstraint: NSLayoutConstraint?
    private var perfToastView: PerformanceToastView?
    private var perfToastBottomConstraint: NSLayoutConstraint?
    let bridge = WebViewBridge()

    private var hasLoadedApp = false
    private var awaitingReveal = false
    private var revealGeneration: UInt64 = 0
    private var highestStartProgress: Int = 14
    private var currentZoom: CGFloat = CGFloat(ConfigStore.shared.webPageZoom)
    private var appliedThemeHex: String = ConfigStore.shared.savedThemeHex
    private var appliedThemeIsDark: Bool = ConfigStore.shared.savedThemeIsDark
    private var didApplyInitialFullScreen = false

    var onWindowDidBecomeKey: (() -> Void)?
    var onZoomChanged: ((Int) -> Void)?

    var currentZoomPercent: Int {
        Int((currentZoom * 100).rounded())
    }

    var isMainWindowVisible: Bool {
        guard let win = window else { return false }
        return win.isVisible && !win.isMiniaturized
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
        webView.wantsLayer = true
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

        if let savedFrameStr = ConfigStore.shared.savedWindowFrame {
            let rect = NSRectFromString(savedFrameStr)
            if rect.width >= 960 && rect.height >= 640 && Self.isRectVisibleOnAnyScreen(rect) {
                window.setFrame(rect, display: false)
            } else if !window.setFrameUsingName("BistreMainWindow") {
                window.center()
            }
        } else if !window.setFrameUsingName("BistreMainWindow") {
            window.center()
        }

        super.init(window: window)
        shouldCascadeWindows = false
        window.setFrameAutosaveName("BistreMainWindow")

        applyTitlebarStyle()

        window.delegate = self
        bridge.hostWindow = window
        bridge.onThemeChanged = { [weak self] color, hex, isDark in
            self?.applyTheme(color: color, hex: hex, isDark: isDark)
        }
        bridge.onDidFinishNavigation = { [weak self] in
            guard let self = self else { return }
            if abs(self.webView.pageZoom - self.currentZoom) > 0.001 {
                self.webView.pageZoom = self.currentZoom
            }
            if self.awaitingReveal {
                self.waitForWorkspaceReady(generation: self.revealGeneration)
            }
        }
        bridge.onWorkspaceReady = { [weak self] gen in
            self?.beginSplashFadeOut(generation: gen)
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
        let hexChanged = hex.caseInsensitiveCompare(appliedThemeHex) != .orderedSame
        let modeChanged = (isDark != appliedThemeIsDark)
        guard hexChanged || modeChanged else { return }

        if hexChanged {
            appliedThemeHex = hex
            ConfigStore.shared.savedThemeHex = hex
            window?.backgroundColor = color
        }
        if modeChanged {
            appliedThemeIsDark = isDark
            ConfigStore.shared.savedThemeIsDark = isDark
            window?.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        }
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
        persistWindowState()
        sender.orderOut(nil)
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) {
        onWindowDidBecomeKey?()
    }

    func windowDidMove(_ notification: Notification) {
        saveNormalWindowFrameIfNeeded()
    }

    func windowDidResize(_ notification: Notification) {
        saveNormalWindowFrameIfNeeded()
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        ConfigStore.shared.savedWindowFullScreen = true
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        ConfigStore.shared.savedWindowFullScreen = false
        saveNormalWindowFrameIfNeeded()
    }

    func persistWindowState() {
        guard let window = window else { return }
        let isFull = window.styleMask.contains(.fullScreen)
        ConfigStore.shared.savedWindowFullScreen = isFull
        if !isFull {
            saveNormalWindowFrameIfNeeded()
        }
    }

    private func saveNormalWindowFrameIfNeeded() {
        guard let window = window, !window.styleMask.contains(.fullScreen) else { return }
        let frame = window.frame
        guard frame.width >= 960 && frame.height >= 640 else { return }
        ConfigStore.shared.savedWindowFrame = NSStringFromRect(frame)
        window.saveFrame(usingName: "BistreMainWindow")
    }

    private static func isRectVisibleOnAnyScreen(_ rect: NSRect) -> Bool {
        NSScreen.screens.contains { screen in
            let intersection = screen.visibleFrame.intersection(rect)
            return intersection.width >= 200 && intersection.height >= 150
        }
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

        if !didApplyInitialFullScreen {
            didApplyInitialFullScreen = true
            if ConfigStore.shared.savedWindowFullScreen && !window.styleMask.contains(.fullScreen) {
                DispatchQueue.main.async {
                    window.toggleFullScreen(nil)
                }
            }
        }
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
        if let existing = splashWebView, let existingContainer = splashContainer {
            existingContainer.isHidden = false
            existingContainer.alphaValue = 1.0
            return existing
        }

        let host = NSView()
        host.translatesAutoresizingMaskIntoConstraints = false
        host.wantsLayer = true
        host.alphaValue = 1.0

        let cfg = WKWebViewConfiguration()
        let overlay = WKWebView(frame: .zero, configuration: cfg)
        overlay.setValue(false, forKey: "drawsBackground")
        overlay.translatesAutoresizingMaskIntoConstraints = false
        overlay.wantsLayer = true

        host.addSubview(overlay)
        containerView.addSubview(host, positioned: .above, relativeTo: webView)
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: containerView.topAnchor),
            host.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            host.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            overlay.topAnchor.constraint(equalTo: host.topAnchor),
            overlay.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            overlay.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            overlay.trailingAnchor.constraint(equalTo: host.trailingAnchor)
        ])
        splashContainer = host
        splashWebView = overlay
        return overlay
    }

    private func removeSplashImmediately() {
        revealGeneration &+= 1
        awaitingReveal = false
        splashWebView?.stopLoading()
        splashContainer?.removeFromSuperview()
        splashWebView = nil
        splashContainer = nil
    }

    /// Probes the underlying InvokeAI React SPA until the workspace DOM is mounted,
    /// styles/fonts settle, and at least 2 animation frames have painted to the GPU surface.
    private func waitForWorkspaceReady(generation: UInt64) {
        guard awaitingReveal, generation == revealGeneration else { return }

        let script = """
        (function(gen) {
            if (window.__bistreReadyProbeGen === gen) return;
            window.__bistreReadyProbeGen = gen;

            var startedAt = Date.now();
            var stableSince = 0;
            var done = false;

            function notify() {
                if (done) return;
                done = true;
                requestAnimationFrame(function() {
                    requestAnimationFrame(function() {
                        if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.invokeNative) {
                            window.webkit.messageHandlers.invokeNative.postMessage({
                                action: 'workspaceReady',
                                gen: gen
                            });
                        }
                    });
                });
            }

            function isWorkspaceMounted() {
                var root = document.getElementById('root') || document.body;
                if (!root || root.childElementCount === 0) return false;
                var rect = root.getBoundingClientRect();
                if (rect.width < 100 || rect.height < 100) return false;
                var nodeCount = root.querySelectorAll('*').length;
                if (nodeCount >= 40) return true;
                // Fallback for non-standard/minimal pages that stay stable for >600ms
                var now = Date.now();
                if (!stableSince) stableSince = now;
                return (now - stableSince) >= 600;
            }

            function check() {
                if (done) return;
                var elapsed = Date.now() - startedAt;
                if (elapsed >= 3200) {
                    notify();
                    return;
                }
                if (isWorkspaceMounted()) {
                    var fontsPending = document.fonts && document.fonts.status === 'loading' && elapsed < 1200;
                    if (!fontsPending) {
                        // Brief settle window so Emotion/Chakra styles & canvas layout finish painting
                        setTimeout(notify, 140);
                        return;
                    }
                }
                setTimeout(check, 80);
            }

            check();
        })(\(generation));
        """

        webView.evaluateJavaScript(script) { [weak self] _, error in
            if error != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    self?.beginSplashFadeOut(generation: generation)
                }
            }
        }
    }

    private func beginSplashFadeOut(generation: UInt64) {
        guard awaitingReveal, generation == revealGeneration else { return }
        awaitingReveal = false
        guard let overlay = splashWebView, let host = splashContainer else { return }

        overlay.evaluateJavaScript(
            "if (window.__bistreSetProgress) window.__bistreSetProgress(100, null, '');",
            completionHandler: nil
        )

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            guard let self = self,
                  self.revealGeneration == generation,
                  let currentHost = self.splashContainer, currentHost === host,
                  let currentOverlay = self.splashWebView, currentOverlay === overlay else { return }

            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.26
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                currentHost.animator().alphaValue = 0.0
            }, completionHandler: { [weak self] in
                guard let self = self,
                      self.splashContainer === currentHost,
                      self.splashWebView === currentOverlay else { return }
                // Hide immediately, then defer WKWebView teardown by a frame to avoid CALayerHost compositor flash
                currentHost.isHidden = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    guard let self = self,
                          self.splashContainer === currentHost,
                          self.splashWebView === currentOverlay else { return }
                    currentOverlay.stopLoading()
                    currentHost.removeFromSuperview()
                    self.splashWebView = nil
                    self.splashContainer = nil
                }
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

    func showInstallProgressPage(
        title: String,
        targetPath: String,
        mirrorLabel: String,
        isResumingVenv: Bool = false
    ) {
        hasLoadedApp = false
        awaitingReveal = false
        highestStartProgress = isResumingVenv ? 28 : 12
        let overlay = ensureSplashOverlay()
        overlay.loadHTMLString(
            LoadingPageHTML.installProgressHTML(
                title: title,
                targetPath: targetPath,
                mirrorLabel: mirrorLabel,
                isResumingVenv: isResumingVenv
            ),
            baseURL: nil
        )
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

    func showErrorPage(
        title: String,
        detail: String,
        showPreferencesButton: Bool = false,
        showResumeInstallButton: Bool = false
    ) {
        hasLoadedApp = false
        removeSplashImmediately()
        webView.loadHTMLString(
            LoadingPageHTML.errorHTML(
                title: title,
                detail: detail,
                showPreferencesButton: showPreferencesButton,
                showResumeInstallButton: showResumeInstallButton
            ),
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
        if abs(webView.pageZoom - currentZoom) > 0.001 {
            webView.pageZoom = currentZoom
        }

        if splashWebView != nil {
            revealGeneration &+= 1
            let gen = revealGeneration
            awaitingReveal = true
            updateStartingProgress(
                percent: 96,
                stageText: L10n.t("画布就绪，正在进入…", "Canvas ready, entering workspace…"),
                rawLog: ""
            )
            // Safety fallback in case didFinish / SPA readiness takes unexpectedly long
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in
                if self?.revealGeneration == gen && self?.awaitingReveal == true {
                    self?.beginSplashFadeOut(generation: gen)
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
        let cacheTypes: Set<String> = [
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeFetchCache,
            WKWebsiteDataTypeOfflineWebApplicationCache,
        ]
        WKWebsiteDataStore.default().removeData(ofTypes: cacheTypes, modifiedSince: .distantPast) { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.hasLoadedApp {
                    self.webView.reloadFromOrigin()
                } else {
                    self.loadInvokeAppIfNeeded(force: true)
                }
            }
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

    // MARK: - In-App Update Toast
    func showUpdateToast(
        title: String,
        subtitle: String,
        actionTitle: String,
        onAction: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) {
        dismissUpdateToast(animated: false)

        let toast = UpdateToastView()
        toast.configure(title: title, subtitle: subtitle, actionTitle: actionTitle)
        toast.onAction = { [weak self] in
            self?.dismissUpdateToast(animated: true)
            onAction()
        }
        toast.onDismiss = { [weak self] in
            self?.dismissUpdateToast(animated: true)
            onDismiss()
        }
        toast.alphaValue = 0

        containerView.addSubview(toast)
        let bottomConstraint = toast.bottomAnchor.constraint(equalTo: containerView.bottomAnchor, constant: -10)
        NSLayoutConstraint.activate([
            toast.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -18),
            bottomConstraint
        ])
        containerView.layoutSubtreeIfNeeded()

        self.updateToastView = toast
        self.updateToastBottomConstraint = bottomConstraint

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            toast.animator().alphaValue = 1.0
            bottomConstraint.animator().constant = -18
        }
    }

    func dismissUpdateToast(animated: Bool = true) {
        guard let toast = updateToastView else { return }
        let bottomConstraint = updateToastBottomConstraint
        updateToastView = nil
        updateToastBottomConstraint = nil

        if !animated {
            toast.removeFromSuperview()
            return
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            toast.animator().alphaValue = 0
            bottomConstraint?.animator().constant = -10
        }, completionHandler: {
            toast.removeFromSuperview()
        })
    }

    // MARK: - In-App Performance Warning Toast
    func showPerformanceWarningToast(
        warning: PerformanceWarning,
        onOpenConfig: @escaping () -> Void,
        onOpenLogs: @escaping () -> Void
    ) {
        if let existing = perfToastView {
            existing.configure(warning: warning)
            existing.onOpenConfig = { [weak self] in
                self?.dismissPerformanceWarningToast(animated: true)
                onOpenConfig()
            }
            existing.onOpenLogs = { [weak self] in
                self?.dismissPerformanceWarningToast(animated: true)
                onOpenLogs()
            }
            return
        }

        let toast = PerformanceToastView()
        toast.configure(warning: warning)
        toast.onOpenConfig = { [weak self] in
            self?.dismissPerformanceWarningToast(animated: true)
            onOpenConfig()
        }
        toast.onOpenLogs = { [weak self] in
            self?.dismissPerformanceWarningToast(animated: true)
            onOpenLogs()
        }
        toast.onDismiss = { [weak self] in
            self?.dismissPerformanceWarningToast(animated: true)
        }
        toast.alphaValue = 0

        let targetOffset: CGFloat = (updateToastView != nil) ? -92 : -18
        let bottomConstraint = toast.bottomAnchor.constraint(equalTo: containerView.bottomAnchor, constant: targetOffset + 18)
        containerView.addSubview(toast)
        NSLayoutConstraint.activate([
            toast.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -18),
            bottomConstraint
        ])
        containerView.layoutSubtreeIfNeeded()

        self.perfToastView = toast
        self.perfToastBottomConstraint = bottomConstraint

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.20
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            toast.animator().alphaValue = 1.0
            bottomConstraint.animator().constant = targetOffset
        }
    }

    func dismissPerformanceWarningToast(animated: Bool = true) {
        guard let toast = perfToastView else { return }
        let bottomConstraint = perfToastBottomConstraint
        perfToastView = nil
        perfToastBottomConstraint = nil

        if !animated {
            toast.removeFromSuperview()
            return
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            toast.animator().alphaValue = 0
            bottomConstraint?.animator().constant = -10
        }, completionHandler: {
            toast.removeFromSuperview()
        })
    }
}
