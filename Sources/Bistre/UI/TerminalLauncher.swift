import BistreCore
import Cocoa

enum TerminalLauncher {
    static func openInteractiveTerminal() {
        let config = ConfigStore.shared
        let exportPrefix = mirrorExportPrefix(config.mirrorEnvironmentVariables())
        let shellCmd = "cd '\(config.invokeRoot)' && source '\(config.venvPath)/bin/activate'\(exportPrefix) && clear && echo 'InvokeAI 终端已就绪 (.venv 已激活) · 根目录: \(config.invokeRoot)'"

        switch config.preferredTerminal {
        case .ghostty where isAppInstalled("Ghostty"):
            launchInGhostty(root: config.invokeRoot, venvPath: config.venvPath, exportPrefix: exportPrefix)
        case .iterm where isAppInstalled("iTerm"):
            launchInITerm(shellCmd)
        case .warp where isAppInstalled("Warp"):
            launchInWarp(config.invokeRoot)
        default:
            launchInSystemTerminal(shellCmd)
        }
    }

    private static func mirrorExportPrefix(_ vars: [String: String]) -> String {
        guard !vars.isEmpty else { return "" }
        let exports = vars.keys.sorted().map { key -> String in
            let safeVal = (vars[key] ?? "").replacingOccurrences(of: "'", with: "'\\''")
            return "export \(key)='\(safeVal)'"
        }
        return " && " + exports.joined(separator: " && ")
    }

    private static func isAppInstalled(_ name: String) -> Bool {
        let paths = ["/Applications/\(name).app", "\(NSHomeDirectory())/Applications/\(name).app"]
        return paths.contains { FileManager.default.fileExists(atPath: $0) }
    }

    private static func launchInGhostty(root: String, venvPath: String, exportPrefix: String) {
        let userShell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let bootstrap = "source '\(venvPath)/bin/activate'\(exportPrefix) && clear && echo 'InvokeAI 终端已就绪 (.venv 已激活) · 根目录: \(root)' && exec '\(userShell)' -i"
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = [
            "-na", "Ghostty.app",
            "--args",
            "--working-directory=\(root)",
            "-e", "/bin/sh", "-c", bootstrap
        ]
        try? task.run()
    }

    private static func launchInSystemTerminal(_ command: String) {
        let escaped = command.replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "Terminal"
            activate
            do script "\(escaped)"
        end tell
        """
        runAppleScript(script)
    }

    private static func launchInITerm(_ command: String) {
        let escaped = command.replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "iTerm"
            activate
            create window with default profile
            tell current session of current window
                write text "\(escaped)"
            end tell
        end tell
        """
        runAppleScript(script)
    }

    private static func launchInWarp(_ directory: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-a", "Warp", directory]
        try? task.run()
    }

    private static func runAppleScript(_ source: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", source]
        try? proc.run()
    }
}
