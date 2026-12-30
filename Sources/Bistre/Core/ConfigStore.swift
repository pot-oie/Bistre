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
        static let compactTitlebar = "invoke.compactTitlebar"
        static let globalHotkeyEnabled = "invoke.globalHotkeyEnabled"
        static let webPageZoom = "invoke.webPageZoom"
        static let themeHex = "invoke.themeBgHex"
        static let themeIsDark = "invoke.themeIsDark"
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
    var logFilePath: String { "\(invokeRoot)/invokeai.log" }
    var outputsDirPath: String { "\(invokeRoot)/outputs" }
    var baseURLString: String { "http://\(host):\(port)" }
    var baseURL: URL { URL(string: baseURLString)! }
    var healthURL: URL { URL(string: "\(baseURLString)/api/v1/app/version")! }
    var queueStatusURL: URL { URL(string: "\(baseURLString)/api/v1/queue/default/status")! }
}
