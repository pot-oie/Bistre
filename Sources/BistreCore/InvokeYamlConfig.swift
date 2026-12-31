import Foundation

public enum InvokeYamlSection: String, CaseIterable {
    case memoryAndPrecision
    case storage
    case startup
}

public enum InvokeYamlFieldKind: Equatable {
    case bool
    case int
    case double
    case directory
    case choice([String])
}

public struct InvokeYamlFieldDescriptor: Equatable {
    public let key: String
    public let section: InvokeYamlSection
    public let kind: InvokeYamlFieldKind
    public let defaultValue: String
    public let titleZH: String
    public let titleEN: String
    public let hintZH: String?
    public let hintEN: String?

    public init(
        key: String,
        section: InvokeYamlSection,
        kind: InvokeYamlFieldKind,
        defaultValue: String,
        titleZH: String,
        titleEN: String,
        hintZH: String? = nil,
        hintEN: String? = nil
    ) {
        self.key = key
        self.section = section
        self.kind = kind
        self.defaultValue = defaultValue
        self.titleZH = titleZH
        self.titleEN = titleEN
        self.hintZH = hintZH
        self.hintEN = hintEN
    }
}

/// Lossless, comment-preserving line-level editor for InvokeAI's `invokeai.yaml`.
/// Intentionally skips `host`, `port` (managed by Bistre via env vars), and `schema_version`.
public enum InvokeYamlConfig {
    public static let protectedKeys: Set<String> = ["host", "port", "schema_version"]

    public static let managedFields: [InvokeYamlFieldDescriptor] = [
        // Memory & Precision (Apple Silicon high-frequency)
        .init(
            key: "precision",
            section: .memoryAndPrecision,
            kind: .choice(["auto", "float32", "float16", "bfloat16"]),
            defaultValue: "auto",
            titleZH: "计算精度 (precision)",
            titleEN: "Precision",
            hintZH: "Apple Silicon 若出现黑图或 NaN 可尝试 float32。",
            hintEN: "Use float32 on Apple Silicon if you encounter black images or NaNs."
        ),
        .init(
            key: "device_working_mem_gb",
            section: .memoryAndPrecision,
            kind: .double,
            defaultValue: "3",
            titleZH: "工作显存预留 (GB)",
            titleEN: "Working Memory (GB)"
        ),
        .init(
            key: "model_cache_keep_alive_min",
            section: .memoryAndPrecision,
            kind: .double,
            defaultValue: "0",
            titleZH: "模型缓存保活 (分钟)",
            titleEN: "Model Cache Keep-Alive (min)"
        ),
        .init(
            key: "clear_vram_after_session",
            section: .memoryAndPrecision,
            kind: .bool,
            defaultValue: "false",
            titleZH: "会话后清理显存",
            titleEN: "Clear VRAM after session"
        ),
        .init(
            key: "auto_tiled_decode",
            section: .memoryAndPrecision,
            kind: .bool,
            defaultValue: "true",
            titleZH: "自动分块解码 (大图省内存)",
            titleEN: "Auto tiled decode"
        ),
        .init(
            key: "enable_partial_loading",
            section: .memoryAndPrecision,
            kind: .bool,
            defaultValue: "true",
            titleZH: "启用模型分段加载",
            titleEN: "Enable partial loading"
        ),
        // Storage directories
        .init(
            key: "models_dir",
            section: .storage,
            kind: .directory,
            defaultValue: "models",
            titleZH: "模型目录 (models_dir)",
            titleEN: "Models Directory"
        ),
        .init(
            key: "outputs_dir",
            section: .storage,
            kind: .directory,
            defaultValue: "outputs",
            titleZH: "出图目录 (outputs_dir)",
            titleEN: "Outputs Directory"
        ),
        // Startup & background behavior
        .init(
            key: "multiuser",
            section: .startup,
            kind: .bool,
            defaultValue: "true",
            titleZH: "多用户登录模式 (multiuser)",
            titleEN: "Multiuser mode",
            hintZH: "单人本地使用推荐关闭（false），开启局域网访问时建议保持开启。",
            hintEN: "Recommended off (false) for single-user local use; keep on when exposing to LAN."
        ),
        .init(
            key: "image_index_enabled",
            section: .startup,
            kind: .bool,
            defaultValue: "true",
            titleZH: "启用图片索引",
            titleEN: "Enable image index"
        ),
        .init(
            key: "clear_queue_on_startup",
            section: .startup,
            kind: .bool,
            defaultValue: "false",
            titleZH: "启动时清空队列",
            titleEN: "Clear queue on startup"
        ),
        .init(
            key: "scan_models_on_startup",
            section: .startup,
            kind: .bool,
            defaultValue: "false",
            titleZH: "启动时扫描模型目录",
            titleEN: "Scan models on startup"
        )
    ]

    public static func yamlFileURL(invokeRoot: String) -> URL {
        URL(fileURLWithPath: invokeRoot, isDirectory: true).appendingPathComponent("invokeai.yaml")
    }

    // MARK: - Pure line-level parsing & editing

    /// Extracts all explicit top-level `key: value` scalar pairs (ignoring comments & indented nested lines).
    public static func parseTopLevelValues(from content: String) -> [String: String] {
        var result: [String: String] = [:]
        for rawLine in content.components(separatedBy: .newlines) {
            guard let entry = parseTopLevelLine(rawLine), !entry.value.isEmpty else { continue }
            result[entry.key] = unquoteYAMLValue(entry.value)
        }
        return result
    }

    public static func hasExplicitKey(in content: String, key: String) -> Bool {
        for rawLine in content.components(separatedBy: .newlines) {
            if let entry = parseTopLevelLine(rawLine), entry.key == key {
                return true
            }
        }
        return false
    }

    /// Decline ambiguous changes rather than leaving duplicate or orphaned YAML nodes.
    static func canEditScalar(_ key: String, in content: String) -> Bool {
        var seen = false
        var inField = false
        for line in splitLinesPreservingEmpty(content) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if line.first?.isWhitespace == true {
                if inField { return false }
                continue
            }
            inField = false
            guard let entry = parseTopLevelLine(line), entry.key == key else { continue }
            guard !seen, !["|", ">", "&", "*", "!", "{", "["].contains(where: entry.value.hasPrefix) else { return false }
            seen = true
            inField = true
        }
        return true
    }

    /// Updates or appends a top-level scalar key while preserving comments, indentation, and unmanaged lines.
    /// Protected keys (`host`, `port`, `schema_version`) are ignored.
    public static func settingValue(in content: String, key: String, value: String) -> String {
        guard !protectedKeys.contains(key) else { return content }
        let formattedValue = formatYAMLValue(value, path: key == "models_dir" || key == "outputs_dir")
        let usesCRLF = content.contains("\r\n")
        let newline = usesCRLF ? "\r\n" : "\n"
        let hasTrailingNewline = content.hasSuffix(newline)

        var lines = splitLinesPreservingEmpty(content)
        var replaced = false

        for i in lines.indices {
            guard let entry = parseTopLevelLine(lines[i]), entry.key == key else { continue }
            let commentSuffix = entry.inlineComment.map { " \($0)" } ?? ""
            lines[i] = "\(entry.key): \(formattedValue)\(commentSuffix)"
            replaced = true
            break
        }

        if !replaced {
            if lines.count == 1 && lines[0].isEmpty {
                lines = [
                    "# Internal metadata - do not edit:",
                    "schema_version: 4.0.3",
                    "",
                    "# Put user settings here - see https://invoke.ai/configuration/invokeai-yaml/:",
                    "\(key): \(formattedValue)"
                ]
            } else {
                lines.append("\(key): \(formattedValue)")
            }
        }

        var joined = lines.joined(separator: newline)
        if hasTrailingNewline || !joined.hasSuffix(newline) {
            joined += newline
        }
        return joined
    }

    /// Removes a top-level scalar key so InvokeAI falls back to its built-in default.
    public static func removingKey(in content: String, key: String) -> String {
        guard !protectedKeys.contains(key) else { return content }
        let usesCRLF = content.contains("\r\n")
        let newline = usesCRLF ? "\r\n" : "\n"
        let hasTrailingNewline = content.hasSuffix(newline)

        var lines = splitLinesPreservingEmpty(content)
        lines.removeAll { line in
            guard let entry = parseTopLevelLine(line) else { return false }
            return entry.key == key
        }
        var joined = lines.joined(separator: newline)
        if hasTrailingNewline && !joined.isEmpty && !joined.hasSuffix(newline) {
            joined += newline
        }
        return joined
    }

    /// Applies a dictionary of updates (`value == nil` removes the key).
    public static func applyingChanges(in content: String, changes: [String: String?]) -> String {
        var updated = content
        for (key, value) in changes.sorted(by: { $0.key < $1.key }) {
            if let value = value {
                updated = settingValue(in: updated, key: key, value: value)
            } else {
                updated = removingKey(in: updated, key: key)
            }
        }
        return updated
    }

    /// Missing fields inherit the engine's defaults. Never normalize untouched explicit values.
    public static func diffChanges(loaded: [String: String], desired: [String: String],
                                   reset: Bool = false) -> [String: String?] {
        var changes: [String: String?] = [:]
        for field in managedFields {
            let key = field.key
            guard let raw = desired[key] else { continue }
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let old = loaded[key]
            if key != "multiuser" && (value.isEmpty || (reset && value == field.defaultValue)) {
                if old != nil, reset || old != value { changes.updateValue(nil, forKey: key) }
                continue
            }
            let prior = old ?? field.defaultValue
            if case .bool = field.kind {
                guard value.lowercased() != prior.lowercased() else { continue }
            } else if old == value { continue }
            changes[key] = value
        }
        return changes
    }

    // MARK: - File I/O

    public static func readContent(invokeRoot: String) throws -> String {
        do {
            return try String(contentsOf: yamlFileURL(invokeRoot: invokeRoot), encoding: .utf8)
        } catch CocoaError.fileReadNoSuchFile {
            return ""
        }
    }

    public static func writeContent(_ content: String, invokeRoot: String) throws {
        let url = yamlFileURL(invokeRoot: invokeRoot)
        let dir = url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let data = Data(content.utf8)
        try data.write(to: url, options: .atomic)
    }

    public static func setSingleValue(_ value: String, forKey key: String, invokeRoot: String) throws {
        let current = try readContent(invokeRoot: invokeRoot)
        let updated = settingValue(in: current, key: key, value: value)
        guard updated != current else { return }
        try writeContent(updated, invokeRoot: invokeRoot)
    }

    // MARK: - Helpers

    private struct ParsedLine {
        let key: String
        let value: String
        let inlineComment: String?
    }

    private static func splitLinesPreservingEmpty(_ content: String) -> [String] {
        var normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        if normalized.hasSuffix("\n") {
            normalized.removeLast()
        }
        if normalized.isEmpty { return [""] }
        return normalized.components(separatedBy: "\n")
    }

    private static func parseTopLevelLine(_ rawLine: String) -> ParsedLine? {
        // Ignore indented lines (nested YAML blocks), comments, and empty lines
        guard let first = rawLine.first, !first.isWhitespace, first != "#" else { return nil }
        guard let colonIdx = rawLine.firstIndex(of: ":") else { return nil }
        let key = unquoteYAMLValue(String(rawLine[..<colonIdx]))
        guard !key.isEmpty, key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }) else {
            return nil
        }

        let afterColon = String(rawLine[rawLine.index(after: colonIdx)...])
        let (valuePart, commentPart) = splitInlineComment(afterColon)
        return ParsedLine(
            key: key,
            value: valuePart.trimmingCharacters(in: .whitespaces),
            inlineComment: commentPart
        )
    }

    private static func splitInlineComment(_ text: String) -> (String, String?) {
        var inSingle = false
        var inDouble = false
        var prevIsSpace = true
        let chars = Array(text)

        for i in chars.indices {
            let ch = chars[i]
            if ch == "'" && !inDouble {
                inSingle.toggle()
            } else if ch == "\"" && !inSingle && (i == 0 || chars[i - 1] != "\\") {
                inDouble.toggle()
            } else if ch == "#" && !inSingle && !inDouble && prevIsSpace {
                let value = String(chars[..<i])
                let comment = String(chars[i...]).trimmingCharacters(in: .whitespaces)
                return (value, comment.isEmpty ? nil : comment)
            }
            prevIsSpace = ch.isWhitespace
        }
        return (text, nil)
    }

    private static func unquoteYAMLValue(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { return trimmed }
        if (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"")) ||
           (trimmed.hasPrefix("'") && trimmed.hasSuffix("'")) {
            if trimmed.hasPrefix("\""), let decoded = try? JSONDecoder().decode(String.self, from: Data(trimmed.utf8)) {
                return decoded
            }
            return String(trimmed.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        return trimmed
    }

    private static func formatYAMLValue(_ raw: String, path: Bool) -> String {
        if path, let encoded = try? JSONEncoder().encode(raw) {
            return String(decoding: encoded, as: UTF8.self).replacingOccurrences(of: "\\/", with: "/")
        }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed == "true" || trimmed == "false" {
            return trimmed
        }
        if Double(trimmed) != nil {
            return trimmed
        }
        // Quote strings with spaces or YAML-special characters
        let needsQuotes = trimmed.isEmpty
            || trimmed.contains(" ")
            || trimmed.contains("#")
            || trimmed.contains(":")
            || trimmed.contains("'")
            || trimmed.contains("\"")
            || trimmed.hasPrefix("~")
            || trimmed.contains("\\")
        if needsQuotes {
            let escaped = trimmed.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        }
        return trimmed
    }
}
