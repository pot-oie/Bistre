import Foundation
import ServiceManagement

public enum PreferredTerminal: String, CaseIterable {
    case ghostty = "Ghostty"
    case terminal = "Terminal"
    case iterm = "iTerm"
    case warp = "Warp"

    public var displayName: String {
        switch self {
        case .ghostty: return "Ghostty"
        case .terminal: return L10n.t("系统终端 (Terminal.app)", "Terminal.app")
        case .iterm: return "iTerm2"
        case .warp: return "Warp"
        }
    }
}

public enum PyPIMirrorPreset: String, CaseIterable {
    case official = "official"
    case tuna = "tuna"
    case aliyun = "aliyun"
    case ustc = "ustc"
    case custom = "custom"

    public var displayName: String {
        switch self {
        case .official: return L10n.t("官方默认 (pypi.org)", "Official (pypi.org)")
        case .tuna: return L10n.t("清华 TUNA 镜像", "Tsinghua TUNA Mirror")
        case .aliyun: return L10n.t("阿里云镜像", "Aliyun Mirror")
        case .ustc: return L10n.t("中科大 USTC 镜像", "USTC Mirror")
        case .custom: return L10n.t("自定义…", "Custom…")
        }
    }

    public var presetURL: String? {
        switch self {
        case .official: return nil
        case .tuna: return "https://pypi.tuna.tsinghua.edu.cn/simple"
        case .aliyun: return "https://mirrors.aliyun.com/pypi/simple/"
        case .ustc: return "https://pypi.mirrors.ustc.edu.cn/simple/"
        case .custom: return nil
        }
    }
}

public enum HFMirrorPreset: String, CaseIterable {
    case official = "official"
    case hfMirror = "hf-mirror"
    case custom = "custom"

    public var displayName: String {
        switch self {
        case .official: return L10n.t("官方默认 (huggingface.co)", "Official (huggingface.co)")
        case .hfMirror: return L10n.t("HF-Mirror 国内镜像", "HF-Mirror (hf-mirror.com)")
        case .custom: return L10n.t("自定义…", "Custom…")
        }
    }

    public var presetURL: String? {
        switch self {
        case .official: return nil
        case .hfMirror: return "https://hf-mirror.com"
        case .custom: return nil
        }
    }
}

public final class ConfigStore {
    public static let shared = ConfigStore()

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private enum Keys {
        static let invokeRoot = "invoke.rootPath"
        static let host = "invoke.host"
        static let port = "invoke.port"
        static let extraLaunchArgs = "invoke.extraLaunchArgs"
        static let preferredTerminal = "invoke.preferredTerminal"
        static let appLanguage = "invoke.appLanguage"
        static let webInspectorEnabled = "invoke.webInspectorEnabled"
        static let smartQuitProtection = "invoke.smartQuitProtection"
        static let preventSleepWhileBusy = "invoke.preventSleepWhileBusy"
        static let allowLANAccess = "invoke.allowLANAccess"
        static let compactTitlebar = "invoke.compactTitlebar"
        static let globalHotkeyEnabled = "invoke.globalHotkeyEnabled"
        static let webPageZoom = "invoke.webPageZoom"
        static let themeHex = "invoke.themeBgHex"
        static let themeIsDark = "invoke.themeIsDark"
        static let pypiMirrorPreset = "invoke.pypiMirrorPreset"
        static let customPyPIIndexURL = "invoke.customPyPIIndexURL"
        static let hfMirrorPreset = "invoke.hfMirrorPreset"
        static let customHFEndpoint = "invoke.customHFEndpoint"
        static let downloadProxy = "invoke.downloadProxy"
        static let autoCheckUpdates = "invoke.autoCheckUpdates"
        static let lastBistreUpdateCheckAt = "invoke.lastBistreUpdateCheckAt"
        static let lastInvokeUpdateCheckAt = "invoke.lastInvokeUpdateCheckAt"
        static let ignoredBistreVersion = "invoke.ignoredBistreVersion"
        static let ignoredInvokeVersion = "invoke.ignoredInvokeVersion"
        static let savedWindowFrame = "invoke.mainWindowFrame"
        static let savedWindowFullScreen = "invoke.mainWindowFullScreen"
        static let savedConsoleFrame = "invoke.consoleWindowFrame"
        static let lastUploadDirectory = "invoke.lastUploadDirectory"
        static let lastExportDirectory = "invoke.lastExportDirectory"
        static let didDismissMultiuserPrompt = "invoke.didDismissMultiuserPrompt"
        static let localePatchRoot = "invoke.localePatchRoot"
        static let zhCNLocalePatchVersion = "invoke.zhCNLocalePatchVersion"
    }

    public var invokeRoot: String {
        get { defaults.string(forKey: Keys.invokeRoot) ?? "\(NSHomeDirectory())/InvokeAI" }
        set { defaults.set(newValue, forKey: Keys.invokeRoot) }
    }

    public var host: String {
        get { defaults.string(forKey: Keys.host) ?? "127.0.0.1" }
        set { defaults.set(newValue, forKey: Keys.host) }
    }

    public var port: Int {
        get {
            let stored = defaults.integer(forKey: Keys.port)
            return (1...65535).contains(stored) ? stored : 9090
        }
        set { defaults.set(newValue, forKey: Keys.port) }
    }

    public var extraLaunchArgs: String {
        get { defaults.string(forKey: Keys.extraLaunchArgs) ?? "" }
        set { defaults.set(newValue, forKey: Keys.extraLaunchArgs) }
    }

    public var storedTerminal: PreferredTerminal? {
        defaults.string(forKey: Keys.preferredTerminal).flatMap(PreferredTerminal.init(rawValue:))
    }

    public var preferredTerminal: PreferredTerminal {
        get {
            if let storedTerminal { return storedTerminal }
            if FileManager.default.fileExists(atPath: "/Applications/Ghostty.app") {
                return .ghostty
            }
            return .terminal
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.preferredTerminal) }
    }

    public var appLanguage: AppLanguage {
        get {
            if let raw = defaults.string(forKey: Keys.appLanguage),
               let val = AppLanguage(rawValue: raw) {
                return val
            }
            return .system
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.appLanguage) }
    }

    public var webInspectorEnabled: Bool {
        get { defaults.bool(forKey: Keys.webInspectorEnabled) }
        set { defaults.set(newValue, forKey: Keys.webInspectorEnabled) }
    }

    /// Only prompt before quitting if InvokeAI currently has active/queued generation jobs.
    public var smartQuitProtection: Bool {
        get {
            if defaults.object(forKey: Keys.smartQuitProtection) == nil { return true }
            return defaults.bool(forKey: Keys.smartQuitProtection)
        }
        set { defaults.set(newValue, forKey: Keys.smartQuitProtection) }
    }

    /// Automatically hold an IOPMAssertion while InvokeAI's generation queue is busy.
    public var preventSleepWhileBusy: Bool {
        get {
            if defaults.object(forKey: Keys.preventSleepWhileBusy) == nil { return true }
            return defaults.bool(forKey: Keys.preventSleepWhileBusy)
        }
        set { defaults.set(newValue, forKey: Keys.preventSleepWhileBusy) }
    }

    /// Bind backend to 0.0.0.0 so iPad/mobile devices on the same LAN can access InvokeAI.
    public var allowLANAccess: Bool {
        get { defaults.bool(forKey: Keys.allowLANAccess) }
        set { defaults.set(newValue, forKey: Keys.allowLANAccess) }
    }

    public var compactTitlebar: Bool {
        get {
            if defaults.object(forKey: Keys.compactTitlebar) == nil { return true }
            return defaults.bool(forKey: Keys.compactTitlebar)
        }
        set { defaults.set(newValue, forKey: Keys.compactTitlebar) }
    }

    public var globalHotkeyEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.globalHotkeyEnabled) == nil { return true }
            return defaults.bool(forKey: Keys.globalHotkeyEnabled)
        }
        set { defaults.set(newValue, forKey: Keys.globalHotkeyEnabled) }
    }

    public var webPageZoom: Double {
        get {
            let stored = defaults.double(forKey: Keys.webPageZoom)
            if stored < 0.6 || stored > 2.0 { return 1.0 }
            return stored
        }
        set {
            let clamped = min(2.0, max(0.6, newValue))
            defaults.set(clamped, forKey: Keys.webPageZoom)
        }
    }

    public var savedThemeHex: String {
        get { defaults.string(forKey: Keys.themeHex).flatMap { WebPageRole.validTheme($0) ? $0 : nil } ?? "#1e1e2e" }
        set { defaults.set(newValue, forKey: Keys.themeHex) }
    }

    public var savedThemeIsDark: Bool {
        get {
            if defaults.object(forKey: Keys.themeIsDark) == nil { return true }
            return defaults.bool(forKey: Keys.themeIsDark)
        }
        set { defaults.set(newValue, forKey: Keys.themeIsDark) }
    }

    public var pypiMirrorPreset: PyPIMirrorPreset {
        get {
            if let raw = defaults.string(forKey: Keys.pypiMirrorPreset),
               let val = PyPIMirrorPreset(rawValue: raw) {
                return val
            }
            return .official
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.pypiMirrorPreset) }
    }

    public var customPyPIIndexURL: String {
        get { defaults.string(forKey: Keys.customPyPIIndexURL) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.customPyPIIndexURL) }
    }

    public var effectivePyPIIndexURL: String? {
        switch pypiMirrorPreset {
        case .official:
            return nil
        case .custom:
            let trimmed = customPyPIIndexURL.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        default:
            return pypiMirrorPreset.presetURL
        }
    }

    public var hfMirrorPreset: HFMirrorPreset {
        get {
            if let raw = defaults.string(forKey: Keys.hfMirrorPreset),
               let val = HFMirrorPreset(rawValue: raw) {
                return val
            }
            return .official
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.hfMirrorPreset) }
    }

    public var customHFEndpoint: String {
        get { defaults.string(forKey: Keys.customHFEndpoint) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.customHFEndpoint) }
    }

    /// Optional proxy URL injected as INVOKEAI_DOWNLOAD_PROXY for InvokeAI's model downloader.
    public var downloadProxy: String {
        get { defaults.string(forKey: Keys.downloadProxy) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.downloadProxy) }
    }

    public var effectiveDownloadProxy: String? {
        Self.normalizedProxyURL(downloadProxy)
    }

    /// Pure normalization helper: trims whitespace, strips trailing slashes, and prepends `http://` when no scheme is provided.
    public static func normalizedProxyURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let stripped = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !stripped.isEmpty else { return nil }
        if stripped.contains("://") {
            return stripped
        }
        return "http://\(stripped)"
    }

    /// Redacts embedded credentials (e.g. `http://user:pass@host:port` -> `http://***@host:port`) for diagnostics/logs.
    public static func redactedProxyURL(_ proxy: String) -> String {
        guard var components = URLComponents(string: proxy) else { return proxy }
        if components.user != nil || components.password != nil {
            components.user = "***"
            components.password = nil
            return components.string ?? proxy
        }
        return proxy
    }

    public var autoCheckUpdates: Bool {
        get {
            if defaults.object(forKey: Keys.autoCheckUpdates) == nil { return true }
            return defaults.bool(forKey: Keys.autoCheckUpdates)
        }
        set { defaults.set(newValue, forKey: Keys.autoCheckUpdates) }
    }

    public var lastBistreUpdateCheckAt: TimeInterval {
        get { defaults.double(forKey: Keys.lastBistreUpdateCheckAt) }
        set { defaults.set(newValue, forKey: Keys.lastBistreUpdateCheckAt) }
    }

    public var lastInvokeUpdateCheckAt: TimeInterval {
        get { defaults.double(forKey: Keys.lastInvokeUpdateCheckAt) }
        set { defaults.set(newValue, forKey: Keys.lastInvokeUpdateCheckAt) }
    }

    public var ignoredBistreVersion: String? {
        get {
            let v = defaults.string(forKey: Keys.ignoredBistreVersion)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (v?.isEmpty == false) ? v : nil
        }
        set { defaults.set(newValue, forKey: Keys.ignoredBistreVersion) }
    }

    public var ignoredInvokeVersion: String? {
        get {
            let v = defaults.string(forKey: Keys.ignoredInvokeVersion)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (v?.isEmpty == false) ? v : nil
        }
        set { defaults.set(newValue, forKey: Keys.ignoredInvokeVersion) }
    }

    public var savedWindowFrame: String? {
        get { defaults.string(forKey: Keys.savedWindowFrame) }
        set { defaults.set(newValue, forKey: Keys.savedWindowFrame) }
    }

    public var savedWindowFullScreen: Bool {
        get { defaults.bool(forKey: Keys.savedWindowFullScreen) }
        set { defaults.set(newValue, forKey: Keys.savedWindowFullScreen) }
    }

    public var savedConsoleFrame: String? {
        get { defaults.string(forKey: Keys.savedConsoleFrame) }
        set { defaults.set(newValue, forKey: Keys.savedConsoleFrame) }
    }

    public var lastUploadDirectory: String? {
        get { defaults.string(forKey: Keys.lastUploadDirectory) }
        set { defaults.set(newValue, forKey: Keys.lastUploadDirectory) }
    }

    public var lastExportDirectory: String? {
        get { defaults.string(forKey: Keys.lastExportDirectory) }
        set { defaults.set(newValue, forKey: Keys.lastExportDirectory) }
    }

    public var didDismissMultiuserPrompt: Bool {
        get { defaults.bool(forKey: Keys.didDismissMultiuserPrompt) }
        set { defaults.set(newValue, forKey: Keys.didDismissMultiuserPrompt) }
    }

    public var localePatchRoot: String? {
        get { defaults.string(forKey: Keys.localePatchRoot) }
        set { defaults.set(newValue, forKey: Keys.localePatchRoot) }
    }

    public var zhCNLocalePatchVersion: String? {
        get { defaults.string(forKey: Keys.zhCNLocalePatchVersion) }
        set { defaults.set(newValue, forKey: Keys.zhCNLocalePatchVersion) }
    }

    public var effectiveHFEndpoint: String? {
        let raw: String?
        switch hfMirrorPreset {
        case .official:
            raw = nil
        case .custom:
            let trimmed = customHFEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            raw = trimmed.isEmpty ? nil : trimmed
        default:
            raw = hfMirrorPreset.presetURL
        }
        return raw?.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Environment variables for configured PyPI & Hugging Face mirrors and optional InvokeAI download proxy.
    /// Injected into invokeai-web, interactive terminals, and InvokeAI updater processes.
    public func mirrorEnvironmentVariables() -> [String: String] {
        var env: [String: String] = [:]
        if let pypi = effectivePyPIIndexURL {
            env["PIP_INDEX_URL"] = pypi
            env["UV_INDEX_URL"] = pypi
            env["UV_DEFAULT_INDEX"] = pypi
        }
        if let hf = effectiveHFEndpoint {
            env["HF_ENDPOINT"] = hf
        }
        if let proxy = effectiveDownloadProxy {
            env["INVOKEAI_DOWNLOAD_PROXY"] = proxy
        }
        return env
    }

    public var launchAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    public func setLaunchAtLogin(_ enabled: Bool) throws {
        guard enabled != launchAtLogin else { return }
        if enabled { try SMAppService.mainApp.register() }
        else { try SMAppService.mainApp.unregister() }
        guard enabled == launchAtLogin else {
            throw SettingsFailure(L10n.t("请检查系统设置中的登录项。", "Check Login Items in System Settings."))
        }
    }

    // Derived paths & URLs
    public var venvPath: String { "\(invokeRoot)/.venv" }
    public var invokeBinPath: String { "\(venvPath)/bin/invokeai-web" }
    public var logDirPath: String { "\(NSHomeDirectory())/Library/Logs/Bistre" }
    public var logFilePath: String { "\(logDirPath)/invokeai.log" }
    public var outputsDirPath: String { "\(invokeRoot)/outputs" }
    public var bindHost: String { allowLANAccess ? "0.0.0.0" : host }
    public var baseURLString: String { "http://\(host):\(port)" }
    public var baseURL: URL { URL(string: baseURLString)! }
    public var healthURL: URL { URL(string: "\(baseURLString)/api/v1/app/version")! }
    public var queueStatusURL: URL { URL(string: "\(baseURLString)/api/v1/queue/default/status")! }
}
