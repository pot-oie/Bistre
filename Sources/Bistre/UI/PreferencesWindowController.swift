import Cocoa

final class PreferencesWindowController: NSWindowController, NSTextFieldDelegate {
    private let rootPathField = NSTextField()
    private let rootValidationLabel = NSTextField(labelWithString: "")
    private let portField = NSTextField()
    private let extraArgsField = NSTextField()
    private let terminalPopup = NSPopUpButton()
    private let compactTitlebarCheck = NSButton(checkboxWithTitle: "使用紧凑无文字标题栏（增大纵向画布空间）", target: nil, action: nil)
    private let globalHotkeyCheck = NSButton(checkboxWithTitle: "启用全局呼出/隐藏快捷键 (⌃⌥I)", target: nil, action: nil)
    private let smartQuitCheck = NSButton(checkboxWithTitle: "智能退出保护（仅在生图/队列忙碌时弹窗确认）", target: nil, action: nil)
    private let launchAtLoginCheck = NSButton(checkboxWithTitle: "开机自动启动 Bistre", target: nil, action: nil)
    private let inspectorCheck = NSButton(checkboxWithTitle: "启用 Web 检查器（右键“检查元素”调试前端）", target: nil, action: nil)
    private let saveButton = NSButton(title: "保存设置", target: nil, action: nil)

    var onSettingsChanged: ((Bool) -> Void)? // parameter: needsBackendRestart

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 550, height: 428),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Bistre 偏好设置"
        window.center()
        window.isReleasedWhenClosed = false
        super.init(window: window)
        setupUI()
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

        // Root directory row
        let rootRow = NSStackView()
        rootRow.orientation = .horizontal
        rootRow.spacing = 8
        let rootLabel = makeLabel("InvokeAI 根目录：")
        rootPathField.delegate = self
        rootPathField.widthAnchor.constraint(equalToConstant: 290).isActive = true
        let browseBtn = NSButton(title: "选择…", target: self, action: #selector(handleBrowseRoot))
        rootRow.addArrangedSubview(rootLabel)
        rootRow.addArrangedSubview(rootPathField)
        rootRow.addArrangedSubview(browseBtn)

        // Root validation row
        let validationRow = NSStackView()
        validationRow.orientation = .horizontal
        validationRow.spacing = 8
        let validationSpacer = NSView()
        validationSpacer.widthAnchor.constraint(equalToConstant: 118).isActive = true
        rootValidationLabel.font = NSFont.systemFont(ofSize: 11.5)
        validationRow.addArrangedSubview(validationSpacer)
        validationRow.addArrangedSubview(rootValidationLabel)

        // Port row
        let portRow = NSStackView()
        portRow.orientation = .horizontal
        portRow.spacing = 8
        let portLabel = makeLabel("服务端口：")
        portField.widthAnchor.constraint(equalToConstant: 96).isActive = true
        let portHint = NSTextField(labelWithString: "默认 9090（修改后将自动重启服务）")
        portHint.textColor = .secondaryLabelColor
        portHint.font = NSFont.systemFont(ofSize: 12)
        portRow.addArrangedSubview(portLabel)
        portRow.addArrangedSubview(portField)
        portRow.addArrangedSubview(portHint)

        // Extra launch args row (future-proofing for InvokeAI CLI flags)
        let argsRow = NSStackView()
        argsRow.orientation = .horizontal
        argsRow.spacing = 8
        let argsLabel = makeLabel("额外启动参数：")
        extraArgsField.placeholderString = "可选，例如 --web-legacy"
        extraArgsField.widthAnchor.constraint(equalToConstant: 290).isActive = true
        argsRow.addArrangedSubview(argsLabel)
        argsRow.addArrangedSubview(extraArgsField)

        // Terminal row
        let termRow = NSStackView()
        termRow.orientation = .horizontal
        termRow.spacing = 8
        let termLabel = makeLabel("首选终端：")
        for t in PreferredTerminal.allCases {
            terminalPopup.addItem(withTitle: t.displayName)
        }
        termRow.addArrangedSubview(termLabel)
        termRow.addArrangedSubview(terminalPopup)

        let sep = NSBox()
        sep.boxType = .separator
        sep.translatesAutoresizingMaskIntoConstraints = false
        sep.widthAnchor.constraint(equalToConstant: 502).isActive = true

        // Save button row
        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.spacing = 10
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let cancelBtn = NSButton(title: "取消", target: self, action: #selector(handleCancel))
        saveButton.target = self
        saveButton.action = #selector(handleSave)
        saveButton.keyEquivalent = "\r"
        footer.addArrangedSubview(spacer)
        footer.addArrangedSubview(cancelBtn)
        footer.addArrangedSubview(saveButton)
        footer.widthAnchor.constraint(equalToConstant: 502).isActive = true

        grid.addArrangedSubview(rootRow)
        grid.addArrangedSubview(validationRow)
        grid.setCustomSpacing(12, after: validationRow)
        grid.addArrangedSubview(portRow)
        grid.addArrangedSubview(argsRow)
        grid.addArrangedSubview(termRow)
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

    private func makeLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.alignment = .right
        label.widthAnchor.constraint(equalToConstant: 118).isActive = true
        return label
    }

    func loadValues() {
        let cfg = ConfigStore.shared
        rootPathField.stringValue = cfg.invokeRoot
        portField.stringValue = String(cfg.port)
        extraArgsField.stringValue = cfg.extraLaunchArgs
        if let idx = PreferredTerminal.allCases.firstIndex(of: cfg.preferredTerminal) {
            terminalPopup.selectItem(at: idx)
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
            rootValidationLabel.stringValue = "✓ 已检测到 .venv/bin/invokeai-web 可执行环境"
            rootValidationLabel.textColor = .systemGreen
            saveButton.isEnabled = true
        } else {
            rootValidationLabel.stringValue = "✗ 未找到 .venv/bin/invokeai-web，请检查目录路径"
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
        loadValues()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func handleBrowseRoot() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: rootPathField.stringValue)
        if panel.runModal() == .OK, let url = panel.url {
            rootPathField.stringValue = url.path
            validateRootPath()
        }
    }

    @objc private func handleCancel() {
        window?.orderOut(nil)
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
        cfg.compactTitlebar = (compactTitlebarCheck.state == .on)
        cfg.globalHotkeyEnabled = (globalHotkeyCheck.state == .on)
        cfg.smartQuitProtection = (smartQuitCheck.state == .on)
        cfg.launchAtLogin = (launchAtLoginCheck.state == .on)
        cfg.webInspectorEnabled = (inspectorCheck.state == .on)

        let needsRestart = (cfg.invokeRoot != oldRoot) || (cfg.port != oldPort) || (cfg.extraLaunchArgs != oldArgs)
        onSettingsChanged?(needsRestart)
        window?.orderOut(nil)
    }
}
