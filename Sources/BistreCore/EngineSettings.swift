import Foundation

public struct SettingsFailure: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Snapshot of a single directory. All Bistre reads followed by writes share this queue.
public struct EngineSettings {
    public static let io = DispatchQueue(label: "dev.bistre.settings", qos: .userInitiated)
    public let root: String
    public let source: String
    public let values: [String: String]

    public init(root: String, source: String) {
        self.root = root
        self.source = source
        values = InvokeYamlConfig.parseTopLevelValues(from: source)
    }

    public static func load(_ root: String) throws -> Self {
        try Self(root: root, source: InvokeYamlConfig.readContent(invokeRoot: root))
    }

    public func updatedSource(root: String, current: String, changes: [String: String?]) throws -> String {
        guard root == self.root, current.utf8.elementsEqual(source.utf8) else {
            throw SettingsFailure(L10n.t("目录或配置已变化，请重新打开设置。", "Directory or YAML changed. Reopen Settings."))
        }
        for (key, value) in changes {
            guard InvokeYamlConfig.canEditScalar(key, in: source) else {
                throw SettingsFailure(L10n.t("字段 \(key) 重复或结构复杂，请手动编辑 YAML。",
                                             "Duplicate or complex field \(key). Edit the YAML manually."))
            }
            guard let value else { continue }
            if value.rangeOfCharacter(from: .newlines) != nil {
                throw SettingsFailure(L10n.t("配置不能包含换行。", "Values cannot include newlines."))
            }
            if key == "device_working_mem_gb" || key == "model_cache_keep_alive_min" {
                guard let n = Double(value), n.isFinite, n >= 0 else {
                    throw SettingsFailure(L10n.t("内存和保活时间必须为非负数。", "Memory and keep-alive must be nonnegative numbers."))
                }
            }
        }
        return InvokeYamlConfig.applyingChanges(in: source, changes: changes)
    }

    public func commit(root: String, changes: [String: String?]) throws -> Self {
        let current = try InvokeYamlConfig.readContent(invokeRoot: root)
        let updated = try updatedSource(root: root, current: current, changes: changes)
        if updated != source { try InvokeYamlConfig.writeContent(updated, invokeRoot: root) }
        return Self(root: root, source: updated)
    }
}
