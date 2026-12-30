import Foundation

public struct WebUILocalePatchReport: Equatable {
    public let distPath: String
    public let copiedLocaleFiles: Int
    public let indexHtmlPatched: Bool
    public let bundlePatchedCount: Int
    public let warnings: [String]

    public init(
        distPath: String,
        copiedLocaleFiles: Int,
        indexHtmlPatched: Bool,
        bundlePatchedCount: Int,
        warnings: [String]
    ) {
        self.distPath = distPath
        self.copiedLocaleFiles = copiedLocaleFiles
        self.indexHtmlPatched = indexHtmlPatched
        self.bundlePatchedCount = bundlePatchedCount
        self.warnings = warnings
    }
}

public enum WebUILocalePatcherError: LocalizedError {
    case distDirectoryNotFound(String)
    case bundledLocalesNotFound(String)
    case backupMissing(String)

    public var errorDescription: String? {
        switch self {
        case .distDirectoryNotFound(let root):
            return L10n.t(
                "未在 \(root) 中找到 InvokeAI 前端 dist 目录。",
                "Could not locate InvokeAI frontend dist directory under \(root)."
            )
        case .bundledLocalesNotFound(let path):
            return L10n.t(
                "未找到内置的增强中文译文资源：\(path)",
                "Bundled enhanced zh-CN locale resources not found at \(path)."
            )
        case .backupMissing(let path):
            return L10n.t(
                "未找到原始文件备份：\(path)，无法还原。",
                "Original backup not found at \(path); cannot restore."
            )
        }
    }
}

/// Manages optional enhanced Simplified Chinese (`zh-CN`) localization patch for InvokeAI WebUI.
/// Dynamically locates `frontend/{webv2,web}/dist` and regex-patches readiness gates without hardcoding hashes.
public enum WebUILocalePatcher {
    public static let baseInvokeVersion = "7.0.1"
    private static let localeFileNames = ["zh-CN.json", "zh-CN.metadata.json", "zh-CN.fonts.json"]

    // MARK: - Pure regex patchers (unit-testable)

    public enum PatchOutcome: Equatable {
        case patched(String)
        case alreadyPatched
        case patternNotFound
    }

    public static func patchIndexHTML(_ html: String) -> PatchOutcome {
        if html.contains(#"var ready = ["en","zh-CN","zh"];"#) ||
           html.contains(#"var ready = ["en", "zh-CN", "zh"];"#) {
            return .alreadyPatched
        }
        let target = #"var ready = ["en"];"#
        if html.contains(target) {
            return .patched(html.replacingOccurrences(of: target, with: #"var ready = ["en","zh-CN","zh"];"#))
        }
        // Fallback regex allowing optional whitespace inside array
        let pattern = #"var\s+ready\s*=\s*\[\s*"en"\s*\]\s*;"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return .patternNotFound
        }
        let range = NSRange(html.startIndex..., in: html)
        guard regex.firstMatch(in: html, range: range) != nil else {
            return .patternNotFound
        }
        let replaced = regex.stringByReplacingMatches(
            in: html,
            range: range,
            withTemplate: #"var ready = ["en","zh-CN","zh"];"#
        )
        return .patched(replaced)
    }

    public static func patchShellSharedBundle(_ source: String) -> PatchOutcome {
        let alreadyPattern = #""zh-CN"\s*:\s*\{\s*"translated"\s*:\s*\d+\s*,\s*"ready"\s*:\s*true\s*\}"#
        if let alreadyRegex = try? NSRegularExpression(pattern: alreadyPattern),
           alreadyRegex.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)) != nil {
            return .alreadyPatched
        }

        let pattern = #""zh-CN"\s*:\s*\{\s*"translated"\s*:\s*(\d+)(?:\s*,\s*"ready"\s*:\s*(?:true|false))?\s*\}"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return .patternNotFound
        }
        let range = NSRange(source.startIndex..., in: source)
        guard let match = regex.firstMatch(in: source, range: range),
              let countRange = Range(match.range(at: 1), in: source) else {
            return .patternNotFound
        }
        let existingCount = String(source[countRange])
        let replacement = #""zh-CN":{"translated":\#(existingCount),"ready":true}"#
        let updated = regex.stringByReplacingMatches(in: source, range: range, withTemplate: replacement)
        return .patched(updated)
    }

    // MARK: - Path discovery

    public static func locateDistURL(invokeRoot: String) -> URL? {
        let libURL = URL(fileURLWithPath: invokeRoot, isDirectory: true)
            .appendingPathComponent(".venv/lib", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: libURL,
            includingPropertiesForKeys: nil
        ) else {
            return nil
        }

        let pythonDirs = entries
            .filter { $0.lastPathComponent.hasPrefix("python") }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }

        for pyDir in pythonDirs {
            for candidate in ["webv2/dist", "web/dist"] {
                let dist = pyDir
                    .appendingPathComponent("site-packages/invokeai/frontend", isDirectory: true)
                    .appendingPathComponent(candidate, isDirectory: true)
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: dist.path, isDirectory: &isDir), isDir.boolValue {
                    return dist
                }
            }
        }
        return nil
    }

    public static func backupDirectoryURL(invokeRoot: String) -> URL {
        URL(fileURLWithPath: invokeRoot, isDirectory: true)
            .appendingPathComponent(".bistre_locale_backup/orig", isDirectory: true)
    }

    public static func hasBackup(invokeRoot: String) -> Bool {
        let origDir = backupDirectoryURL(invokeRoot: invokeRoot)
        let marker = origDir.appendingPathComponent("zh-CN.json")
        return FileManager.default.fileExists(atPath: marker.path)
    }

    public static func bundledLocalesURL() -> URL? {
        if let res = Bundle.main.resourceURL?
            .appendingPathComponent("WebUILocales/zh-CN", isDirectory: true),
           FileManager.default.fileExists(atPath: res.appendingPathComponent("zh-CN.json").path) {
            return res
        }
        // Development fallback when running directly via `swift run`
        let cwdFallback = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent("Resources/WebUILocales/zh-CN", isDirectory: true)
        if FileManager.default.fileExists(atPath: cwdFallback.appendingPathComponent("zh-CN.json").path) {
            return cwdFallback
        }
        return nil
    }

    // MARK: - Apply & Restore

    public static func apply(invokeRoot: String, sourceLocalesURL: URL? = nil) throws -> WebUILocalePatchReport {
        guard let distURL = locateDistURL(invokeRoot: invokeRoot) else {
            throw WebUILocalePatcherError.distDirectoryNotFound(invokeRoot)
        }
        guard let srcURL = sourceLocalesURL ?? bundledLocalesURL(),
              FileManager.default.fileExists(atPath: srcURL.appendingPathComponent("zh-CN.json").path) else {
            throw WebUILocalePatcherError.bundledLocalesNotFound(sourceLocalesURL?.path ?? "Resources/WebUILocales/zh-CN")
        }

        let fm = FileManager.default
        let localesURL = distURL.appendingPathComponent("locales", isDirectory: true)
        let assetsURL = distURL.appendingPathComponent("assets", isDirectory: true)
        let indexURL = distURL.appendingPathComponent("index.html")
        let backupURL = backupDirectoryURL(invokeRoot: invokeRoot)

        let shellBundles = ((try? fm.contentsOfDirectory(at: assetsURL, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("shell-shared-") && $0.pathExtension == "js" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        // Backup originals once before first modification
        if !hasBackup(invokeRoot: invokeRoot) {
            try fm.createDirectory(at: backupURL, withIntermediateDirectories: true)
            for name in localeFileNames {
                let target = localesURL.appendingPathComponent(name)
                if fm.fileExists(atPath: target.path) {
                    try fm.copyItem(at: target, to: backupURL.appendingPathComponent(name))
                }
            }
            if fm.fileExists(atPath: indexURL.path) {
                try fm.copyItem(at: indexURL, to: backupURL.appendingPathComponent("index.html"))
            }
            for bundle in shellBundles {
                try fm.copyItem(at: bundle, to: backupURL.appendingPathComponent(bundle.lastPathComponent))
            }
        }

        // Copy zh-CN*.json and zh*.json fallback (prevents SPA HTML fallback on `zh` locale requests)
        var copied = 0
        for suffix in ["", ".metadata", ".fonts"] {
            let fileName = "zh-CN\(suffix).json"
            let srcFile = srcURL.appendingPathComponent(fileName)
            guard fm.fileExists(atPath: srcFile.path) else { continue }
            for destName in ["zh-CN\(suffix).json", "zh\(suffix).json"] {
                let destFile = localesURL.appendingPathComponent(destName)
                if fm.fileExists(atPath: destFile.path) {
                    try fm.removeItem(at: destFile)
                }
                try fm.copyItem(at: srcFile, to: destFile)
                copied += 1
            }
        }

        var warnings: [String] = []
        var indexPatched = false
        if let html = try? String(contentsOf: indexURL, encoding: .utf8) {
            switch patchIndexHTML(html) {
            case .patched(let updated):
                try Data(updated.utf8).write(to: indexURL, options: .atomic)
                indexPatched = true
            case .alreadyPatched:
                indexPatched = true
            case .patternNotFound:
                warnings.append("index.html readiness gate pattern not matched; skipped safely.")
            }
        }

        var bundlePatchedCount = 0
        for bundle in shellBundles {
            guard let source = try? String(contentsOf: bundle, encoding: .utf8) else { continue }
            switch patchShellSharedBundle(source) {
            case .patched(let updated):
                try Data(updated.utf8).write(to: bundle, options: .atomic)
                bundlePatchedCount += 1
            case .alreadyPatched:
                bundlePatchedCount += 1
            case .patternNotFound:
                continue
            }
        }
        if bundlePatchedCount == 0 {
            warnings.append("No shell-shared-*.js zh-CN gate matched; skipped safely.")
        }

        return WebUILocalePatchReport(
            distPath: distURL.path,
            copiedLocaleFiles: copied,
            indexHtmlPatched: indexPatched,
            bundlePatchedCount: bundlePatchedCount,
            warnings: warnings
        )
    }

    public static func restore(invokeRoot: String) throws {
        guard let distURL = locateDistURL(invokeRoot: invokeRoot) else {
            throw WebUILocalePatcherError.distDirectoryNotFound(invokeRoot)
        }
        let backupURL = backupDirectoryURL(invokeRoot: invokeRoot)
        guard hasBackup(invokeRoot: invokeRoot) else {
            throw WebUILocalePatcherError.backupMissing(backupURL.path)
        }

        let fm = FileManager.default
        let localesURL = distURL.appendingPathComponent("locales", isDirectory: true)
        let assetsURL = distURL.appendingPathComponent("assets", isDirectory: true)
        let indexURL = distURL.appendingPathComponent("index.html")

        for name in localeFileNames {
            let bak = backupURL.appendingPathComponent(name)
            guard fm.fileExists(atPath: bak.path) else { continue }
            let dst = localesURL.appendingPathComponent(name)
            if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
            try fm.copyItem(at: bak, to: dst)
        }
        for name in ["zh.json", "zh.metadata.json", "zh.fonts.json"] {
            let dst = localesURL.appendingPathComponent(name)
            if fm.fileExists(atPath: dst.path) { try? fm.removeItem(at: dst) }
        }

        let indexBak = backupURL.appendingPathComponent("index.html")
        if fm.fileExists(atPath: indexBak.path) {
            if fm.fileExists(atPath: indexURL.path) { try fm.removeItem(at: indexURL) }
            try fm.copyItem(at: indexBak, to: indexURL)
        }

        let backupItems = (try? fm.contentsOfDirectory(at: backupURL, includingPropertiesForKeys: nil)) ?? []
        for item in backupItems where item.lastPathComponent.hasPrefix("shell-shared-") && item.pathExtension == "js" {
            let dst = assetsURL.appendingPathComponent(item.lastPathComponent)
            if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
            try fm.copyItem(at: item, to: dst)
        }
    }
}
