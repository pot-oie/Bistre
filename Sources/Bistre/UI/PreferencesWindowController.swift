import Cocoa

final class PreferencesWindowController: NSWindowController, NSWindowDelegate, NSTextFieldDelegate {
    private let rootLabel = NSTextField(labelWithString: "")
    private let rootPathField = NSTextField()
    private let browseBtn = NSButton(title: "", target: nil, action: nil)
    private let rootValidationLabel = NSTextField(labelWithString: "")
    private let portLabel = NSTextField(labelWithString: "")
    private let portField = NSTextField()
    private let portHint = NSTextField(labelWithString: "")
    private let argsLabel = NSTextField(labelWithString: "")
    private let extraArgsField = NSTextField()
    private let termLabel = NSTextField(labelWithString: "")
    private let terminalPopup = NSPopUpButton()
    private let langLabel = NSTextField(labelWithString: "")
    private let languagePopup = NSPopUpButton()

    private let compactTitlebarCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let globalHotkeyCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let smartQuitCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let launchAtLoginCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let inspectorCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let cancelBtn = NSButton(title: "", target: nil, action: nil)
    private let saveButton = NSButton(title: "", target: nil, action: nil)

    var onSettingsChanged: ((Bool) -> Void)? // parameter: needsBackendRestart
    private weak var returnFocusApp: NSRunningApplication?

    init() {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 466),
            styleMask: [.titled, .closable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = L10n.t("Bistre 偏好设置", "Bistre Settings")
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.collectionBehavior = [.moveToActiveSpace]
        panel.center()
        panel.isReleasedWhenClosed = false
        super.init(window: panel)
        panel.delegate = self
        setupUI()
        refreshLocalization()
        loadValues()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let grid = NSStackView()
        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = 11
        grid.translatesAutoresizingMaskIntoConstraints = false

        let labelWidth: CGFloat = 128

        func styleLabel(_ lbl: NSTextField) {
            lbl.alignment = .right
            lbl.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true
        }
        [rootLabel, portLabel, argsLabel, termLabel, langLabel].forEach(styleLabel)

        // Root directory row
        let rootRow = NSStackView()
        rootRow.orientation = .horizontal
        rootRow.spacing = 8
        rootPathField.delegate = self
        rootPathField.widthAnchor.constraint(equalToConstant: 290).isActive = true
        browseBtn.target = self
        browseBtn.action = #selector(handleBrowseRoot)
        rootRow.addArrangedSubview(rootLabel)
        rootRow.addArrangedSubview(rootPathField)
        rootRow.addArrangedSubview(browseBtn)

        // Root validation row
        let validationRow = NSStackView()
        validationRow.orientation = .horizontal
        validationRow.spacing = 8
        let validationSpacer = NSView()
        validationSpacer.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true
        rootValidationLabel.font = NSFont.systemFont(ofSize: 11.5)
        validationRow.addArrangedSubview(validationSpacer)
        validationRow.addArrangedSubview(rootValidationLabel)

        // Port row
        let portRow = NSStackView()
        portRow.orientation = .horizontal
        portRow.spacing = 8
        portField.widthAnchor.constraint(equalToConstant: 96).isActive = true
        portHint.textColor = .secondaryLabelColor
        portHint.font = NSFont.systemFont(ofSize: 12)
        portRow.addArrangedSubview(portLabel)
        portRow.addArrangedSubview(portField)
        portRow.addArrangedSubview(portHint)

        // Extra launch args row
        let argsRow = NSStackView()
        argsRow.orientation = .horizontal
        argsRow.spacing = 8
        extraArgsField.widthAnchor.constraint(equalToConstant: 290).isActive = true
        argsRow.addArrangedSubview(argsLabel)
        argsRow.addArrangedSubview(extraArgsField)

        // Terminal row
        let termRow = NSStackView()
        termRow.orientation = .horizontal
        termRow.spacing = 8
        termRow.addArrangedSubview(termLabel)
        termRow.addArrangedSubview(terminalPopup)

        // Language row
        let langRow = NSStackView()
        langRow.orientation = .horizontal
        langRow.spacing = 8
        langRow.addArrangedSubview(langLabel)
        langRow.addArrangedSubview(languagePopup)

        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        sep.widthAnchor.constraint(equalToConstant: 512).isActive = true

        // Footer buttons
        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.spacing = 10
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        cancelBtn.target = self
        cancelBtn.action = #selector(handleCancel)
        saveButton.target = self
        saveButton.action = #selector(handleSave)
        saveButton.keyEquivalent = "\r"
        footer.addArrangedSubview(spacer)
        footer.addArrangedSubview(cancelBtn)
        footer.addArrangedSubview(saveButton)
        footer.widthAnchor.constraint(equalToConstant: 512).isActive = true

        grid.addArrangedSubview(rootRow)
        grid.addArrangedSubview(validationRow)
        grid.setCustomSpacing(12, after: validationRow)
        grid.addArrangedSubview(portRow)
        grid.addArrangedSubview(argsRow)
        grid.addArrangedSubview(termRow)
        grid.addArrangedSubview(langRow)
        grid.addArrangedSubview(sep)
        grid.addArrangedSubview(compactTitlebarCheck)
        grid.addArrangedSubview(globalHotkeyCheck)
        grid.addArrangedSubview(smartQuitCheck)
        grid.addArrangedSubview(launchAtLoginCheck)
        grid.addArrangedSubview(inspectorCheck)
        grid.setCustomSpacing(16, after: inspectorCheck)
        grid.addArrangedSubview(footer)

        contentView.addSubview(grid)

        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 20),
            grid.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            grid.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24)
        ])
    }

    func refreshLocalization() {
        window?.title = L10n.t("Bistre 偏好设置", "Bistre Settings")
        rootLabel.stringValue = L10n.t("InvokeAI 根目录：", "InvokeAI Root:")
        browseBtn.title = L10n.t("选择…", "Browse…")
        portLabel.stringValue = L10n.t("服务端口：", "Server Port:")
        portHint.stringValue = L10n.t("默认 9090（修改后将自动重启服务）", "Default 9090 (restarts backend on change)")
        argsLabel.stringValue = L10n.t("额外启动参数：", "Extra CLI Args:")
        extraArgsField.placeholderString = L10n.t("可选，例如 --web-legacy", "Optional, e.g. --web-legacy")
        termLabel.stringValue = L10n.t("首选终端：", "Terminal App:")
        langLabel.stringValue = L10n.t("界面语言：", "Language:")

        compactTitlebarCheck.title = L10n.t("使用紧凑无文字标题栏（增大纵向画布空间）", "Compact titlebar (more vertical canvas space)")
        globalHotkeyCheck.title = L10n.t("启用全局呼出/隐藏快捷键 (⌃⌥I)", "Enable global toggle hotkey (⌃⌥I)")
        smartQuitCheck.title = L10n.t("智能退出保护（仅在生图/队列忙碌时弹窗确认）", "Smart quit guard (confirm only when jobs are active)")
        launchAtLoginCheck.title = L10n.t("开机自动启动 Bistre", "Launch Bistre at login")
        inspectorCheck.title = L10n.t("启用 Web 检查器（右键“检查元素”调试前端）", "Enable Web Inspector (Inspect Element)")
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
        compactTitlebarCheck.state = cfg.compactTitlebar ? .on : .off
        globalHotkeyCheck.state = cfg.globalHotkeyEnabled ? .on : .off
        smartQuitCheck.state = cfg.smartQuitProtection ? .on : .off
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
        let frontApp = NSWorkspace.shared.frontmostApplication
        if frontApp?.bundleIdentifier != Bundle.main.bundleIdentifier {
            returnFocusApp = frontApp
        } else {
            returnFocusApp = nil
        }

        refreshLocalization()
        loadValues()
        // Order only this panel front without activating the whole app (keeps main window decoupled)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        dismissPanel()
        return false
    }

    private func dismissPanel() {
        window?.orderOut(nil)
        if let prev = returnFocusApp {
            returnFocusApp = nil
            prev.activate()
        }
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

    @objc private func handleCancel() {
        dismissPanel()
    }

    @objc private func handleSave() {
        let cfg = ConfigStore.shared
        let oldRoot = cfg.invokeRoot
        let oldPort = cfg.port
        let oldArgs = cfg.extraLaunchArgs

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

        cfg.compactTitlebar = (compactTitlebarCheck.state == .on)
        cfg.globalHotkeyEnabled = (globalHotkeyCheck.state == .on)
        cfg.smartQuitProtection = (smartQuitCheck.state == .on)
        cfg.launchAtLogin = (launchAtLoginCheck.state == .on)
        cfg.webInspectorEnabled = (inspectorCheck.state == .on)

        let needsRestart = (cfg.invokeRoot != oldRoot) || (cfg.port != oldPort) || (cfg.extraLaunchArgs != oldArgs)
        onSettingsChanged?(needsRestart)
        dismissPanel()
    }
}
