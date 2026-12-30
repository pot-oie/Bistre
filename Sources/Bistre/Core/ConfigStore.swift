import Foundation
import ServiceManagement

enum PreferredTerminal: String, CaseIterable {
    case ghostty = "Ghostty"
    case terminal = "Terminal"
    case iterm = "iTerm"
    case warp = "Warp"

    var displayName: String {
        switch self {
        case .ghostty: return "Ghostty"
        case .terminal: return L10n.t("系统终端 (Terminal.app)", "Terminal.app")
        case .iterm: return "iTerm2"
        case .warp: return "Warp"
        }
    }
}

enum PyPIMirrorPreset: String, CaseIterable {
    case official = "official"
    case tuna = "tuna"
    case aliyun = "aliyun"
    case ustc = "ustc"
    case custom = "custom"

    var displayName: String {
        switch self {
        case .official: return L10n.t("官方默认 (pypi.org)", "Official (pypi.org)")
        case .tuna: return L10n.t("清华 TUNA 镜像", "Tsinghua TUNA Mirror")
        case .aliyun: return L10n.t("阿里云镜像", "Aliyun Mirror")
        case .ustc: return L10n.t("中科大 USTC 镜像", "USTC Mirror")
        case .custom: return L10n.t("自定义…", "Custom…")
        }
    }

    var presetURL: String? {
        switch self {
        case .official: return nil
        case .tuna: return "https://pypi.tuna.tsinghua.edu.cn/simple"
        case .aliyun: return "https://mirrors.aliyun.com/pypi/simple/"
        case .ustc: return "https://pypi.mirrors.ustc.edu.cn/simple/"
        case .custom: return nil
        }
    }
}

enum HFMirrorPreset: String, CaseIterable {
    case official = "official"
    case hfMirror = "hf-mirror"
    case custom = "custom"

    var displayName: String {
        switch self {
        case .official: return L10n.t("官方默认 (huggingface.co)", "Official (huggingface.co)")
        case .hfMirror: return L10n.t("HF-Mirror 国内镜像", "HF-Mirror (hf-mirror.com)")
        case .custom: return L10n.t("自定义…", "Custom…")
        }
    }

    var presetURL: String? {
        switch self {
        case .official: return nil
        case .hfMirror: return "https://hf-mirror.com"
        case .custom: return nil
        }
    }
}

final class ConfigStore {
    static let shared = ConfigStore()

    private let defaults = UserDefaults.standard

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
        static let savedWindowFrame = "invoke.mainWindowFrame"
        static let savedWindowFullScreen = "invoke.mainWindowFullScreen"
        static let savedConsoleFrame = "invoke.consoleWindowFrame"
        static let lastUploadDirectory = "invoke.lastUploadDirectory"
        static let lastExportDirectory = "invoke.lastExportDirectory"
    }

    var invokeRoot: String {
        get { defaults.string(forKey: Keys.invokeRoot) ?? "\(NSHomeDirectory())/InvokeAI" }
        set { defaults.set(newValue, forKey: Keys.invokeRoot) }
    }

    var host: String {
        get { defaults.string(forKey: Keys.host) ?? "127.0.0.1" }
        set { defaults.set(newValue, forKey: Keys.host) }
    }

    var port: Int {
        get {
            let stored = defaults.integer(forKey: Keys.port)
            return stored > 0 ? stored : 9090
        }
        set { defaults.set(newValue, forKey: Keys.port) }
    }

    var extraLaunchArgs: String {
        get { defaults.string(forKey: Keys.extraLaunchArgs) ?? "" }
        set { defaults.set(newValue, forKey: Keys.extraLaunchArgs) }
    }

    var preferredTerminal: PreferredTerminal {
        get {
            if let raw = defaults.string(forKey: Keys.preferredTerminal),
               let val = PreferredTerminal(rawValue: raw) {
                return val
            }
            if FileManager.default.fileExists(atPath: "/Applications/Ghostty.app") {
                return .ghostty
            }
            return .terminal
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.preferredTerminal) }
    }

    var appLanguage: AppLanguage {
        get {
            if let raw = defaults.string(forKey: Keys.appLanguage),
               let val = AppLanguage(rawValue: raw) {
                return val
            }
            return .system
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.appLanguage) }
    }

    var webInspectorEnabled: Bool {
        get { defaults.bool(forKey: Keys.webInspectorEnabled) }
        set { defaults.set(newValue, forKey: Keys.webInspectorEnabled) }
    }

    /// Only prompt before quitting if InvokeAI currently has active/queued generation jobs.
    var smartQuitProtection: Bool {
        get {
            if defaults.object(forKey: Keys.smartQuitProtection) == nil { return true }
            return defaults.bool(forKey: Keys.smartQuitProtection)
        }
        set { defaults.set(newValue, forKey: Keys.smartQuitProtection) }
    }

    /// Automatically hold an IOPMAssertion while InvokeAI's generation queue is busy.
    var preventSleepWhileBusy: Bool {
        get {
            if defaults.object(forKey: Keys.preventSleepWhileBusy) == nil { return true }
            return defaults.bool(forKey: Keys.preventSleepWhileBusy)
        }
        set { defaults.set(newValue, forKey: Keys.preventSleepWhileBusy) }
    }

    /// Bind backend to 0.0.0.0 so iPad/mobile devices on the same LAN can access InvokeAI.
    var allowLANAccess: Bool {
        get { defaults.bool(forKey: Keys.allowLANAccess) }
        set { defaults.set(newValue, forKey: Keys.allowLANAccess) }
    }

    var compactTitlebar: Bool {
        get {
            if defaults.object(forKey: Keys.compactTitlebar) == nil { return true }
            return defaults.bool(forKey: Keys.compactTitlebar)
        }
        set { defaults.set(newValue, forKey: Keys.compactTitlebar) }
    }

    var globalHotkeyEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.globalHotkeyEnabled) == nil { return true }
            return defaults.bool(forKey: Keys.globalHotkeyEnabled)
        }
        set { defaults.set(newValue, forKey: Keys.globalHotkeyEnabled) }
    }

    var webPageZoom: Double {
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

    var savedThemeHex: String {
        get { defaults.string(forKey: Keys.themeHex) ?? "#1e1e2e" }
        set { defaults.set(newValue, forKey: Keys.themeHex) }
    }

    var savedThemeIsDark: Bool {
        get {
            if defaults.object(forKey: Keys.themeIsDark) == nil { return true }
            return defaults.bool(forKey: Keys.themeIsDark)
        }
        set { defaults.set(newValue, forKey: Keys.themeIsDark) }
    }

    var pypiMirrorPreset: PyPIMirrorPreset {
        get {
            if let raw = defaults.string(forKey: Keys.pypiMirrorPreset),
               let val = PyPIMirrorPreset(rawValue: raw) {
                return val
            }
            return .official
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.pypiMirrorPreset) }
    }

    var customPyPIIndexURL: String {
        get { defaults.string(forKey: Keys.customPyPIIndexURL) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.customPyPIIndexURL) }
    }

    var effectivePyPIIndexURL: String? {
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

    var hfMirrorPreset: HFMirrorPreset {
        get {
            if let raw = defaults.string(forKey: Keys.hfMirrorPreset),
               let val = HFMirrorPreset(rawValue: raw) {
                return val
            }
            return .official
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.hfMirrorPreset) }
    }

    var customHFEndpoint: String {
        get { defaults.string(forKey: Keys.customHFEndpoint) ?? "" }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Keys.customHFEndpoint) }
    }

    var savedWindowFrame: String? {
        get { defaults.string(forKey: Keys.savedWindowFrame) }
        set { defaults.set(newValue, forKey: Keys.savedWindowFrame) }
    }

    var savedWindowFullScreen: Bool {
        get { defaults.bool(forKey: Keys.savedWindowFullScreen) }
        set { defaults.set(newValue, forKey: Keys.savedWindowFullScreen) }
    }

    var savedConsoleFrame: String? {
        get { defaults.string(forKey: Keys.savedConsoleFrame) }
        set { defaults.set(newValue, forKey: Keys.savedConsoleFrame) }
    }

    var lastUploadDirectory: String? {
        get { defaults.string(forKey: Keys.lastUploadDirectory) }
        set { defaults.set(newValue, forKey: Keys.lastUploadDirectory) }
    }

    var lastExportDirectory: String? {
        get { defaults.string(forKey: Keys.lastExportDirectory) }
        set { defaults.set(newValue, forKey: Keys.lastExportDirectory) }
    }

    var effectiveHFEndpoint: String? {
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

    /// Environment variables for configured PyPI & Hugging Face mirrors.
    /// Injected into invokeai-web, interactive terminals, and InvokeAI updater processes.
    func mirrorEnvironmentVariables() -> [String: String] {
        var env: [String: String] = [:]
        if let pypi = effectivePyPIIndexURL {
            env["PIP_INDEX_URL"] = pypi
            env["UV_INDEX_URL"] = pypi
            env["UV_DEFAULT_INDEX"] = pypi
        }
        if let hf = effectiveHFEndpoint {
            env["HF_ENDPOINT"] = hf
        }
        return env
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                // Ignore registration errors in ad-hoc builds
            }
        }
    }

    // Derived paths & URLs
    var venvPath: String { "\(invokeRoot)/.venv" }
    var invokeBinPath: String { "\(venvPath)/bin/invokeai-web" }
    var logDirPath: String { "\(NSHomeDirectory())/Library/Logs/Bistre" }
    var logFilePath: String { "\(logDirPath)/invokeai.log" }
    var outputsDirPath: String { "\(invokeRoot)/outputs" }
    var bindHost: String { allowLANAccess ? "0.0.0.0" : host }
    var baseURLString: String { "http://\(host):\(port)" }
    var baseURL: URL { URL(string: baseURLString)! }
    var healthURL: URL { URL(string: "\(baseURLString)/api/v1/app/version")! }
    var queueStatusURL: URL { URL(string: "\(baseURLString)/api/v1/queue/default/status")! }
}
