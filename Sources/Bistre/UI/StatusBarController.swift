import BistreCore
import Cocoa

final class StatusBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let statusMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let resourceMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let memoryView = MemoryStatusMenuView(frame: NSRect(x: 0, y: 0, width: 276, height: 50))
    private let lanURLMenuItem = NSMenuItem(title: "", action: #selector(handleCopyLAN), keyEquivalent: "")
    private let updateBannerMenuItem = NSMenuItem(title: "", action: #selector(handleOpenPendingUpdate), keyEquivalent: "")
    private let toggleMenuItem = NSMenuItem(title: "", action: #selector(handleToggle), keyEquivalent: "")
    private weak var restartMenuItem: NSMenuItem?
    private weak var checkInvokeMenuItem: NSMenuItem?
    private weak var checkBistreMenuItem: NSMenuItem?

    private var serviceState: ServiceState = .idle
    private var queueState: QueueActivityState = .idle
    private var lastSnapshot: ResourceSnapshot?
    private var lastLANURL: String?
    private var lastResidentModels: [ResidentModelInfo] = []
    private var lastStepProgress: StepProgressSnapshot?
    private var pendingBistreUpdate: AvailableUpdate?
    private var pendingInvokeUpdate: AvailableUpdate?

    // Lightweight low-frequency breathing timer (only runs during starting/stopping/busy)
    private var pulseTimer: Timer?
    private var pulseFrameIndex: Int = 0
    private var cachedBreathingKey: String = ""
    private var cachedBreathingFrames: [NSImage] = []
    private static let breathingFrameCount = 12

    var onMenuWillOpen: (() -> Void)?

    var onOpenMainWindow: (() -> Void)?
    var onOpenInBrowser: (() -> Void)?
    var onOpenConsole: (() -> Void)?
    var onOpenTerminal: (() -> Void)?
    var onToggleService: (() -> Void)?
    var onRestartService: (() -> Void)?
    var onOpenRootDir: (() -> Void)?
    var onOpenOutputsDir: (() -> Void)?
    var onCopyLANURL: (() -> Void)?
    var onOpenPreferences: (() -> Void)?
    var onCheckInvokeUpdates: (() -> Void)?
    var onCheckUpdates: (() -> Void)?
    var onOpenPendingUpdate: ((UpdateTarget?) -> Void)?
    var onShowAbout: (() -> Void)?
    var onQuit: (() -> Void)?

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        setupButton()
        rebuildMenu()
    }

    deinit {
        pulseTimer?.invalidate()
    }

    private func setupButton() {
        guard let button = statusItem.button else { return }
        button.title = ""
        button.imagePosition = .imageOnly
        button.image = makeStatusIcon(dotAlpha: 1.0)
        button.toolTip = nil
    }

    func rebuildMenu() {
        // Detach reused NSMenuItem properties from the previous NSMenu before inserting into a new NSMenu;
        // otherwise AppKit throws NSInternalInconsistencyException ("Item already in another menu").
        statusItem.menu?.removeAllItems()
        for reused in [statusMenuItem, resourceMenuItem, lanURLMenuItem, updateBannerMenuItem, toggleMenuItem] {
            reused.menu?.removeItem(reused)
        }

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self

        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        resourceMenuItem.view = memoryView
        resourceMenuItem.isHidden = true
        menu.addItem(resourceMenuItem)

        lanURLMenuItem.target = self
        lanURLMenuItem.isHidden = true
        menu.addItem(lanURLMenuItem)

        updateBannerMenuItem.target = self
        updateBannerMenuItem.isHidden = true
        menu.addItem(updateBannerMenuItem)

        menu.addItem(.separator())

        menu.addItem(makeItem(L10n.t("显示主窗口", "Show Main Window"), action: #selector(handleOpenMain), key: "1"))
        menu.addItem(makeItem(L10n.t("日志与控制台", "Logs & Console"), action: #selector(handleOpenConsole), key: "l"))
        menu.addItem(.separator())

        toggleMenuItem.target = self
        menu.addItem(toggleMenuItem)
        let restart = makeItem(L10n.t("重启 InvokeAI", "Restart InvokeAI"), action: #selector(handleRestart), key: "")
        menu.addItem(restart)
        restartMenuItem = restart
        menu.addItem(.separator())

        // Collapsible submenu for lower-frequency utilities & update checks
        let toolsItem = NSMenuItem(title: L10n.t("工具与更新", "Tools & Updates"), action: nil, keyEquivalent: "")
        let toolsMenu = NSMenu(title: toolsItem.title)
        toolsMenu.addItem(makeItem(L10n.t("打开输出目录", "Open Outputs Folder"), action: #selector(handleOpenOutputs), key: ""))
        toolsMenu.addItem(makeItem(L10n.t("打开 InvokeAI 目录", "Open InvokeAI Folder"), action: #selector(handleOpenRoot), key: ""))
        toolsMenu.addItem(makeItem(L10n.t("在默认浏览器中打开", "Open in Default Browser"), action: #selector(handleOpenBrowser), key: ""))
        toolsMenu.addItem(makeItem(L10n.t("打开交互终端", "Open Interactive Terminal"), action: #selector(handleOpenTerminal), key: "t"))
        toolsMenu.addItem(.separator())
        let invokeUpdateItem = makeItem(L10n.t("检查 InvokeAI 更新…", "Check InvokeAI Updates…"), action: #selector(handleCheckInvokeUpdates), key: "")
        let bistreUpdateItem = makeItem(L10n.t("检查 Bistre 更新…", "Check Bistre Updates…"), action: #selector(handleCheckUpdates), key: "")
        checkInvokeMenuItem = invokeUpdateItem
        checkBistreMenuItem = bistreUpdateItem
        toolsMenu.addItem(invokeUpdateItem)
        toolsMenu.addItem(bistreUpdateItem)
        toolsMenu.addItem(.separator())
        toolsMenu.addItem(makeItem(L10n.t("关于 Bistre…", "About Bistre…"), action: #selector(handleShowAbout), key: ""))
        toolsItem.submenu = toolsMenu
        menu.addItem(toolsItem)

        menu.addItem(makeItem(L10n.t("偏好设置…", "Settings…"), action: #selector(handleOpenPrefs), key: ","))
        menu.addItem(makeItem(L10n.t("退出 Bistre", "Quit Bistre"), action: #selector(handleQuit), key: "q"))

        statusItem.menu = menu
        updateState(service: serviceState, queue: queueState, stepProgress: lastStepProgress)
        updateMetrics(snapshot: lastSnapshot, lanURL: lastLANURL, residentModels: lastResidentModels)
        updatePendingUpdates(bistre: pendingBistreUpdate, invoke: pendingInvokeUpdate)
    }

    private var showingMenu = false
    private var renderedSignal: SignalStyle?

    func menuWillOpen(_ menu: NSMenu) {
        showingMenu = true
        updateState(service: serviceState, queue: queueState, stepProgress: lastStepProgress)
        updateMetrics(snapshot: lastSnapshot, lanURL: lastLANURL, residentModels: lastResidentModels)
        onMenuWillOpen?()
    }

    func menuDidClose(_ menu: NSMenu) { showingMenu = false }

    func updateStep(_ step: StepProgressSnapshot) {
        guard step != lastStepProgress else { return }
        lastStepProgress = step
        if showingMenu { statusMenuItem.title = statusSummary(service: serviceState, queue: queueState, stepProgress: step) }
    }

    private func makeItem(_ title: String, action: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    func updateState(service: ServiceState, queue: QueueActivityState, stepProgress: StepProgressSnapshot? = nil) {
        self.serviceState = service
        self.queueState = queue
        self.lastStepProgress = stepProgress

        let signal = currentSignalStyle()
        if renderedSignal != signal {
            renderedSignal = signal
            updateBreathingTimer()
            if pulseTimer != nil { renderCachedBreathingFrame() } else { renderIcon(dotAlpha: 1.0) }
        }
        let summary = statusSummary(service: service, queue: queue, stepProgress: nil)
        statusItem.button?.setAccessibilityLabel("Bistre · " + summary)
        statusItem.button?.toolTip = summary
        guard showingMenu else { return }
        statusMenuItem.title = statusSummary(service: service, queue: queue, stepProgress: stepProgress)

        restartMenuItem?.isHidden = !service.isHealthy
        switch service {
        case .idle, .crashed, .portConflict:
            toggleMenuItem.title = L10n.t("启动 InvokeAI", "Start InvokeAI")
            toggleMenuItem.isEnabled = true
        case .stopping:
            toggleMenuItem.title = L10n.t("正在停止…", "Stopping…")
            toggleMenuItem.isEnabled = false
        case .starting, .running, .externalAttached:
            toggleMenuItem.title = L10n.t("停止 InvokeAI", "Stop InvokeAI")
            toggleMenuItem.isEnabled = true
        }

    }

    func updateMetrics(snapshot: ResourceSnapshot?, lanURL: String?, residentModels: [ResidentModelInfo] = []) {
        self.lastSnapshot = snapshot
        self.lastLANURL = lanURL
        self.lastResidentModels = residentModels
        guard showingMenu else { return }

        if let snap = snapshot, snap.totalPhysicalBytes > 0 {
            let isBusy: Bool
            if case .busy = queueState { isBusy = true } else { isBusy = false }
            memoryView.update(snapshot: snap, residentModels: residentModels, isQueueBusy: isBusy)
            resourceMenuItem.isHidden = false
        } else {
            resourceMenuItem.isHidden = true
        }

        if let lan = lanURL, serviceState.isHealthy {
            lanURLMenuItem.title = L10n.t("局域网：\(lan)（点击复制）", "LAN: \(lan) (Copy)")
            lanURLMenuItem.isHidden = false
        } else {
            lanURLMenuItem.isHidden = true
        }
    }

    func updatePendingUpdates(bistre: AvailableUpdate?, invoke: AvailableUpdate?) {
        self.pendingBistreUpdate = bistre
        self.pendingInvokeUpdate = invoke

        if let inv = invoke {
            checkInvokeMenuItem?.title = L10n.t(
                "检查 InvokeAI 更新… (新版本 v\(inv.latestVersion))",
                "Check InvokeAI Updates… (v\(inv.latestVersion))"
            )
        } else {
            checkInvokeMenuItem?.title = L10n.t("检查 InvokeAI 更新…", "Check InvokeAI Updates…")
        }

        if let b = bistre {
            checkBistreMenuItem?.title = L10n.t(
                "检查 Bistre 更新… (新版本 v\(b.latestVersion))",
                "Check Bistre Updates… (v\(b.latestVersion))"
            )
        } else {
            checkBistreMenuItem?.title = L10n.t("检查 Bistre 更新…", "Check Bistre Updates…")
        }

        if let b = bistre, let inv = invoke {
            updateBannerMenuItem.title = L10n.t(
                "新版本可用：Bistre v\(b.latestVersion) · InvokeAI v\(inv.latestVersion)…",
                "Updates Available: Bistre v\(b.latestVersion) · InvokeAI v\(inv.latestVersion)…"
            )
            updateBannerMenuItem.isHidden = false
        } else if let b = bistre {
            updateBannerMenuItem.title = L10n.t(
                "发现新版本：Bistre v\(b.latestVersion)…",
                "Update Available: Bistre v\(b.latestVersion)…"
            )
            updateBannerMenuItem.isHidden = false
        } else if let inv = invoke {
            updateBannerMenuItem.title = L10n.t(
                "发现新版本：InvokeAI v\(inv.latestVersion)…",
                "Update Available: InvokeAI v\(inv.latestVersion)…"
            )
            updateBannerMenuItem.isHidden = false
        } else {
            updateBannerMenuItem.isHidden = true
        }
    }

    private func statusSummary(service: ServiceState, queue: QueueActivityState, stepProgress: StepProgressSnapshot?) -> String {
        if service.isHealthy, case .busy = queue, let step = stepProgress {
            return L10n.t("生图中 · \(step.compactBadge)", "Generating · \(step.compactBadge)")
        }
        if service.isHealthy, let queueText = queue.statusLabel {
            return queueText
        }
        return service.statusDescription
    }

    // MARK: - Signal Dot Spec
    private struct SignalStyle: Equatable {
        let dimmedFrame: Bool
        let dotColor: NSColor?
        let shouldBreathe: Bool
    }

    private func currentSignalStyle() -> SignalStyle {
        switch serviceState {
        case .idle:
            // 1. Stopped: 42% translucent frame, no dot
            return SignalStyle(dimmedFrame: true, dotColor: nil, shouldBreathe: false)
        case .starting, .stopping:
            // 2. Starting/Stopping: solid frame + amber dot (slow breathing)
            return SignalStyle(dimmedFrame: false, dotColor: NSColor.systemOrange, shouldBreathe: true)
        case .crashed, .portConflict:
            // 6. Error/Conflict: solid frame + coral red dot (steady)
            return SignalStyle(dimmedFrame: false, dotColor: NSColor.systemRed, shouldBreathe: false)
        case .running, .externalAttached:
            switch queueState {
            case .busy:
                // 4. Generating: solid frame + sky blue dot (slow breathing)
                return SignalStyle(
                    dimmedFrame: false,
                    dotColor: NSColor(srgbRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0),
                    shouldBreathe: true
                )
            case .completedUnread:
                // 5. Completed unread: solid frame + Bistre caramel gold dot (steady)
                return SignalStyle(
                    dimmedFrame: false,
                    dotColor: NSColor(srgbRed: 0.78, green: 0.51, blue: 0.30, alpha: 1.0),
                    shouldBreathe: false
                )
            case .unknown:
                return SignalStyle(dimmedFrame: false, dotColor: .systemOrange, shouldBreathe: false)
            case .idle:
                // 3. Running idle: solid frame + Apple green dot (steady)
                return SignalStyle(dimmedFrame: false, dotColor: NSColor.systemGreen, shouldBreathe: false)
            }
        }
    }

    private func updateBreathingTimer() {
        let needsBreath = currentSignalStyle().shouldBreathe && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if needsBreath && pulseTimer == nil {
            pulseFrameIndex = 0
            let timer = Timer.scheduledTimer(withTimeInterval: 0.13, repeats: true) { [weak self] _ in
                guard let self = self else { return }
                self.renderCachedBreathingFrame()
            }
            timer.tolerance = 0.03
            pulseTimer = timer
        } else if !needsBreath && pulseTimer != nil {
            pulseTimer?.invalidate()
            pulseTimer = nil
            pulseFrameIndex = 0
            cachedBreathingFrames.removeAll()
            cachedBreathingKey = ""
        }
    }

    private func renderCachedBreathingFrame() {
        let isDark = statusItem.button?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let key = "\(serviceState.isHealthy)-\(isDark)"
        if cachedBreathingKey != key || cachedBreathingFrames.count != Self.breathingFrameCount {
            cachedBreathingKey = key
            cachedBreathingFrames = (0..<Self.breathingFrameCount).map { idx in
                let phase = (Double(idx) / Double(Self.breathingFrameCount)) * 2.0 * .pi
                let alpha = CGFloat(0.69 + 0.31 * cos(phase))
                return makeStatusIcon(dotAlpha: alpha)
            }
        }
        statusItem.button?.image = cachedBreathingFrames[pulseFrameIndex % Self.breathingFrameCount]
        pulseFrameIndex = (pulseFrameIndex + 1) % Self.breathingFrameCount
    }

    private func renderIcon(dotAlpha: CGFloat) {
        statusItem.button?.image = makeStatusIcon(dotAlpha: dotAlpha)
    }

    private func makeStatusIcon(dotAlpha: CGFloat) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let style = currentSignalStyle()

        let image = NSImage(size: size, flipped: true) { _ in
            let fg: NSColor = style.dimmedFrame
                ? NSColor.labelColor.withAlphaComponent(0.42)
                : NSColor.labelColor

            // Calligraphic Ensō Ring with pronounced stroke-weight taper embracing the 45° signal dot
            // Optical vertical centering: compensate for thicker top-left stroke vs bottom-right gap
            let center = NSPoint(x: 8.7, y: 9.4)
            let midR: CGFloat = 5.75
            let steps = 64
            let startDeg: Double = 74.0
            let endDeg: Double = 376.0 // 58° gap centered cleanly at 45° (bottom-right)

            var outerPts: [NSPoint] = []
            var innerPts: [NSPoint] = []
            outerPts.reserveCapacity(steps + 1)
            innerPts.reserveCapacity(steps + 1)

            for i in 0...steps {
                let frac = Double(i) / Double(steps)
                let rad = (startDeg + (endDeg - startDeg) * frac) * .pi / 180.0
                let pressure = pow(sin(frac * .pi), 0.92)
                let halfW = CGFloat(0.24 + 1.06 * pressure)
                let cosR = CGFloat(cos(rad))
                let sinR = CGFloat(sin(rad))
                outerPts.append(NSPoint(x: center.x + (midR + halfW) * cosR, y: center.y + (midR + halfW) * sinR))
                innerPts.append(NSPoint(x: center.x + (midR - halfW) * cosR, y: center.y + (midR - halfW) * sinR))
            }

            let enso = NSBezierPath()
            enso.move(to: outerPts[0])
            for pt in outerPts.dropFirst() { enso.line(to: pt) }
            for pt in innerPts.reversed() { enso.line(to: pt) }
            enso.close()
            fg.setFill()
            enso.fill()

            let echo = NSBezierPath()
            echo.move(to: NSPoint(x: 7, y: 12.7))
            echo.curve(to: NSPoint(x: 12.4, y: 7.5),
                       controlPoint1: NSPoint(x: 3.1, y: 8.3),
                       controlPoint2: NSPoint(x: 8.6, y: 3.6))
            echo.curve(to: NSPoint(x: 7, y: 12.7),
                       controlPoint1: NSPoint(x: 9.1, y: 6.3),
                       controlPoint2: NSPoint(x: 6, y: 9.1))
            echo.fill()

            if let dotColor = style.dotColor {
                // Signal dot rests naturally inside the 45° Ensō gap
                let dotRect = NSRect(x: 11.9, y: 12.6, width: 4.1, height: 4.1)
                dotColor.withAlphaComponent(dotAlpha).setFill()
                NSBezierPath(ovalIn: dotRect).fill()
            }

            return true
        }

        image.isTemplate = (style.dotColor == nil)
        return image
    }

    @objc private func handleOpenMain() { onOpenMainWindow?() }
    @objc private func handleOpenBrowser() { onOpenInBrowser?() }
    @objc private func handleOpenConsole() { onOpenConsole?() }
    @objc private func handleOpenTerminal() { onOpenTerminal?() }
    @objc private func handleToggle() { onToggleService?() }
    @objc private func handleRestart() { onRestartService?() }
    @objc private func handleOpenRoot() { onOpenRootDir?() }
    @objc private func handleOpenOutputs() { onOpenOutputsDir?() }
    @objc private func handleCopyLAN() { onCopyLANURL?() }
    @objc private func handleOpenPrefs() { onOpenPreferences?() }
    @objc private func handleCheckInvokeUpdates() { onCheckInvokeUpdates?() }
    @objc private func handleCheckUpdates() { onCheckUpdates?() }
    @objc private func handleOpenPendingUpdate() {
        if pendingBistreUpdate != nil && pendingInvokeUpdate != nil {
            onOpenPendingUpdate?(nil)
        } else if pendingBistreUpdate != nil {
            onOpenPendingUpdate?(.bistre)
        } else if pendingInvokeUpdate != nil {
            onOpenPendingUpdate?(.invokeAI)
        }
    }
    @objc private func handleShowAbout() { onShowAbout?() }
    @objc private func handleQuit() { onQuit?() }
}

// MARK: - Minimalist Native Memory Progress View for Menu Bar
private final class MemoryStatusMenuView: NSView {
    private var snapshot: ResourceSnapshot?

    private let primaryLabel = NSTextField(labelWithString: "")
    private let totalLabel = NSTextField(labelWithString: "")
    private let pressureDot = NSView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private let barView = SegmentedMemoryBarView()
    private let modelsLabel = NSTextField(labelWithString: "")
    private let swapWarningDot = NSView()
    private let swapWarningLabel = NSTextField(labelWithString: "")
    private var statusLeadingWithDot: NSLayoutConstraint?
    private var statusLeadingNoDot: NSLayoutConstraint?
    private var swapTopToModels: NSLayoutConstraint?
    private var swapTopToStatus: NSLayoutConstraint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        autoresizingMask = [.width]

        primaryLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        primaryLabel.textColor = .labelColor
        primaryLabel.translatesAutoresizingMaskIntoConstraints = false

        totalLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        totalLabel.textColor = .secondaryLabelColor
        totalLabel.alignment = .right
        totalLabel.translatesAutoresizingMaskIntoConstraints = false

        barView.translatesAutoresizingMaskIntoConstraints = false

        pressureDot.wantsLayer = true
        pressureDot.layer?.cornerRadius = 3
        pressureDot.translatesAutoresizingMaskIntoConstraints = false
        pressureDot.isHidden = true

        statusLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        detailLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        detailLabel.textColor = .tertiaryLabelColor
        detailLabel.alignment = .right
        detailLabel.translatesAutoresizingMaskIntoConstraints = false

        modelsLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
        modelsLabel.textColor = .secondaryLabelColor
        modelsLabel.lineBreakMode = .byTruncatingTail
        modelsLabel.translatesAutoresizingMaskIntoConstraints = false
        modelsLabel.isHidden = true

        swapWarningDot.wantsLayer = true
        swapWarningDot.layer?.cornerRadius = 3
        swapWarningDot.layer?.backgroundColor = NSColor.systemRed.cgColor
        swapWarningDot.translatesAutoresizingMaskIntoConstraints = false
        swapWarningDot.isHidden = true

        swapWarningLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        swapWarningLabel.textColor = .systemOrange
        swapWarningLabel.lineBreakMode = .byTruncatingTail
        swapWarningLabel.translatesAutoresizingMaskIntoConstraints = false
        swapWarningLabel.isHidden = true

        addSubview(primaryLabel)
        addSubview(totalLabel)
        addSubview(barView)
        addSubview(pressureDot)
        addSubview(statusLabel)
        addSubview(detailLabel)
        addSubview(modelsLabel)
        addSubview(swapWarningDot)
        addSubview(swapWarningLabel)

        let withDot = statusLabel.leadingAnchor.constraint(equalTo: pressureDot.trailingAnchor, constant: 5)
        let noDot = statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14)
        self.statusLeadingWithDot = withDot
        self.statusLeadingNoDot = noDot

        let swapToModels = swapWarningLabel.topAnchor.constraint(equalTo: modelsLabel.bottomAnchor, constant: 4)
        let swapToStatus = swapWarningLabel.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 4)
        self.swapTopToModels = swapToModels
        self.swapTopToStatus = swapToStatus

        NSLayoutConstraint.activate([
            primaryLabel.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            primaryLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),

            totalLabel.centerYAnchor.constraint(equalTo: primaryLabel.centerYAnchor),
            totalLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            totalLabel.leadingAnchor.constraint(greaterThanOrEqualTo: primaryLabel.trailingAnchor, constant: 8),

            barView.topAnchor.constraint(equalTo: primaryLabel.bottomAnchor, constant: 5),
            barView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            barView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            barView.heightAnchor.constraint(equalToConstant: 5),

            pressureDot.centerYAnchor.constraint(equalTo: statusLabel.centerYAnchor),
            pressureDot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            pressureDot.widthAnchor.constraint(equalToConstant: 6),
            pressureDot.heightAnchor.constraint(equalToConstant: 6),

            statusLabel.topAnchor.constraint(equalTo: barView.bottomAnchor, constant: 4),
            noDot,

            detailLabel.centerYAnchor.constraint(equalTo: statusLabel.centerYAnchor),
            detailLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            detailLabel.leadingAnchor.constraint(greaterThanOrEqualTo: statusLabel.trailingAnchor, constant: 8),

            modelsLabel.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 4),
            modelsLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            modelsLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),

            swapWarningDot.centerYAnchor.constraint(equalTo: swapWarningLabel.centerYAnchor),
            swapWarningDot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            swapWarningDot.widthAnchor.constraint(equalToConstant: 6),
            swapWarningDot.heightAnchor.constraint(equalToConstant: 6),

            swapWarningLabel.leadingAnchor.constraint(equalTo: swapWarningDot.trailingAnchor, constant: 5),
            swapWarningLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            swapToStatus
        ])
    }

    func update(snapshot: ResourceSnapshot, residentModels: [ResidentModelInfo], isQueueBusy: Bool = false) {
        self.snapshot = snapshot
        let total = max(1, snapshot.totalPhysicalBytes)
        let backend = min(snapshot.backendBytes ?? 0, total)
        let sysUsed = min(max(snapshot.systemUsedBytes, backend), total)
        let otherUsed = sysUsed > backend ? (sysUsed - backend) : 0

        if let b = snapshot.backendBytes {
            primaryLabel.stringValue = "InvokeAI \(ResourceMetrics.formatBytes(b))"
        } else {
            primaryLabel.stringValue = L10n.t("系统内存", "System Memory")
        }

        let usedStr = ResourceMetrics.formatBytes(sysUsed)
        let totalStr = ResourceMetrics.formatGBCompact(total)
        totalLabel.stringValue = "\(usedStr) / \(totalStr)"

        statusLabel.stringValue = snapshot.pressure.label
        switch snapshot.pressure {
        case .normal:
            pressureDot.isHidden = true
            statusLeadingWithDot?.isActive = false
            statusLeadingNoDot?.isActive = true
            statusLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
            statusLabel.textColor = .secondaryLabelColor
        case .warning:
            pressureDot.isHidden = false
            pressureDot.layer?.backgroundColor = NSColor.systemOrange.cgColor
            statusLeadingNoDot?.isActive = false
            statusLeadingWithDot?.isActive = true
            statusLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
            statusLabel.textColor = .labelColor
        case .critical:
            pressureDot.isHidden = false
            pressureDot.layer?.backgroundColor = NSColor.systemRed.cgColor
            statusLeadingNoDot?.isActive = false
            statusLeadingWithDot?.isActive = true
            statusLabel.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
            statusLabel.textColor = .labelColor
        }

        var detailParts: [String] = []
        if let peak = snapshot.peakBackendBytes, snapshot.backendBytes != nil {
            detailParts.append(L10n.t("采样峰值 \(ResourceMetrics.formatBytes(peak))", "Sampled peak \(ResourceMetrics.formatBytes(peak))"))
        }
        if snapshot.caffeinateActive {
            detailParts.append(L10n.t("防休眠", "Awake"))
        }
        detailLabel.stringValue = detailParts.joined(separator: " · ")

        barView.update(
            otherFraction: CGFloat(Double(otherUsed) / Double(total)),
            backendFraction: CGFloat(Double(backend) / Double(total)),
            pressure: snapshot.pressure
        )

        let showModels = !residentModels.isEmpty
        if showModels {
            let summary = residentModels.prefix(2)
                .map { "\($0.displayName) (\($0.formattedSize))" }
                .joined(separator: " · ")
            modelsLabel.stringValue = L10n.t("最近加载：\(summary)", "Recent: \(summary)")
            modelsLabel.toolTip = residentModels.prefix(2).map {
                L10n.t("\($0.displayName) · 总大小 \($0.formattedSize) · 加载时设备占用 \($0.formattedDeviceSize)",
                       "\($0.displayName) · Total \($0.formattedSize) · Device at load \($0.formattedDeviceSize)")
            }.joined(separator: "\n")
            modelsLabel.isHidden = false
        } else {
            modelsLabel.isHidden = true
        }

        let showSwap = snapshot.isSwapActivelyPressured || (isQueueBusy && snapshot.isSwapHigh)
        if showSwap {
            let swapStr = ResourceMetrics.formatBytes(snapshot.swapUsedBytes)
            swapWarningLabel.stringValue = L10n.t(
                "Swap 已用 \(swapStr) · \(snapshot.pressure.label)",
                "Swap used \(swapStr) · \(snapshot.pressure.label)"
            )
            swapWarningLabel.textColor = snapshot.pressure == .normal ? .secondaryLabelColor : .systemOrange
            swapWarningDot.layer?.backgroundColor = swapWarningLabel.textColor?.cgColor
            swapWarningLabel.isHidden = false
            swapWarningDot.isHidden = false
            swapTopToModels?.isActive = showModels
            swapTopToStatus?.isActive = !showModels
        } else {
            swapWarningLabel.isHidden = true
            swapWarningDot.isHidden = true
        }

        var targetHeight: CGFloat = 48
        if showModels { targetHeight += 18 }
        if showSwap { targetHeight += 18 }
        if abs(frame.size.height - targetHeight) > 0.5 {
            frame = NSRect(x: 0, y: 0, width: max(frame.size.width, 272), height: targetHeight)
        }
    }
}

private final class SegmentedMemoryBarView: NSView {
    private var otherFraction: CGFloat = 0
    private var backendFraction: CGFloat = 0
    private var pressure: MemoryPressureLevel = .normal

    func update(otherFraction: CGFloat, backendFraction: CGFloat, pressure: MemoryPressureLevel) {
        self.otherFraction = max(0, min(1, otherFraction))
        self.backendFraction = max(0, min(1 - self.otherFraction, backendFraction))
        self.pressure = pressure
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2.0
        let clipPath = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        clipPath.addClip()

        // Track background
        NSColor.labelColor.withAlphaComponent(0.10).setFill()
        bounds.fill()

        // Other system memory segment
        let otherWidth = bounds.width * otherFraction
        if otherWidth > 0.5 {
            NSColor.secondaryLabelColor.withAlphaComponent(0.35).setFill()
            NSRect(x: 0, y: 0, width: otherWidth, height: bounds.height).fill()
        }

        // InvokeAI footprint segment (Bistre caramel / amber / coral red)
        let backendWidth = bounds.width * backendFraction
        if backendWidth > 0.5 {
            let accent: NSColor
            switch pressure {
            case .normal:
                accent = NSColor(srgbRed: 0.78, green: 0.51, blue: 0.30, alpha: 1.0)
            case .warning:
                accent = .systemOrange
            case .critical:
                accent = .systemRed
            }
            accent.setFill()
            NSRect(x: otherWidth, y: 0, width: backendWidth, height: bounds.height).fill()
        }
    }
}
