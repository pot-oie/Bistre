import BistreCore
import Cocoa
import SwiftUI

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
        didSet { scheduleLoad() }
    }
    @Published var isRootValid: Bool = false
    @Published var isLoadingRoot = false
    @Published var runningPort: Int?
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
    @Published var yamlAutoTiledDecode: Bool = true
    @Published var yamlEnablePartialLoading: Bool = true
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

    @Published var isSaving = false
    @Published var settingsError: String?
    private var snapshot: EngineSettings?
    private var initialTerminal: PreferredTerminal = .terminal
    private var initialRoot = ""
    private var initialPreferences: [String] = []
    private var preferenceValues: [String] {
        let flags = [compactTitlebar, globalHotkeyEnabled, preventSleepWhileBusy, smartQuitProtection,
                     autoCheckUpdates, launchAtLogin, allowLANAccess, webInspectorEnabled]
        return [portText, appLanguage.rawValue,
                pypiMirrorPreset.rawValue, customPyPIIndexURL, hfMirrorPreset.rawValue, customHFEndpoint,
                downloadProxy, extraLaunchArgs] + flags.map { String($0) }
    }
    var hasEdits: Bool {
        if isDevPreview { return false }
        return resetRequested || (yamlLoaded && baseline != formValues) || preferenceValues != initialPreferences ||
        initialRoot != invokeRoot || initialTerminal != preferredTerminal
    }
    private var baseline: [String: String] = [:]
    private var resetRequested = false
    private var revision = UUID()
    private var pendingLoad: DispatchWorkItem?
    var canSave: Bool { !isDevPreview && isRootValid && yamlLoaded && !isSaving && !isPatchingLocale }
    var rootPath: String {
        (invokeRoot.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
    }
    var canModifyInstallation: () -> Bool = { true }

    var onSaveComplete: ((Bool) -> Void)?
    var onCancel: (() -> Void)?
    var onShowAbout: (() -> Void)?
    var onHardReloadWebUI: (() -> Void)?
    weak var hostWindow: NSWindow?

    func loadFromStore() {
        guard !isSaving, !isPatchingLocale else { return }
        let cfg = ConfigStore.shared
        appLanguage = cfg.appLanguage
        preferredTerminal = cfg.storedTerminal ?? .terminal
        compactTitlebar = cfg.compactTitlebar
        globalHotkeyEnabled = !isDevPreview && cfg.globalHotkeyEnabled
        preventSleepWhileBusy = cfg.preventSleepWhileBusy
        smartQuitProtection = cfg.smartQuitProtection
        autoCheckUpdates = !isDevPreview && cfg.autoCheckUpdates
        launchAtLogin = !isDevPreview && cfg.launchAtLogin

        invokeRoot = isDevPreview ? "~/Bistre Dev" : cfg.invokeRoot
        portText = String(cfg.port)
        allowLANAccess = cfg.allowLANAccess
        pypiMirrorPreset = cfg.pypiMirrorPreset
        customPyPIIndexURL = cfg.customPyPIIndexURL
        hfMirrorPreset = cfg.hfMirrorPreset
        customHFEndpoint = cfg.customHFEndpoint
        downloadProxy = cfg.downloadProxy

        extraLaunchArgs = cfg.extraLaunchArgs
        webInspectorEnabled = cfg.webInspectorEnabled

        initialRoot = invokeRoot
        initialTerminal = preferredTerminal
        initialPreferences = preferenceValues
        if !isDevPreview && cfg.storedTerminal == nil {
            let ticket = revision
            EngineSettings.io.async { [weak self] in
                let detected = cfg.preferredTerminal
                DispatchQueue.main.async {
                    guard let self, self.revision == ticket, self.preferredTerminal == .terminal else { return }
                    self.preferredTerminal = detected
                    self.initialTerminal = detected
                }
            }
        }
        saveFeedbackText = nil
        l10nVersion += 1
    }

    func refreshLocalization() {
        refreshLocaleStatus()
        l10nVersion += 1
    }

    private func scheduleLoad() {
        if isDevPreview {
            applyYamlValues([:])
            yamlLoaded = true
            return
        }
        pendingLoad?.cancel()
        revision = UUID()
        let ticket = revision
        let root = rootPath
        snapshot = nil
        baseline = [:]
        resetRequested = false
        settingsError = nil
        saveFeedbackText = nil
        yamlLoaded = false
        isRootValid = false
        localePatchHasBundle = false
        localePatchHasBackup = false
        localePatchApplied = false
        localeStatusMessage = nil
        applyYamlValues([:])
        isLoadingRoot = root.hasPrefix("/")
        guard isLoadingRoot else { return }
        let work = DispatchWorkItem { [weak self] in
            let valid = FileManager.default.isExecutableFile(atPath: "\(root)/.venv/bin/invokeai-web")
            let result = Result { try EngineSettings.load(root) }
            DispatchQueue.main.async {
                guard let self, self.revision == ticket else { return }
                self.isLoadingRoot = false
                self.isRootValid = valid
                switch result {
                case .success(let loaded):
                    self.snapshot = loaded
                    self.applyYamlValues(loaded.values)
                    self.baseline = self.formValues
                    self.yamlLoaded = true
                    self.refreshLocaleStatus()
                case .failure(let error):
                    self.settingsError = error.localizedDescription
                }
            }
        }
        pendingLoad = work
        EngineSettings.io.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    private func applyYamlValues(_ values: [String: String]) {
        yamlPrecision = values["precision"] ?? "auto"
        yamlDeviceWorkingMemGB = values["device_working_mem_gb"] ?? ""
        yamlModelCacheKeepAliveMin = values["model_cache_keep_alive_min"] ?? ""
        yamlClearVramAfterSession = (values["clear_vram_after_session"]?.lowercased() == "true")
        yamlAutoTiledDecode = (values["auto_tiled_decode"] ?? "true").lowercased() == "true"
        yamlEnablePartialLoading = (values["enable_partial_loading"] ?? "true").lowercased() == "true"
        yamlModelsDir = values["models_dir"] ?? ""
        yamlOutputsDir = values["outputs_dir"] ?? ""
        yamlMultiuser = (values["multiuser"] ?? "true").lowercased() == "true"
        yamlImageIndexEnabled = (values["image_index_enabled"] ?? "true").lowercased() == "true"
        yamlClearQueueOnStartup = (values["clear_queue_on_startup"]?.lowercased() == "true")
        yamlScanModelsOnStartup = (values["scan_models_on_startup"]?.lowercased() == "true")
    }

    func resetYamlDefaults() {
        resetRequested = true
        applyYamlValues([:])
    }

    func openYamlFile() {
        guard let snapshot else { return }
        let root = snapshot.root
        let ticket = revision
        EngineSettings.io.async { [weak self] in
            do {
                let url = InvokeYamlConfig.yamlFileURL(invokeRoot: root)
                if !FileManager.default.fileExists(atPath: url.path) {
                    try Data("schema_version: 4.0.3\n".utf8).write(to: url, options: .withoutOverwriting)
                }
                let next = try EngineSettings.load(root)
                DispatchQueue.main.async {
                    guard let self, self.revision == ticket else { return }
                    if snapshot.source.isEmpty && next.values.keys.sorted() == ["schema_version"] { self.snapshot = next }
                    NSWorkspace.shared.open(url)
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self, self.revision == ticket else { return }
                    self.settingsError = error.localizedDescription
                }
            }
        }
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
        guard selectedTab == .advanced, isRootValid else { return }
        let root = rootPath
        let ticket = revision
        guard !root.isEmpty else { return }
        EngineSettings.io.async { [weak self] in
            let backup = WebUILocalePatcher.hasBackup(invokeRoot: root)
            let bundle = WebUILocalePatcher.bundledLocalesURL() != nil
            DispatchQueue.main.async {
                guard let self, self.revision == ticket else { return }
                self.localePatchApplied = backup
                self.localePatchHasBackup = backup
                self.localePatchHasBundle = bundle
            }
        }
    }

    func applyZhLocalePatch() {
        guard canSave, canModifyInstallation() else { NSSound.beep(); return }
        let root = rootPath
        isPatchingLocale = true
        localeStatusMessage = L10n.t("正在应用增强中文界面…", "Applying enhanced zh-CN patch…")

        EngineSettings.io.async { [weak self] in
            do {
                let report = try WebUILocalePatcher.apply(invokeRoot: root)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isPatchingLocale = false
                    ConfigStore.shared.localePatchRoot = root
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
        guard canSave, canModifyInstallation() else { NSSound.beep(); return }
        let root = rootPath
        isPatchingLocale = true
        localeStatusMessage = L10n.t("正在恢复官方原版界面…", "Restoring official locales…")

        EngineSettings.io.async { [weak self] in
            do {
                try WebUILocalePatcher.restore(invokeRoot: root)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isPatchingLocale = false
                    if ConfigStore.shared.localePatchRoot == root { ConfigStore.shared.localePatchRoot = nil }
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
        EngineSettings.io.async {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            DispatchQueue.main.async { NSWorkspace.shared.open(URL(fileURLWithPath: dir, isDirectory: true)) }
        }
    }

    func save() {
        guard canSave, let snapshot, snapshot.root == rootPath else { return }
        guard initialRoot == ConfigStore.shared.invokeRoot else {
            settingsError = L10n.t("当前安装目录已更改，请重新打开设置。", "Installation changed. Reopen Settings.")
            return
        }
        guard canModifyInstallation() else {
            settingsError = L10n.t("请等待当前操作完成。", "Wait for the current operation to finish.")
            return
        }
        guard let port = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)), (1024...65535).contains(port) else {
            settingsError = L10n.t("端口范围为 1024–65535。", "Use a port from 1024 to 65535.")
            return
        }
        let root = rootPath
        let login = launchAtLogin
        let edited = formValues.filter { resetRequested || baseline[$0.key] != $0.value }
        let changes = InvokeYamlConfig.diffChanges(loaded: snapshot.values, desired: edited, reset: resetRequested)
        isSaving = true
        settingsError = nil
        saveFeedbackText = nil
        EngineSettings.io.async { [weak self] in
            let result = Result { () throws -> EngineSettings in
                guard FileManager.default.isExecutableFile(atPath: "\(root)/.venv/bin/invokeai-web") else {
                    throw SettingsFailure(L10n.t("未找到 InvokeAI。", "InvokeAI executable not found."))
                }
                return try snapshot.commit(root: root, changes: changes)
            }
            var loginError: String?
            if case .success = result {
                do { try ConfigStore.shared.setLaunchAtLogin(login) }
                catch { loginError = error.localizedDescription }
            }
            let errorMessage = loginError
            DispatchQueue.main.async {
                guard let self else { return }
                self.isSaving = false
                guard root == self.rootPath else { return }
                switch result {
                case .success(let saved):
                    if let errorMessage {
                        self.settingsError = L10n.t("其他设置已保存，登录项设置失败。", "Other settings saved. Login item failed. ") + errorMessage
                        self.launchAtLogin = ConfigStore.shared.launchAtLogin
                    }
                    self.snapshot = saved
                    self.applyYamlValues(saved.values)
                    self.baseline = self.formValues
                    self.resetRequested = false
                    self.commitPreferences(root: root, port: port, yamlChanged: saved.source != snapshot.source,
                                           values: saved.values)
                case .failure(let error):
                    self.settingsError = error.localizedDescription
                }
            }
        }
    }

    private func commitPreferences(root: String, port: Int, yamlChanged: Bool, values: [String: String]) {
        let cfg = ConfigStore.shared
        let oldRoot = cfg.invokeRoot
        let oldPort = cfg.port
        let oldArgs = cfg.extraLaunchArgs
        let oldLAN = cfg.allowLANAccess
        let oldPyPI = cfg.effectivePyPIIndexURL
        let oldHF = cfg.effectiveHFEndpoint
        let oldProxy = cfg.effectiveDownloadProxy

        cfg.invokeRoot = root
        cfg.port = port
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
        cfg.webInspectorEnabled = webInspectorEnabled


        let needsRestart = (cfg.invokeRoot != oldRoot)
            || (cfg.port != oldPort)
            || (cfg.extraLaunchArgs != oldArgs)
            || (cfg.allowLANAccess != oldLAN)
            || (cfg.effectivePyPIIndexURL != oldPyPI)
            || (cfg.effectiveHFEndpoint != oldHF)
            || (cfg.effectiveDownloadProxy != oldProxy)
            || yamlChanged

        if cfg.allowLANAccess && (!oldLAN || yamlChanged || oldRoot != root) {
            MultiuserPromptFlow.warnIfLANWithSingleUser(values: values)
        }

        if invokeRoot != root { invokeRoot = root }
        initialRoot = invokeRoot
        initialTerminal = preferredTerminal
        initialPreferences = preferenceValues
        onSaveComplete?(needsRestart)
    }

    private var formValues: [String: String] {
        [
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
    }
}
