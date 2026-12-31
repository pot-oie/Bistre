import Foundation
import CryptoKit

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

    // MARK: - Versioned, reversible file transactions

    private struct Entry: Codable {
        let original: String?
        let installed: String
    }
    private struct Manifest: Codable {
        let build: String
        let entries: [String: Entry]
    }

    static func isManagedPath(_ path: String) -> Bool {
        if path == "index.html" { return true }
        if path.hasPrefix("assets/shell-shared-") {
            return path.hasSuffix(".js") && !path.dropFirst(7).contains("/")
        }
        return localeFileNames.contains { path == "locales/" + $0 || path == "locales/" + $0.replacingOccurrences(of: "zh-CN", with: "zh") }
    }

    private static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static var mismatch: SettingsFailure {
        SettingsFailure(L10n.t("前端或备份已变化，已停止覆盖。请先恢复匹配版本的官方前端。",
                               "Frontend or backup changed. Restore the matching official frontend first."))
    }

    private struct Build {
        let dist: URL
        let directory: URL
        let id: String
        let bundles: [String]
        let is701: Bool
        var manifestURL: URL { directory.appendingPathComponent("manifest.json") }

        init(_ root: String) throws {
            guard let url = locateDistURL(invokeRoot: root) else {
                throw WebUILocalePatcherError.distDirectoryNotFound(root)
            }
            dist = url
            let fm = FileManager.default
            let names = try fm.contentsOfDirectory(atPath: url.appendingPathComponent("assets").path)
            bundles = names.filter { $0.hasPrefix("shell-shared-") && $0.hasSuffix(".js") }.sorted().map { "assets/" + $0 }
            let site = (0..<4).reduce(url) { dir, _ in dir.deletingLastPathComponent() }
            let version = (try fm.contentsOfDirectory(atPath: site.path))
                .filter { $0.hasPrefix("invokeai-") && $0.hasSuffix(".dist-info") }.sorted()
            is701 = version == ["invokeai-7.0.1.dist-info"]
            let html = try String(contentsOf: url.appendingPathComponent("index.html"), encoding: .utf8)
            // Normalise the gate so applying the patch doesn't change the identity.
            let normalized: String
            if case .patched(let text) = patchIndexHTML(html) { normalized = text } else { normalized = html }
            id = hash(Data(([url.path, normalized] + version + bundles).joined(separator: "\n").utf8))
            directory = URL(fileURLWithPath: root, isDirectory: true)
                .appendingPathComponent(".bistre_locale_backup/builds/" + id, isDirectory: true)
        }

        func loadManifest() throws -> Manifest {
            let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: manifestURL))
            guard manifest.build == id, manifest.entries["index.html"] != nil,
                  manifest.entries.keys.allSatisfy(isManagedPath),
                  Set(manifest.entries.keys.filter { $0.hasPrefix("assets/") }) == Set(bundles) else { throw mismatch }
            return manifest
        }
    }

    public static func hasBackup(invokeRoot: String) -> Bool {
        guard let build = try? Build(invokeRoot) else { return false }
        if !FileManager.default.fileExists(atPath: build.manifestURL.path) {
            return (try? legacyPlan(build)) != nil
        }
        guard let manifest = try? build.loadManifest() else { return false }
        return manifest.entries.allSatisfy { name, entry in
            guard let data = try? Data(contentsOf: build.dist.appendingPathComponent(name), options: .mappedIfSafe) else { return false }
            return hash(data) == entry.installed
        }
    }

    private static func read(_ url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    private struct Change {
        let url: URL
        let before: Data?
        let after: Data?
        func write(_ data: Data?) throws {
            if let data { try data.write(to: url, options: .atomic) }
            else if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
    }

    // The 7.0.1 wheel shipped three zh-CN resources and no zh aliases.
    // Accept a pre-manifest installation only if every reversal matches that exact release.
    private static func legacyPlan(_ build: Build) throws -> [String: Change] {
        guard build.is701, build.bundles.count == 1, let script = build.bundles.first,
              let enhanced = bundledLocalesURL() else { throw mismatch }
        let official = enhanced.deletingLastPathComponent().appendingPathComponent("Official-7.0.1")
        var plan: [String: Change] = [:]
        for (name, digest) in [
            ("index.html", "b0fba9bc33422c686c58547c0b226d9be76e47748682c20f5888efbb2da14881"),
            (script, "de83dc1b90763174f338c6e46324ccace80b73896b3b7e1977be9fab6afa635d")
        ] {
            let url = build.dist.appendingPathComponent(name)
            let current = try Data(contentsOf: url)
            guard let text = String(data: current, encoding: .utf8) else { throw mismatch }
            let original = Data(revertLegacyGate(text, index: name == "index.html").utf8)
            guard original != current, hash(original) == digest else { throw mismatch }
            plan[name] = Change(url: url, before: current, after: original)
        }
        let releases = [
            "zh-CN.json": "337e4f033c46ee268918394011e3fb3fac46e1609f0517268ae9c05c27f6ece2",
            "zh-CN.metadata.json": "0450d860115c14e3427a0d4f0b251dffe2b2076fac1141833e31d88bcf2694db",
            "zh-CN.fonts.json": "ffa7835d87b913796fe03cf928700daa110bdd998c7cfc3b0c0f6909d98884ef"
        ]
        for (name, digest) in releases {
            let original = try Data(contentsOf: official.appendingPathComponent(name))
            let installed = try Data(contentsOf: enhanced.appendingPathComponent(name))
            guard hash(original) == digest else { throw mismatch }
            for dest in [name, name.replacingOccurrences(of: "zh-CN", with: "zh")] {
                let key = "locales/" + dest
                let url = build.dist.appendingPathComponent(key)
                guard try read(url) == installed else { throw mismatch }
                plan[key] = Change(url: url, before: installed, after: dest == name ? original : nil)
            }
        }
        return plan
    }

    static func revertLegacyGate(_ source: String, index: Bool) -> String {
        if index {
            return source.replacingOccurrences(of: #"var ready = ["en","zh-CN","zh"];"#, with: #"var ready = ["en"];"#)
        }
        return source.replacingOccurrences(
            of: #""zh-CN":\{"translated":(?:6469|1125),"ready":true\}"#,
            with: #""zh-CN":{"translated":1125}"#, options: .regularExpression)
    }

    private static func perform(_ plan: [Change]) throws {
        var done = [Change]()
        do {
            for change in plan where change.before != change.after {
                guard try read(change.url) == change.before else { throw mismatch }
                try change.write(change.after)
                done.append(change)
            }
        } catch {
            for change in done.reversed() { try change.write(change.before) }
            throw error
        }
    }

    public static func apply(invokeRoot: String, sourceLocalesURL: URL? = nil) throws -> WebUILocalePatchReport {
        let build = try Build(invokeRoot)
        guard let src = sourceLocalesURL ?? bundledLocalesURL(),
              try read(src.appendingPathComponent("zh-CN.json")) != nil else {
            throw WebUILocalePatcherError.bundledLocalesNotFound("WebUILocales/zh-CN")
        }
        let fm = FileManager.default
        let exists = fm.fileExists(atPath: build.manifestURL.path)
        let previous = exists ? try build.loadManifest() : nil
        let legacy = exists ? nil : try? legacyPlan(build)
        let stage = build.directory.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stage) }
        var entries = [String: Entry]()
        var plan = [Change]()
        var copied = 0
        var patched = 0
        var indexPatched = false
        var warnings = [String]()

        func prepare(_ name: String, transform: (Data?) throws -> Data) throws {
            let url = build.dist.appendingPathComponent(name)
            let current = try read(url)
            var original = current
            if let entry = legacy?[name] {
                guard entry.before == current else { throw mismatch }
                original = entry.after
            }
            if let old = previous?.entries[name] {
                guard current.map(hash) == old.installed || current.map(hash) == old.original else { throw mismatch }
                original = try read(build.directory.appendingPathComponent(name))
                guard original.map(hash) == old.original else { throw mismatch }
            }
            let installed = try transform(original)
            let backup = stage.appendingPathComponent(name)
            if let original {
                try fm.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
                try original.write(to: backup)
            }
            entries[name] = Entry(original: original.map(hash), installed: hash(installed))
            plan.append(Change(url: url, before: current, after: installed))
        }

        for name in localeFileNames {
            guard let data = try read(src.appendingPathComponent(name)) else { continue }
            for dest in [name, name.replacingOccurrences(of: "zh-CN", with: "zh")] {
                try prepare("locales/" + dest) { _ in data }
                copied += 1
            }
        }
        for name in build.bundles + ["index.html"] {
            try prepare(name) { original in
                guard let original, let text = String(data: original, encoding: .utf8) else { throw mismatch }
                let index = name == "index.html"
                switch index ? patchIndexHTML(text) : patchShellSharedBundle(text) {
                case .patched(let result):
                    if index { indexPatched = true } else { patched += 1 }
                    return Data(result.utf8)
                case .alreadyPatched:
                    // A legacy orig/ has no file ownership manifest. Never promote it to a new backup.
                    if index && previous == nil { throw mismatch }
                    if index { indexPatched = true } else { patched += 1 }
                    return original
                case .patternNotFound: return original
                }
            }
        }
        if !indexPatched { warnings.append("index.html gate not matched") }
        if patched == 0 { warnings.append("No shell-shared gate matched") }
        guard previous.map({ Set($0.entries.keys) == Set(entries.keys) }) ?? true else { throw mismatch }
        let manifest = Manifest(build: build.id, entries: entries)
        try JSONEncoder().encode(manifest).write(to: stage.appendingPathComponent("manifest.json"))
        if exists {
            // Keep the original snapshot intact when reapplying or updating translations.
            let old = try Data(contentsOf: build.manifestURL)
            plan.append(Change(url: build.manifestURL, before: old, after: try JSONEncoder().encode(manifest)))
        } else {
            try fm.moveItem(at: stage, to: build.directory)
        }
        try perform(plan)
        return WebUILocalePatchReport(distPath: build.dist.path, copiedLocaleFiles: copied,
                                      indexHtmlPatched: indexPatched, bundlePatchedCount: patched, warnings: warnings)
    }

    public static func restore(invokeRoot: String) throws {
        let build = try Build(invokeRoot)
        guard FileManager.default.fileExists(atPath: build.manifestURL.path) else {
            try perform(Array(try legacyPlan(build).values))
            return
        }
        let manifest = try build.loadManifest()
        let plan = try manifest.entries.map { name, entry -> Change in
            let url = build.dist.appendingPathComponent(name)
            let current = try read(url)
            let original = try read(build.directory.appendingPathComponent(name))
            guard current.map(hash) == entry.installed, original.map(hash) == entry.original else { throw mismatch }
            return Change(url: url, before: current, after: original)
        }
        try perform(plan)
        try FileManager.default.removeItem(at: build.directory)
    }
}
