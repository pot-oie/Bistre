import Foundation

/// Frozen at launch/attach. Edits in Settings target the next launch.
public struct RuntimeSession {
    public let id = UUID()
    public let root: String
    public let host: String
    public let port: Int
    public let allowLAN: Bool
    public let arguments: [String]
    public let environment: [String: String]
    public var baseURL: URL { URL(string: "http://\(host):\(port)")! }
    public var bin: String { root + "/.venv/bin/invokeai-web" }
    public var bindHost: String { allowLAN ? "0.0.0.0" : host }

    public static func outputPath(root: String, values: [String: String], environment: [String: String]) -> String {
        let path = [environment["INVOKEAI_OUTPUTS_DIR"], values["outputs_dir"], values["outdir"]]
            .compactMap { $0 }.first { !$0.isEmpty } ?? "outputs"
        let base = URL(fileURLWithPath: root, isDirectory: true)
        return URL(fileURLWithPath: path, isDirectory: true, relativeTo: base).standardizedFileURL.path
    }

    public init(config: ConfigStore = .shared) {
        root = config.invokeRoot
        host = config.host == "localhost" ? "localhost" : "127.0.0.1"
        port = config.port
        allowLAN = config.allowLANAccess
        arguments = config.extraLaunchArgs.split(whereSeparator: \.isWhitespace).map(String.init)
        environment = config.mirrorEnvironmentVariables()
    }
}

public enum WebPageRole: Equatable {
    case inactive, onboarding, error(resumable: Bool), installing, workspace

    public func allows(_ action: String) -> Bool {
        switch self {
        case .inactive: return false
        case .onboarding: return ["pickRootDir", "setMirrors", "setLanguage", "installInvokeAI", "openPrefs"].contains(action)
        case .error(let resumable):
            return ["openConsole", "openPrefs", resumable ? "resumeInstall" : "restart"].contains(action)
        case .installing: return action == "openConsole" || action == "cancelInstall"
        case .workspace: return ["themeChanged", "workspaceReady", "saveBlob", "queueSnapshot"].contains(action)
        }
    }

    public static func matchesOrigin(_ url: URL, base: URL) -> Bool {
        url.scheme == "http" && url.host == base.host && url.port == base.port &&
        url.user == nil && url.password == nil
    }

    public static func validTheme(_ hex: String) -> Bool {
        hex.utf8.count == 7 && hex.first == "#" && hex.dropFirst().allSatisfy { $0.isASCII && $0.isHexDigit }
    }
}
