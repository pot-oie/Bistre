import BistreCore
import Cocoa

final class PreferencesWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {
    private let segmentedControl = NSSegmentedControl(labels: ["", "", ""], trackingMode: .selectOne, target: nil, action: nil)
    private let generalTabView = NSStackView()
    private let engineTabView = NSStackView()
    private let advancedTabView = NSStackView()

    // General tab
    private let langLabel = NSTextField(labelWithString: "")
    private let languagePopup = NSPopUpButton()
    private let termLabel = NSTextField(labelWithString: "")
    private let terminalPopup = NSPopUpButton()
    private let compactTitlebarCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let globalHotkeyCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let preventSleepCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let smartQuitCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let autoCheckUpdatesCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let launchAtLoginCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)

    // Backend & Network tab
    private let rootLabel = NSTextField(labelWithString: "")
    private let rootPathField = NSTextField()
    private let browseBtn = NSButton(title: "", target: nil, action: nil)
    private let rootValidationLabel = NSTextField(labelWithString: "")
    private let portLabel = NSTextField(labelWithString: "")
    private let portField = NSTextField()
    private let lanAccessCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let pypiLabel = NSTextField(labelWithString: "")
    private let pypiPopup = NSPopUpButton()
    private let customPyPIRow = NSStackView()
    private let customPyPIField = NSTextField()
    private let hfLabel = NSTextField(labelWithString: "")
    private let hfPopup = NSPopUpButton()
    private let customHFRow = NSStackView()
    private let customHFField = NSTextField()
    private let proxyLabel = NSTextField(labelWithString: "")
    private let downloadProxyField = NSTextField()
    private let detectProxyBtn = NSButton(title: "", target: nil, action: nil)
    private let networkHintLabel = NSTextField(wrappingLabelWithString: "")
    private let restartNoteLabel = NSTextField(labelWithString: "")

    // Advanced tab
    private let argsLabel = NSTextField(labelWithString: "")
    private let extraArgsField = NSTextField()
    private let inspectorCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let logDirLabel = NSTextField(labelWithString: "")
    private let logPathDisplay = NSTextField(labelWithString: "")
    private let openLogDirBtn = NSButton(title: "", target: nil, action: nil)

    // Footer
    private let cancelBtn = NSButton(title: "", target: nil, action: nil)
    private let saveButton = NSButton(title: "", target: nil, action: nil)

    private let panelWidth: CGFloat = 532
    private let labelWidth: CGFloat = 114
    private var selectedTabIndex: Int = 0

    var onSettingsChanged: ((Bool) -> Void)?
    var onShowAbout: (() -> Void)? // parameter: needsBackendRestart

    init() {
        let panel = NonactivatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 532, height: 344),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = L10n.t("Bistre 偏好设置", "Bistre Settings")
        panel.center()
        super.init(window: panel)
        panel.delegate = self
        setupUI()
        refreshLocalization()
        loadValues()
        selectTab(0)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        func styleLabel(_ lbl: NSTextField) {
            lbl.alignment = .right
            lbl.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true
        }
        [langLabel, termLabel, rootLabel, portLabel, pypiLabel, hfLabel, proxyLabel, argsLabel, logDirLabel].forEach(styleLabel)

        func makeSeparator() -> NSBox {
            let sep = NSBox()
            sep.boxType = .separator
            sep.translatesAutoresizingMaskIntoConstraints = false
            sep.widthAnchor.constraint(equalToConstant: panelWidth - 48).isActive = true
            return sep
        }

        // Top segmented control
        segmentedControl.segmentStyle = .automatic
        segmentedControl.selectedSegment = 0
        segmentedControl.target = self
        segmentedControl.action = #selector(handleTabChanged)
        segmentedControl.translatesAutoresizingMaskIntoConstraints = false

        let topSep = makeSeparator()

        // MARK: Tab 0 - General
        generalTabView.orientation = .vertical
        generalTabView.alignment = .leading
        generalTabView.spacing = 11
        generalTabView.translatesAutoresizingMaskIntoConstraints = false

        let langRow = NSStackView(views: [langLabel, languagePopup])
        langRow.orientation = .horizontal
        langRow.spacing = 8

        let termRow = NSStackView(views: [termLabel, terminalPopup])
        termRow.orientation = .horizontal
        termRow.spacing = 8

        let generalChecks = NSStackView(views: [
            compactTitlebarCheck,
            globalHotkeyCheck,
            preventSleepCheck,
            smartQuitCheck,
            autoCheckUpdatesCheck,
            launchAtLoginCheck
        ])
        generalChecks.orientation = .vertical
        generalChecks.alignment = .leading
        generalChecks.spacing = 9

        let checksRow = NSStackView()
        checksRow.orientation = .horizontal
        checksRow.alignment = .top
        checksRow.spacing = 8
        let checksSpacer = NSView()
        checksSpacer.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true
        checksRow.addArrangedSubview(checksSpacer)
        checksRow.addArrangedSubview(generalChecks)

        generalTabView.addArrangedSubview(langRow)
        generalTabView.addArrangedSubview(termRow)
        generalTabView.addArrangedSubview(makeSeparator())
        generalTabView.addArrangedSubview(checksRow)

        // MARK: Tab 1 - Backend & Network
        engineTabView.orientation = .vertical
        engineTabView.alignment = .leading
        engineTabView.spacing = 10
        engineTabView.translatesAutoresizingMaskIntoConstraints = false

        rootPathField.delegate = self
        rootPathField.widthAnchor.constraint(equalToConstant: 280).isActive = true
        browseBtn.target = self
        browseBtn.action = #selector(handleBrowseRoot)
        let rootRow = NSStackView(views: [rootLabel, rootPathField, browseBtn])
        rootRow.orientation = .horizontal
        rootRow.spacing = 8

        let valSpacer = NSView()
        valSpacer.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true
        rootValidationLabel.font = NSFont.systemFont(ofSize: 11.5)
        let validationRow = NSStackView(views: [valSpacer, rootValidationLabel])
        validationRow.orientation = .horizontal
        validationRow.spacing = 8

        portField.widthAnchor.constraint(equalToConstant: 80).isActive = true
        let portRow = NSStackView(views: [portLabel, portField, lanAccessCheck])
        portRow.orientation = .horizontal
        portRow.spacing = 12

        pypiPopup.target = self
        pypiPopup.action = #selector(handleMirrorSelectionChanged)
        let pypiRow = NSStackView(views: [pypiLabel, pypiPopup])
        pypiRow.orientation = .horizontal
        pypiRow.spacing = 8

        customPyPIRow.orientation = .horizontal
        customPyPIRow.spacing = 8
        let customPyPISpacer = NSView()
        customPyPISpacer.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true
        customPyPIField.widthAnchor.constraint(equalToConstant: 356).isActive = true
        customPyPIRow.addArrangedSubview(customPyPISpacer)
        customPyPIRow.addArrangedSubview(customPyPIField)

        hfPopup.target = self
        hfPopup.action = #selector(handleMirrorSelectionChanged)
        let hfRow = NSStackView(views: [hfLabel, hfPopup])
        hfRow.orientation = .horizontal
        hfRow.spacing = 8

        customHFRow.orientation = .horizontal
        customHFRow.spacing = 8
        let customHFSpacer = NSView()
        customHFSpacer.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true
        customHFField.widthAnchor.constraint(equalToConstant: 356).isActive = true
        customHFRow.addArrangedSubview(customHFSpacer)
        customHFRow.addArrangedSubview(customHFField)

        downloadProxyField.widthAnchor.constraint(equalToConstant: 242).isActive = true
        detectProxyBtn.target = self
        detectProxyBtn.action = #selector(handleDetectSystemProxy)
        let proxyRow = NSStackView(views: [proxyLabel, downloadProxyField, detectProxyBtn])
        proxyRow.orientation = .horizontal
        proxyRow.spacing = 8

        let hintSpacer = NSView()
        hintSpacer.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true
        networkHintLabel.font = NSFont.systemFont(ofSize: 11)
        networkHintLabel.textColor = .tertiaryLabelColor
        networkHintLabel.preferredMaxLayoutWidth = 356
        networkHintLabel.widthAnchor.constraint(equalToConstant: 356).isActive = true
        let hintRow = NSStackView(views: [hintSpacer, networkHintLabel])
        hintRow.orientation = .horizontal
        hintRow.alignment = .top
        hintRow.spacing = 8

        let noteSpacer = NSView()
        noteSpacer.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true
        restartNoteLabel.font = NSFont.systemFont(ofSize: 11)
        restartNoteLabel.textColor = .secondaryLabelColor
        let noteRow = NSStackView(views: [noteSpacer, restartNoteLabel])
        noteRow.orientation = .horizontal
        noteRow.spacing = 8

        engineTabView.addArrangedSubview(rootRow)
        engineTabView.addArrangedSubview(validationRow)
        engineTabView.setCustomSpacing(12, after: validationRow)
        engineTabView.addArrangedSubview(portRow)
        engineTabView.addArrangedSubview(makeSeparator())
        engineTabView.addArrangedSubview(pypiRow)
        engineTabView.addArrangedSubview(customPyPIRow)
        engineTabView.addArrangedSubview(hfRow)
        engineTabView.addArrangedSubview(customHFRow)
        engineTabView.addArrangedSubview(proxyRow)
        engineTabView.addArrangedSubview(hintRow)
        engineTabView.addArrangedSubview(noteRow)

        // MARK: Tab 2 - Advanced
        advancedTabView.orientation = .vertical
        advancedTabView.alignment = .leading
        advancedTabView.spacing = 12
        advancedTabView.translatesAutoresizingMaskIntoConstraints = false

        extraArgsField.widthAnchor.constraint(equalToConstant: 356).isActive = true
        let argsRow = NSStackView(views: [argsLabel, extraArgsField])
        argsRow.orientation = .horizontal
        argsRow.spacing = 8

        let inspSpacer = NSView()
        inspSpacer.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true
        let inspectorRow = NSStackView(views: [inspSpacer, inspectorCheck])
        inspectorRow.orientation = .horizontal
        inspectorRow.spacing = 8

        logPathDisplay.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        logPathDisplay.textColor = .secondaryLabelColor
        logPathDisplay.stringValue = "~/Library/Logs/Bistre"
        openLogDirBtn.target = self
        openLogDirBtn.action = #selector(handleOpenLogDir)
        let logRow = NSStackView(views: [logDirLabel, logPathDisplay, openLogDirBtn])
        logRow.orientation = .horizontal
        logRow.spacing = 10

        advancedTabView.addArrangedSubview(argsRow)
        advancedTabView.addArrangedSubview(inspectorRow)
        advancedTabView.addArrangedSubview(makeSeparator())
        advancedTabView.addArrangedSubview(logRow)

        // Footer
        let bottomSep = makeSeparator()
        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.spacing = 10
        footer.translatesAutoresizingMaskIntoConstraints = false
        let versionBtn = NSButton(
            title: "Bistre v\(AboutWindowController.appVersionString)",
            target: self,
            action: #selector(handleOpenAbout)
        )
        versionBtn.isBordered = false
        versionBtn.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        versionBtn.contentTintColor = .tertiaryLabelColor
        let footerSpacer = NSView()
        footerSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        cancelBtn.target = self
        cancelBtn.action = #selector(handleCancel)
        cancelBtn.keyEquivalent = "\u{1b}"
        saveButton.target = self
        saveButton.action = #selector(handleSave)
        saveButton.keyEquivalent = "\r"
        footer.addArrangedSubview(versionBtn)
        footer.addArrangedSubview(footerSpacer)
        footer.addArrangedSubview(cancelBtn)
        footer.addArrangedSubview(saveButton)

        contentView.addSubview(segmentedControl)
        contentView.addSubview(topSep)
        contentView.addSubview(generalTabView)
        contentView.addSubview(engineTabView)
        contentView.addSubview(advancedTabView)
        contentView.addSubview(bottomSep)
        contentView.addSubview(footer)

        NSLayoutConstraint.activate([
            segmentedControl.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            segmentedControl.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),

            topSep.topAnchor.constraint(equalTo: segmentedControl.bottomAnchor, constant: 12),
            topSep.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            topSep.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),

            generalTabView.topAnchor.constraint(equalTo: topSep.bottomAnchor, constant: 16),
            generalTabView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            generalTabView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),

            engineTabView.topAnchor.constraint(equalTo: topSep.bottomAnchor, constant: 16),
            engineTabView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            engineTabView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),

            advancedTabView.topAnchor.constraint(equalTo: topSep.bottomAnchor, constant: 16),
            advancedTabView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            advancedTabView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),

            bottomSep.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12),
            bottomSep.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            bottomSep.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),

            footer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),
            footer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            footer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24)
        ])
    }

    private func selectTab(_ index: Int) {
        selectedTabIndex = index
        segmentedControl.selectedSegment = index
        generalTabView.isHidden = (index != 0)
        engineTabView.isHidden = (index != 1)
        advancedTabView.isHidden = (index != 2)
        updatePanelHeight()
    }

    private func updatePanelHeight() {
        let showCustomPyPI = !customPyPIRow.isHidden
        let showCustomHF = !customHFRow.isHidden

        let targetHeight: CGFloat
        switch selectedTabIndex {
        case 0:
            targetHeight = 362
        case 1:
            let extra: CGFloat = (showCustomPyPI ? 32 : 0) + (showCustomHF ? 32 : 0)
            targetHeight = 424 + extra
        default:
            targetHeight = 248
        }

        guard let win = window else { return }
        let targetSize = win.frameRect(forContentRect: NSRect(x: 0, y: 0, width: panelWidth, height: targetHeight)).size
        var frame = win.frame
        if abs(frame.size.height - targetSize.height) > 1 {
            let delta = targetSize.height - frame.size.height
            frame.origin.y -= delta
            frame.size = targetSize
            win.setFrame(frame, display: true, animate: false)
        }
    }

    func refreshLocalization() {
        window?.title = L10n.t("Bistre 偏好设置", "Bistre Settings")
        segmentedControl.setLabel(L10n.t("通用", "General"), forSegment: 0)
        segmentedControl.setLabel(L10n.t("引擎与网络", "Backend & Network"), forSegment: 1)
        segmentedControl.setLabel(L10n.t("高级", "Advanced"), forSegment: 2)

        // General
        langLabel.stringValue = L10n.t("界面语言：", "Language:")
        termLabel.stringValue = L10n.t("首选终端：", "Terminal App:")
        compactTitlebarCheck.title = L10n.t("紧凑标题栏（增大纵向画布空间）", "Compact titlebar (more canvas space)")
        globalHotkeyCheck.title = L10n.t("全局呼出/隐藏快捷键 (⌃⌥I)", "Global toggle hotkey (⌃⌥I)")
        preventSleepCheck.title = L10n.t("生图期间阻止 Mac 休眠", "Prevent Mac sleep while generating")
        smartQuitCheck.title = L10n.t("任务进行中退出确认", "Confirm quit while jobs are active")
        autoCheckUpdatesCheck.title = L10n.t("自动静默检查更新（Bistre 与 InvokeAI）", "Automatically check for updates (Bistre & InvokeAI)")
        launchAtLoginCheck.title = L10n.t("开机自动启动 Bistre", "Launch Bistre at login")

        // Backend & Network
        rootLabel.stringValue = L10n.t("InvokeAI 目录：", "InvokeAI Root:")
        browseBtn.title = L10n.t("选择…", "Browse…")
        portLabel.stringValue = L10n.t("服务端口：", "Server Port:")
        lanAccessCheck.title = L10n.t("允许局域网访问 (0.0.0.0)", "Allow LAN access (0.0.0.0)")
        pypiLabel.stringValue = L10n.t("PyPI 镜像源：", "PyPI Mirror:")
        customPyPIField.placeholderString = "https://pypi.tuna.tsinghua.edu.cn/simple"
        hfLabel.stringValue = L10n.t("模型镜像 (HF)：", "HF Mirror:")
        customHFField.placeholderString = "https://hf-mirror.com"
        proxyLabel.stringValue = L10n.t("模型下载代理：", "Download Proxy:")
        downloadProxyField.placeholderString = "http://127.0.0.1:7890"
        detectProxyBtn.title = L10n.t("读取系统代理", "System Proxy")
        networkHintLabel.stringValue = L10n.t(
            "HF 镜像用于加速 Hugging Face 下载且不耗代理流量；下载代理可选，用于 Civitai / 直链等非镜像来源，留空则直连。",
            "HF Mirror speeds up Hugging Face without proxy traffic. Download Proxy is optional for Civitai/direct URLs (leave empty for direct)."
        )
        restartNoteLabel.stringValue = L10n.t("修改目录、端口、局域网、镜像或代理后，保存时将自动重启后端。", "Changing path, port, LAN, mirrors, or proxy restarts the backend on save.")

        // Advanced
        argsLabel.stringValue = L10n.t("额外启动参数：", "Extra CLI Args:")
        extraArgsField.placeholderString = L10n.t("可选，例如 --web-legacy", "Optional, e.g. --web-legacy")
        inspectorCheck.title = L10n.t("启用 Web 检查器（调试前端右键检查元素）", "Enable Web Inspector (Inspect Element)")
        logDirLabel.stringValue = L10n.t("运行日志目录：", "Logs Folder:")
        openLogDirBtn.title = L10n.t("在访达中打开", "Reveal in Finder")

        cancelBtn.title = L10n.t("取消", "Cancel")
        saveButton.title = L10n.t("保存设置", "Save")

        let selectedTerm = terminalPopup.indexOfSelectedItem
        terminalPopup.removeAllItems()
        for t in PreferredTerminal.allCases {
            terminalPopup.addItem(withTitle: t.displayName)
        }
        if selectedTerm >= 0 && selectedTerm < PreferredTerminal.allCases.count {
            terminalPopup.selectItem(at: selectedTerm)
        }

        let selectedLang = languagePopup.indexOfSelectedItem
        languagePopup.removeAllItems()
        for l in AppLanguage.allCases {
            languagePopup.addItem(withTitle: l.displayName)
        }
        if selectedLang >= 0 && selectedLang < AppLanguage.allCases.count {
            languagePopup.selectItem(at: selectedLang)
        }

        let selectedPyPI = pypiPopup.indexOfSelectedItem
        pypiPopup.removeAllItems()
        for m in PyPIMirrorPreset.allCases {
            pypiPopup.addItem(withTitle: m.displayName)
        }
        if selectedPyPI >= 0 && selectedPyPI < PyPIMirrorPreset.allCases.count {
            pypiPopup.selectItem(at: selectedPyPI)
        }

        let selectedHF = hfPopup.indexOfSelectedItem
        hfPopup.removeAllItems()
        for m in HFMirrorPreset.allCases {
            hfPopup.addItem(withTitle: m.displayName)
        }
        if selectedHF >= 0 && selectedHF < HFMirrorPreset.allCases.count {
            hfPopup.selectItem(at: selectedHF)
        }

        validateRootPath()
    }

    func loadValues() {
        let cfg = ConfigStore.shared
        rootPathField.stringValue = cfg.invokeRoot
        portField.stringValue = String(cfg.port)
        extraArgsField.stringValue = cfg.extraLaunchArgs
        if let idx = PreferredTerminal.allCases.firstIndex(of: cfg.preferredTerminal) {
            terminalPopup.selectItem(at: idx)
        }
        if let langIdx = AppLanguage.allCases.firstIndex(of: cfg.appLanguage) {
            languagePopup.selectItem(at: langIdx)
        }
        if let pypiIdx = PyPIMirrorPreset.allCases.firstIndex(of: cfg.pypiMirrorPreset) {
            pypiPopup.selectItem(at: pypiIdx)
        }
        customPyPIField.stringValue = cfg.customPyPIIndexURL
        if let hfIdx = HFMirrorPreset.allCases.firstIndex(of: cfg.hfMirrorPreset) {
            hfPopup.selectItem(at: hfIdx)
        }
        customHFField.stringValue = cfg.customHFEndpoint
        downloadProxyField.stringValue = cfg.downloadProxy
        updateMirrorFieldVisibility()
        compactTitlebarCheck.state = cfg.compactTitlebar ? .on : .off
        globalHotkeyCheck.state = cfg.globalHotkeyEnabled ? .on : .off
        smartQuitCheck.state = cfg.smartQuitProtection ? .on : .off
        preventSleepCheck.state = cfg.preventSleepWhileBusy ? .on : .off
        autoCheckUpdatesCheck.state = cfg.autoCheckUpdates ? .on : .off
        lanAccessCheck.state = cfg.allowLANAccess ? .on : .off
        launchAtLoginCheck.state = cfg.launchAtLogin ? .on : .off
        inspectorCheck.state = cfg.webInspectorEnabled ? .on : .off
        validateRootPath()
    }

    private func validateRootPath() {
        let path = rootPathField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let binPath = "\(path)/.venv/bin/invokeai-web"
        if FileManager.default.isExecutableFile(atPath: binPath) {
            rootValidationLabel.stringValue = L10n.t("✓ 已检测到 .venv/bin/invokeai-web 可执行环境", "✓ Found .venv/bin/invokeai-web")
            rootValidationLabel.textColor = .systemGreen
            saveButton.isEnabled = true
        } else {
            rootValidationLabel.stringValue = L10n.t("✗ 未找到 .venv/bin/invokeai-web，请检查目录路径", "✗ .venv/bin/invokeai-web not found")
            rootValidationLabel.textColor = .systemRed
            saveButton.isEnabled = false
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        if obj.object as? NSTextField === rootPathField {
            validateRootPath()
        }
    }

    func showAndFocus() {
        refreshLocalization()
        loadValues()
        updatePanelHeight()
        // Only orderFrontRegardless() — never call makeKey() or NSApp.activate(),
        // so background main window stays untouched when opened from another app.
        window?.orderFrontRegardless()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        dismissPanel()
        return false
    }

    private func dismissPanel() {
        window?.orderOut(nil)
    }

    @objc private func handleTabChanged() {
        selectTab(segmentedControl.selectedSegment)
    }

    @objc private func handleBrowseRoot() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: rootPathField.stringValue)
        if let win = window {
            panel.beginSheetModal(for: win) { [weak self] response in
                if response == .OK, let url = panel.url {
                    self?.rootPathField.stringValue = url.path
                    self?.validateRootPath()
                }
            }
        } else if panel.runModal() == .OK, let url = panel.url {
            rootPathField.stringValue = url.path
            validateRootPath()
        }
    }

    @objc private func handleMirrorSelectionChanged() {
        updateMirrorFieldVisibility()
    }

    @objc private func handleDetectSystemProxy() {
        if let proxy = NetworkDiagnostics.detectSystemHTTPProxy() {
            downloadProxyField.stringValue = proxy
        } else {
            NSSound.beep()
            let alert = NSAlert()
            alert.messageText = L10n.t("未检测到系统代理", "No System Proxy Detected")
            alert.informativeText = L10n.t(
                "当前 macOS 网络设置中未启用 HTTP/HTTPS/SOCKS 代理。如果你使用 TUN 模式或本地代理端口，可直接手动填写（例如 http://127.0.0.1:7890）。",
                "No active HTTP/HTTPS/SOCKS proxy was found in macOS Network Settings. You can enter a local proxy URL manually (e.g. http://127.0.0.1:7890)."
            )
            alert.addButton(withTitle: L10n.t("好的", "OK"))
            alert.runModal()
        }
    }

    private func updateMirrorFieldVisibility() {
        let pypiIdx = pypiPopup.indexOfSelectedItem
        let showCustomPyPI = (pypiIdx >= 0 && pypiIdx < PyPIMirrorPreset.allCases.count && PyPIMirrorPreset.allCases[pypiIdx] == .custom)
        customPyPIRow.isHidden = !showCustomPyPI

        let hfIdx = hfPopup.indexOfSelectedItem
        let showCustomHF = (hfIdx >= 0 && hfIdx < HFMirrorPreset.allCases.count && HFMirrorPreset.allCases[hfIdx] == .custom)
        customHFRow.isHidden = !showCustomHF

        updatePanelHeight()
    }

    @objc private func handleOpenLogDir() {
        let dir = ConfigStore.shared.logDirPath
        if !FileManager.default.fileExists(atPath: dir) {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: dir, isDirectory: true))
    }

    @objc private func handleOpenAbout() {
        onShowAbout?()
    }

    @objc private func handleCancel() {
        dismissPanel()
    }

    @objc private func handleSave() {
        let cfg = ConfigStore.shared
        let oldRoot = cfg.invokeRoot
        let oldPort = cfg.port
        let oldArgs = cfg.extraLaunchArgs
        let oldLAN = cfg.allowLANAccess
        let oldPyPI = cfg.effectivePyPIIndexURL
        let oldHF = cfg.effectiveHFEndpoint
        let oldProxy = cfg.effectiveDownloadProxy

        let newRoot = rootPathField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !newRoot.isEmpty {
            cfg.invokeRoot = newRoot
        }
        if let parsedPort = Int(portField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)),
           (1024...65535).contains(parsedPort) {
            cfg.port = parsedPort
        }
        cfg.extraLaunchArgs = extraArgsField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        let selectedIdx = terminalPopup.indexOfSelectedItem
        if selectedIdx >= 0 && selectedIdx < PreferredTerminal.allCases.count {
            cfg.preferredTerminal = PreferredTerminal.allCases[selectedIdx]
        }
        let langIdx = languagePopup.indexOfSelectedItem
        if langIdx >= 0 && langIdx < AppLanguage.allCases.count {
            cfg.appLanguage = AppLanguage.allCases[langIdx]
        }

        let pypiIdx = pypiPopup.indexOfSelectedItem
        if pypiIdx >= 0 && pypiIdx < PyPIMirrorPreset.allCases.count {
            cfg.pypiMirrorPreset = PyPIMirrorPreset.allCases[pypiIdx]
        }
        cfg.customPyPIIndexURL = customPyPIField.stringValue

        let hfIdx = hfPopup.indexOfSelectedItem
        if hfIdx >= 0 && hfIdx < HFMirrorPreset.allCases.count {
            cfg.hfMirrorPreset = HFMirrorPreset.allCases[hfIdx]
        }
        cfg.customHFEndpoint = customHFField.stringValue
        cfg.downloadProxy = downloadProxyField.stringValue

        cfg.compactTitlebar = (compactTitlebarCheck.state == .on)
        cfg.globalHotkeyEnabled = (globalHotkeyCheck.state == .on)
        cfg.smartQuitProtection = (smartQuitCheck.state == .on)
        cfg.preventSleepWhileBusy = (preventSleepCheck.state == .on)
        cfg.autoCheckUpdates = (autoCheckUpdatesCheck.state == .on)
        cfg.allowLANAccess = (lanAccessCheck.state == .on)
        cfg.launchAtLogin = (launchAtLoginCheck.state == .on)
        cfg.webInspectorEnabled = (inspectorCheck.state == .on)

        let needsRestart = (cfg.invokeRoot != oldRoot)
            || (cfg.port != oldPort)
            || (cfg.extraLaunchArgs != oldArgs)
            || (cfg.allowLANAccess != oldLAN)
            || (cfg.effectivePyPIIndexURL != oldPyPI)
            || (cfg.effectiveHFEndpoint != oldHF)
            || (cfg.effectiveDownloadProxy != oldProxy)
        onSettingsChanged?(needsRestart)
        dismissPanel()
    }
}
