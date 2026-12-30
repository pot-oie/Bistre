import BistreCore
import Cocoa
import SwiftUI

enum PreferencesTab: Int, CaseIterable, Identifiable {
    case general = 0
    case backendNetwork = 1
    case engineConfig = 2
    case advanced = 3

    var id: Int { rawValue }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .backendNetwork: return "network"
        case .engineConfig: return "slider.horizontal.3"
        case .advanced: return "wrench.and.screwdriver"
        }
    }

    var title: String {
        switch self {
        case .general: return L10n.t("通用", "General")
        case .backendNetwork: return L10n.t("引擎与网络", "Backend")
        case .engineConfig: return L10n.t("引擎配置", "Engine YAML")
        case .advanced: return L10n.t("高级", "Advanced")
        }
    }
}

final class PreferencesViewModel: ObservableObject {
    @Published var selectedTab: PreferencesTab = .general

    // General
    @Published var appLanguage: AppLanguage = .system
    @Published var preferredTerminal: PreferredTerminal = .terminal
    @Published var compactTitlebar: Bool = true
    @Published var globalHotkeyEnabled: Bool = true
    @Published var preventSleepWhileBusy: Bool = true
    @Published var smartQuitProtection: Bool = true
    @Published var autoCheckUpdates: Bool = true
    @Published var launchAtLogin: Bool = false

    // Backend & Network
    @Published var invokeRoot: String = "" {
        didSet { validateRootPath() }
    }
    @Published var isRootValid: Bool = true
    @Published var portText: String = "9090"
    @Published var allowLANAccess: Bool = false
    @Published var pypiMirrorPreset: PyPIMirrorPreset = .official
    @Published var customPyPIIndexURL: String = ""
    @Published var hfMirrorPreset: HFMirrorPreset = .official
    @Published var customHFEndpoint: String = ""
    @Published var downloadProxy: String = ""

    // Engine Config (invokeai.yaml)
    @Published var yamlPrecision: String = "auto"
    @Published var yamlDeviceWorkingMemGB: String = ""
    @Published var yamlModelCacheKeepAliveMin: String = ""
    @Published var yamlClearVramAfterSession: Bool = false
    @Published var yamlAutoTiledDecode: Bool = false
    @Published var yamlEnablePartialLoading: Bool = false
    @Published var yamlModelsDir: String = ""
    @Published var yamlOutputsDir: String = ""
    @Published var yamlMultiuser: Bool = true
    @Published var yamlImageIndexEnabled: Bool = true
    @Published var yamlClearQueueOnStartup: Bool = false
    @Published var yamlScanModelsOnStartup: Bool = false
    @Published var yamlLoaded: Bool = false

    // Advanced
    @Published var extraLaunchArgs: String = ""
    @Published var webInspectorEnabled: Bool = false
    @Published var localePatchApplied: Bool = false
    @Published var localePatchHasBackup: Bool = false
    @Published var localePatchHasBundle: Bool = false
    @Published var isPatchingLocale: Bool = false
    @Published var localeStatusMessage: String?

    // Save feedback
    @Published var saveFeedbackText: String?

    // Localization revision trigger
    @Published var l10nVersion: Int = 0

    private var loadedYamlValues: [String: String] = [:]

    var onSaveComplete: ((Bool) -> Void)?
    var onCancel: (() -> Void)?
    var onShowAbout: (() -> Void)?
    var onHardReloadWebUI: (() -> Void)?
    weak var hostWindow: NSWindow?

    func loadFromStore() {
        let cfg = ConfigStore.shared
        appLanguage = cfg.appLanguage
        preferredTerminal = cfg.preferredTerminal
        compactTitlebar = cfg.compactTitlebar
        globalHotkeyEnabled = cfg.globalHotkeyEnabled
        preventSleepWhileBusy = cfg.preventSleepWhileBusy
        smartQuitProtection = cfg.smartQuitProtection
        autoCheckUpdates = cfg.autoCheckUpdates
        launchAtLogin = cfg.launchAtLogin

        invokeRoot = cfg.invokeRoot
        portText = String(cfg.port)
        allowLANAccess = cfg.allowLANAccess
        pypiMirrorPreset = cfg.pypiMirrorPreset
        customPyPIIndexURL = cfg.customPyPIIndexURL
        hfMirrorPreset = cfg.hfMirrorPreset
        customHFEndpoint = cfg.customHFEndpoint
        downloadProxy = cfg.downloadProxy

        extraLaunchArgs = cfg.extraLaunchArgs
        webInspectorEnabled = cfg.webInspectorEnabled

        validateRootPath()
        refreshLocaleStatus()
        loadYamlAsync()
        saveFeedbackText = nil
        l10nVersion += 1
    }

    func refreshLocalization() {
        refreshLocaleStatus()
        l10nVersion += 1
    }

    private func validateRootPath() {
        let trimmed = invokeRoot.trimmingCharacters(in: .whitespacesAndNewlines)
        isRootValid = FileManager.default.isExecutableFile(atPath: "\(trimmed)/.venv/bin/invokeai-web")
    }

    func loadYamlAsync() {
        let root = invokeRoot.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveRoot = root.isEmpty ? ConfigStore.shared.invokeRoot : root
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let content = InvokeYamlConfig.readContent(invokeRoot: effectiveRoot)
            let parsed = InvokeYamlConfig.parseTopLevelValues(from: content)
            DispatchQueue.main.async {
                guard let self else { return }
                self.loadedYamlValues = parsed
                self.applyYamlValues(parsed)
                self.yamlLoaded = true
            }
        }
    }

    private func applyYamlValues(_ values: [String: String]) {
        yamlPrecision = values["precision"] ?? "auto"
        yamlDeviceWorkingMemGB = values["device_working_mem_gb"] ?? ""
        yamlModelCacheKeepAliveMin = values["model_cache_keep_alive_min"] ?? ""
        yamlClearVramAfterSession = (values["clear_vram_after_session"]?.lowercased() == "true")
        yamlAutoTiledDecode = (values["auto_tiled_decode"]?.lowercased() == "true")
        yamlEnablePartialLoading = (values["enable_partial_loading"]?.lowercased() == "true")
        yamlModelsDir = values["models_dir"] ?? ""
        yamlOutputsDir = values["outputs_dir"] ?? ""
        yamlMultiuser = (values["multiuser"] ?? "true").lowercased() == "true"
        yamlImageIndexEnabled = (values["image_index_enabled"] ?? "true").lowercased() == "true"
        yamlClearQueueOnStartup = (values["clear_queue_on_startup"]?.lowercased() == "true")
        yamlScanModelsOnStartup = (values["scan_models_on_startup"]?.lowercased() == "true")
    }

    func resetYamlDefaults() {
        applyYamlValues([:])
    }

    func openYamlFile() {
        let root = invokeRoot.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveRoot = root.isEmpty ? ConfigStore.shared.invokeRoot : root
        let url = InvokeYamlConfig.yamlFileURL(invokeRoot: effectiveRoot)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? InvokeYamlConfig.writeContent(
                "# Internal metadata - do not edit:\nschema_version: 4.0.3\n\n# Put user settings here:\n",
                invokeRoot: effectiveRoot
            )
        }
        NSWorkspace.shared.open(url)
    }

    func browseDirectory(initial: String, onSelect: @escaping (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if !initial.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: initial)
        } else if !invokeRoot.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: invokeRoot)
        }
        if let win = hostWindow {
            panel.beginSheetModal(for: win) { response in
                if response == .OK, let url = panel.url {
                    onSelect(url.path)
                }
            }
        } else if panel.runModal() == .OK, let url = panel.url {
            onSelect(url.path)
        }
    }

    func detectSystemProxy() {
        if let proxy = NetworkDiagnostics.detectSystemHTTPProxy() {
            downloadProxy = proxy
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

    func refreshLocaleStatus() {
        let cfg = ConfigStore.shared
        let root = invokeRoot.isEmpty ? cfg.invokeRoot : invokeRoot
        localePatchApplied = cfg.didApplyZhCNLocalePatch
        localePatchHasBackup = WebUILocalePatcher.hasBackup(invokeRoot: root)
        localePatchHasBundle = (WebUILocalePatcher.bundledLocalesURL() != nil)
    }

    func applyZhLocalePatch() {
        let root = invokeRoot.isEmpty ? ConfigStore.shared.invokeRoot : invokeRoot
        isPatchingLocale = true
        localeStatusMessage = L10n.t("正在应用增强中文界面…", "Applying enhanced zh-CN patch…")

        DispatchQueue.global(qos: .utility).async { [weak self] in
            do {
                let report = try WebUILocalePatcher.apply(invokeRoot: root)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isPatchingLocale = false
                    ConfigStore.shared.didApplyZhCNLocalePatch = true
                    ConfigStore.shared.zhCNLocalePatchVersion = WebUILocalePatcher.baseInvokeVersion
                    self.refreshLocaleStatus()
                    if !report.warnings.isEmpty {
                        self.localeStatusMessage = L10n.t(
                            "已应用（部分门禁未匹配），请强制刷新前端页面生效。",
                            "Applied with warnings; force reload the WebUI to apply."
                        )
                    } else {
                        self.localeStatusMessage = L10n.t(
                            "已应用并备份原文件，强制刷新前端页面（无需重启 InvokeAI）即可生效。",
                            "Applied & backed up originals. Force reload the WebUI (no restart needed) to apply."
                        )
                    }
                    self.promptHardReloadAfterLocaleChange(
                        title: L10n.t("增强中文界面已应用", "Enhanced zh-CN Applied"),
                        detail: L10n.t(
                            "译文与门禁补丁已生效，无需重启 InvokeAI，只需强制刷新前端页面（⌘⇧R）即可看到中文界面。",
                            "The patch is ready. No InvokeAI restart is needed—simply force reload the WebUI (⌘⇧R) to apply."
                        )
                    )
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isPatchingLocale = false
                    self.refreshLocaleStatus()
                    self.localeStatusMessage = error.localizedDescription
                }
            }
        }
    }

    func restoreZhLocalePatch() {
        let root = invokeRoot.isEmpty ? ConfigStore.shared.invokeRoot : invokeRoot
        isPatchingLocale = true
        localeStatusMessage = L10n.t("正在恢复官方原版界面…", "Restoring official locales…")

        DispatchQueue.global(qos: .utility).async { [weak self] in
            do {
                try WebUILocalePatcher.restore(invokeRoot: root)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isPatchingLocale = false
                    ConfigStore.shared.didApplyZhCNLocalePatch = false
                    ConfigStore.shared.zhCNLocalePatchVersion = nil
                    self.refreshLocaleStatus()
                    self.localeStatusMessage = L10n.t(
                        "已恢复官方原版，强制刷新前端页面（无需重启 InvokeAI）即可生效。",
                        "Restored official locales. Force reload the WebUI (no restart needed) to apply."
                    )
                    self.promptHardReloadAfterLocaleChange(
                        title: L10n.t("已恢复官方原版界面", "Restored Official Locales"),
                        detail: L10n.t(
                            "原始语言文件已还原，无需重启 InvokeAI，只需强制刷新前端页面（⌘⇧R）即可生效。",
                            "Original locales have been restored. No InvokeAI restart is needed—force reload the WebUI (⌘⇧R) to apply."
                        )
                    )
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isPatchingLocale = false
                    self.refreshLocaleStatus()
                    self.localeStatusMessage = error.localizedDescription
                }
            }
        }
    }

    private func promptHardReloadAfterLocaleChange(title: String, detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: L10n.t("立即强制刷新", "Force Reload Now"))
        alert.addButton(withTitle: L10n.t("稍后手动刷新 (⌘⇧R)", "Later (⌘⇧R)"))
        if alert.runModal() == .alertFirstButtonReturn {
            onHardReloadWebUI?()
        }
    }

    func openLogsFolder() {
        let dir = ConfigStore.shared.logDirPath
        if !FileManager.default.fileExists(atPath: dir) {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: dir, isDirectory: true))
    }

    func save() {
        let cfg = ConfigStore.shared
        let oldRoot = cfg.invokeRoot
        let oldPort = cfg.port
        let oldArgs = cfg.extraLaunchArgs
        let oldLAN = cfg.allowLANAccess
        let oldPyPI = cfg.effectivePyPIIndexURL
        let oldHF = cfg.effectiveHFEndpoint
        let oldProxy = cfg.effectiveDownloadProxy

        let trimmedRoot = invokeRoot.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedRoot.isEmpty {
            cfg.invokeRoot = trimmedRoot
        }
        if let parsedPort = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)),
           (1024...65535).contains(parsedPort) {
            cfg.port = parsedPort
        }
        cfg.extraLaunchArgs = extraLaunchArgs.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.preferredTerminal = preferredTerminal
        cfg.appLanguage = appLanguage
        cfg.pypiMirrorPreset = pypiMirrorPreset
        cfg.customPyPIIndexURL = customPyPIIndexURL
        cfg.hfMirrorPreset = hfMirrorPreset
        cfg.customHFEndpoint = customHFEndpoint
        cfg.downloadProxy = downloadProxy

        cfg.compactTitlebar = compactTitlebar
        cfg.globalHotkeyEnabled = globalHotkeyEnabled
        cfg.smartQuitProtection = smartQuitProtection
        cfg.preventSleepWhileBusy = preventSleepWhileBusy
        cfg.autoCheckUpdates = autoCheckUpdates
        cfg.allowLANAccess = allowLANAccess
        cfg.launchAtLogin = launchAtLogin
        cfg.webInspectorEnabled = webInspectorEnabled

        let yamlChanged = saveYamlIfNeeded(invokeRoot: cfg.invokeRoot)

        let needsRestart = (cfg.invokeRoot != oldRoot)
            || (cfg.port != oldPort)
            || (cfg.extraLaunchArgs != oldArgs)
            || (cfg.allowLANAccess != oldLAN)
            || (cfg.effectivePyPIIndexURL != oldPyPI)
            || (cfg.effectiveHFEndpoint != oldHF)
            || (cfg.effectiveDownloadProxy != oldProxy)
            || yamlChanged

        if cfg.allowLANAccess && (!oldLAN || yamlChanged) {
            MultiuserPromptFlow.warnIfLANWithSingleUser(invokeRoot: cfg.invokeRoot)
        }

        onSaveComplete?(needsRestart)
    }

    private func saveYamlIfNeeded(invokeRoot: String) -> Bool {
        guard yamlLoaded else { return false }
        let desired: [String: String] = [
            "precision": yamlPrecision,
            "device_working_mem_gb": yamlDeviceWorkingMemGB,
            "model_cache_keep_alive_min": yamlModelCacheKeepAliveMin,
            "clear_vram_after_session": yamlClearVramAfterSession ? "true" : "false",
            "auto_tiled_decode": yamlAutoTiledDecode ? "true" : "false",
            "enable_partial_loading": yamlEnablePartialLoading ? "true" : "false",
            "models_dir": yamlModelsDir,
            "outputs_dir": yamlOutputsDir,
            "multiuser": yamlMultiuser ? "true" : "false",
            "image_index_enabled": yamlImageIndexEnabled ? "true" : "false",
            "clear_queue_on_startup": yamlClearQueueOnStartup ? "true" : "false",
            "scan_models_on_startup": yamlScanModelsOnStartup ? "true" : "false"
        ]
        let changes = InvokeYamlConfig.diffChanges(loaded: loadedYamlValues, desired: desired)

        guard !changes.isEmpty else { return false }
        let existing = InvokeYamlConfig.readContent(invokeRoot: invokeRoot)
        let updated = InvokeYamlConfig.applyingChanges(in: existing, changes: changes)
        do {
            try InvokeYamlConfig.writeContent(updated, invokeRoot: invokeRoot)
            loadedYamlValues = InvokeYamlConfig.parseTopLevelValues(from: updated)
            return true
        } catch {
            return false
        }
    }
}

struct PreferencesRootView: View {
    @ObservedObject var model: PreferencesViewModel
    private let bistreInk = Color(red: 0.710, green: 0.427, blue: 0.239) // #b56d3d

    var body: some View {
        VStack(spacing: 0) {
            topTabBar
                .padding(.top, 16)
                .padding(.bottom, 12)
                .padding(.horizontal, 20)

            Divider()
                .opacity(0.5)

            Group {
                switch model.selectedTab {
                case .general:
                    generalTab
                case .backendNetwork:
                    backendNetworkTab
                case .engineConfig:
                    engineConfigTab
                case .advanced:
                    advancedTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
                .opacity(0.5)

            footerBar
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
        .tint(bistreInk)
        .id(model.l10nVersion)
    }

    // MARK: - Top Tab Bar

    private var topTabBar: some View {
        HStack(spacing: 4) {
            ForEach(PreferencesTab.allCases) { tab in
                let isSelected = (model.selectedTab == tab)
                Button {
                    model.selectedTab = tab
                    if tab == .engineConfig && !model.yamlLoaded {
                        model.loadYamlAsync()
                    } else if tab == .advanced {
                        model.refreshLocaleStatus()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.symbolName)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        Text(tab.title)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    }
                    .foregroundStyle(isSelected ? bistreInk : Color.secondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isSelected ? bistreInk.opacity(0.13) : Color.clear)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
    }

    // MARK: - Tab 0: General

    private var generalTab: some View {
        Form {
            Section(L10n.t("外观与语言", "Appearance & Language")) {
                Picker(L10n.t("界面语言", "Language"), selection: $model.appLanguage) {
                    ForEach(AppLanguage.allCases, id: \.self) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                Picker(L10n.t("首选终端", "Terminal App"), selection: $model.preferredTerminal) {
                    ForEach(PreferredTerminal.allCases, id: \.self) { term in
                        Text(term.displayName).tag(term)
                    }
                }
                Toggle(L10n.t("紧凑标题栏（增大纵向画布空间）", "Compact titlebar (more canvas space)"), isOn: $model.compactTitlebar)
            }

            Section(L10n.t("行为与系统集成", "Behavior & System")) {
                Toggle(L10n.t("全局呼出 / 隐藏快捷键 (⌃⌥I)", "Global toggle hotkey (⌃⌥I)"), isOn: $model.globalHotkeyEnabled)
                Toggle(L10n.t("生图期间阻止 Mac 休眠", "Prevent Mac sleep while generating"), isOn: $model.preventSleepWhileBusy)
                Toggle(L10n.t("任务进行中退出确认", "Confirm quit while jobs are active"), isOn: $model.smartQuitProtection)
                Toggle(L10n.t("自动静默检查更新（Bistre 与 InvokeAI）", "Automatically check for updates"), isOn: $model.autoCheckUpdates)
                Toggle(L10n.t("开机自动启动 Bistre", "Launch Bistre at login"), isOn: $model.launchAtLogin)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Tab 1: Backend & Network

    private var backendNetworkTab: some View {
        Form {
            Section {
                HStack(spacing: 8) {
                    Text(L10n.t("InvokeAI 目录", "InvokeAI Root"))
                    Spacer(minLength: 8)
                    TextField("", text: $model.invokeRoot, prompt: Text("~/InvokeAI"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 245)
                    Button(L10n.t("选择…", "Browse…")) {
                        model.browseDirectory(initial: model.invokeRoot) { path in
                            model.invokeRoot = path
                            model.loadYamlAsync()
                        }
                    }
                }
                HStack(spacing: 6) {
                    Image(systemName: model.isRootValid ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(model.isRootValid ? .green : .red)
                        .font(.system(size: 11.5))
                    Text(
                        model.isRootValid
                            ? L10n.t("已检测到 .venv/bin/invokeai-web 可执行环境", "Found .venv/bin/invokeai-web")
                            : L10n.t("未找到 .venv/bin/invokeai-web，请检查目录路径", ".venv/bin/invokeai-web not found")
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(model.isRootValid ? Color.secondary : Color.red)
                }

                HStack {
                    Text(L10n.t("服务端口", "Server Port"))
                    Spacer()
                    TextField("", text: $model.portText, prompt: Text("9090"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 84)
                }

                Toggle(L10n.t("允许局域网访问 (0.0.0.0)", "Allow LAN access (0.0.0.0)"), isOn: $model.allowLANAccess)
            } header: {
                Text(L10n.t("运行环境", "Runtime"))
            }

            Section {
                Picker(L10n.t("PyPI 镜像源", "PyPI Mirror"), selection: $model.pypiMirrorPreset) {
                    ForEach(PyPIMirrorPreset.allCases, id: \.self) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                if model.pypiMirrorPreset == .custom {
                    TextField("", text: $model.customPyPIIndexURL, prompt: Text("https://pypi.tuna.tsinghua.edu.cn/simple"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                }

                Picker(L10n.t("模型镜像 (HF)", "HF Mirror"), selection: $model.hfMirrorPreset) {
                    ForEach(HFMirrorPreset.allCases, id: \.self) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                if model.hfMirrorPreset == .custom {
                    TextField("", text: $model.customHFEndpoint, prompt: Text("https://hf-mirror.com"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                }

                HStack(spacing: 8) {
                    Text(L10n.t("模型下载代理", "Download Proxy"))
                    Spacer(minLength: 8)
                    TextField("", text: $model.downloadProxy, prompt: Text("http://127.0.0.1:7890"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 210)
                    Button(L10n.t("系统代理", "Detect")) {
                        model.detectSystemProxy()
                    }
                }
            } header: {
                Text(L10n.t("镜像源与下载代理", "Mirrors & Download Proxy"))
            } footer: {
                Text(L10n.t(
                    "HF 镜像加速 Hugging Face 且不耗代理流量；下载代理可选，用于 Civitai / 直链来源（留空即直连）。修改上述网络项后保存将重启 InvokeAI。",
                    "HF Mirror accelerates Hugging Face without proxy traffic. Download Proxy is optional for Civitai/direct URLs. Saving network changes restarts InvokeAI."
                ))
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Tab 2: Engine Config (invokeai.yaml)

    private var engineConfigTab: some View {
        Form {
            Section(L10n.t("统一内存与精度", "Unified Memory & Precision")) {
                Picker(L10n.t("计算精度 (precision)", "Precision"), selection: $model.yamlPrecision) {
                    ForEach(["auto", "float32", "float16", "bfloat16"], id: \.self) { opt in
                        Text(opt).tag(opt)
                    }
                }
                HStack {
                    Text(L10n.t("工作显存预留 (GB)", "Working Memory (GB)"))
                    Spacer()
                    TextField("", text: $model.yamlDeviceWorkingMemGB, prompt: Text("3"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 84)
                }
                HStack {
                    Text(L10n.t("模型缓存保活 (分钟)", "Model Cache Keep-Alive (min)"))
                    Spacer()
                    TextField("", text: $model.yamlModelCacheKeepAliveMin, prompt: Text("5"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 84)
                }
                Toggle(L10n.t("会话后清理显存", "Clear VRAM after session"), isOn: $model.yamlClearVramAfterSession)
                Toggle(L10n.t("自动分块解码（大图省内存）", "Auto tiled decode"), isOn: $model.yamlAutoTiledDecode)
                Toggle(L10n.t("启用模型分段加载", "Enable partial loading"), isOn: $model.yamlEnablePartialLoading)
            }

            Section(L10n.t("存储目录", "Storage Directories")) {
                HStack(spacing: 8) {
                    Text(L10n.t("模型目录", "Models Dir"))
                    Spacer(minLength: 8)
                    TextField("", text: $model.yamlModelsDir, prompt: Text("models"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                    Button(L10n.t("选择…", "Browse…")) {
                        model.browseDirectory(initial: model.yamlModelsDir) { model.yamlModelsDir = $0 }
                    }
                }
                HStack(spacing: 8) {
                    Text(L10n.t("出图目录", "Outputs Dir"))
                    Spacer(minLength: 8)
                    TextField("", text: $model.yamlOutputsDir, prompt: Text("outputs"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                    Button(L10n.t("选择…", "Browse…")) {
                        model.browseDirectory(initial: model.yamlOutputsDir) { model.yamlOutputsDir = $0 }
                    }
                }
            }

            Section {
                Toggle(L10n.t("多用户登录模式 (multiuser)", "Multiuser mode"), isOn: $model.yamlMultiuser)
                Toggle(L10n.t("启用图片索引", "Enable image index"), isOn: $model.yamlImageIndexEnabled)
                Toggle(L10n.t("启动时清空队列", "Clear queue on startup"), isOn: $model.yamlClearQueueOnStartup)
                Toggle(L10n.t("启动时扫描模型目录", "Scan models on startup"), isOn: $model.yamlScanModelsOnStartup)
            } header: {
                Text(L10n.t("启动与后台行为", "Startup & Background"))
            } footer: {
                Text(L10n.t(
                    "无损保留 invokeai.yaml 原有注释与未纳管字段（跳过 host / port），保存修改后将重启 InvokeAI 生效。",
                    "Preserves existing comments and unmanaged keys in invokeai.yaml (skipping host/port). Saving changes restarts InvokeAI."
                ))
            }

            Section {
                HStack {
                    Button(L10n.t("恢复默认", "Reset Defaults")) {
                        model.resetYamlDefaults()
                    }
                    Spacer()
                    Button(L10n.t("打开 invokeai.yaml", "Open invokeai.yaml")) {
                        model.openYamlFile()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Tab 3: Advanced

    private var advancedTab: some View {
        Form {
            Section(L10n.t("调试与启动参数", "Debugging & CLI")) {
                HStack(spacing: 8) {
                    Text(L10n.t("额外启动参数", "Extra CLI Args"))
                    Spacer(minLength: 8)
                    TextField("", text: $model.extraLaunchArgs, prompt: Text(L10n.t("可选，例如 --web-legacy", "Optional, e.g. --web-legacy")))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 260)
                }
                Toggle(L10n.t("启用 Web 检查器（前端右键检查元素）", "Enable Web Inspector (Inspect Element)"), isOn: $model.webInspectorEnabled)
            }

            Section {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.t("增强简体中文界面补丁", "Enhanced Simplified Chinese Patch"))
                            .font(.system(size: 13, weight: .medium))
                        Text(
                            model.localePatchApplied
                                ? L10n.t("当前状态：已应用（基准 InvokeAI \(WebUILocalePatcher.baseInvokeVersion)）", "Status: Applied (base InvokeAI \(WebUILocalePatcher.baseInvokeVersion))")
                                : L10n.t("当前状态：未应用（基准 InvokeAI \(WebUILocalePatcher.baseInvokeVersion)）", "Status: Not applied (base InvokeAI \(WebUILocalePatcher.baseInvokeVersion))")
                        )
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L10n.t("应用补丁", "Apply")) {
                        model.applyZhLocalePatch()
                    }
                    .disabled(!model.localePatchHasBundle || model.isPatchingLocale)

                    Button(L10n.t("恢复原版", "Restore")) {
                        model.restoreZhLocalePatch()
                    }
                    .disabled(!model.localePatchHasBackup || model.isPatchingLocale)
                }

                if let msg = model.localeStatusMessage {
                    HStack(spacing: 8) {
                        Text(msg)
                            .font(.system(size: 11.5))
                            .foregroundStyle(bistreInk)
                        Spacer(minLength: 6)
                        Button(L10n.t("强制刷新页面", "Force Reload")) {
                            model.onHardReloadWebUI?()
                        }
                        .controlSize(.small)
                    }
                }
            } header: {
                Text(L10n.t("InvokeAI WebUI 中文界面", "InvokeAI WebUI Localization"))
            } footer: {
                Text(L10n.t(
                    "译文由 AI 生成，未经人工校对。首次应用前自动备份原始文件；应用或还原后请在主窗口按 ⌘⇧R 强制刷新。",
                    "Translations are AI-generated without manual proofreading. Originals are backed up before patching; press ⌘⇧R in the main window to reload."
                ))
            }

            Section(L10n.t("运行日志", "Logs")) {
                HStack {
                    Text(L10n.t("日志目录", "Logs Folder"))
                    Spacer()
                    Text("~/Library/Logs/Bistre")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Button(L10n.t("在访达中打开", "Reveal")) {
                        model.openLogsFolder()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        HStack(spacing: 10) {
            if let feedback = model.saveFeedbackText {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                        .font(.system(size: 12))
                    Text(feedback)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .transition(.opacity)
            } else {
                Button("Bistre v\(AboutWindowController.appVersionString)") {
                    model.onShowAbout?()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.tertiary)
            }

            Spacer()

            Button(L10n.t("关闭", "Close")) {
                model.onCancel?()
            }
            .keyboardShortcut(.cancelAction)

            Button {
                model.save()
            } label: {
                Text(L10n.t("保存设置", "Save"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(model.isRootValid ? bistreInk : Color.gray.opacity(0.4))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!model.isRootValid)
            .keyboardShortcut(.defaultAction)
        }
    }
}
