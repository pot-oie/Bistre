import Foundation
import SQLite3

enum DatabaseBackup {
    static func databaseURL(root: String, yaml: String, environment: [String: String]) throws -> URL {
        let parsed = InvokeYamlConfig.parseTopLevelValues(from: yaml)
        let configured = environment["INVOKEAI_DB_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        let path = configured ?? parsed["db_dir"] ?? "databases"
        let declarations = yaml.split(whereSeparator: \.isNewline).filter {
            $0.trimmingCharacters(in: .whitespaces).range(of: #"^(?:db_dir|"db_dir"|'db_dir')\s*:"# , options: .regularExpression) != nil
        }
        guard configured != nil || (InvokeYamlConfig.canEditScalar("db_dir", in: yaml)
            && declarations.count == (parsed["db_dir"] == nil ? 0 : 1)
            && !path.isEmpty && !["|", ">", "*", "&", "!", "[", "{"].contains(where: path.hasPrefix)) else {
            throw SettingsFailure(L10n.t("无法确认数据库目录。", "Cannot resolve database directory."))
        }
        let base = URL(fileURLWithPath: root, isDirectory: true)
        return URL(fileURLWithPath: path, isDirectory: true, relativeTo: base)
            .standardizedFileURL.appendingPathComponent("invokeai.db")
    }

    static func create(root: String, version: String, cancelled: () -> Bool) throws -> URL? {
        let yaml = try InvokeYamlConfig.readContent(invokeRoot: root)
        let url = try databaseURL(root: root, yaml: yaml, environment: ProcessInfo.processInfo.environment)
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard (attributes[.size] as? NSNumber)?.intValue ?? 0 > 0 else { throw failure }
        } catch CocoaError.fileReadNoSuchFile {
            // A newly installed environment may not have run yet. Never skip a missing custom store.
            guard ProcessInfo.processInfo.environment["INVOKEAI_DB_DIR"]?.isEmpty != false,
                  !InvokeYamlConfig.hasExplicitKey(in: yaml, key: "db_dir"),
                  url.path == URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent("databases/invokeai.db").standardizedFileURL.path,
                  !FileManager.default.fileExists(atPath: url.path + "-wal") else { throw failure }
            return nil
        }
        let safeVersion = String(version.filter { $0.isLetter || $0.isNumber || ".-".contains($0) }.prefix(40))
        let suffix = "\(safeVersion)-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8))"
        let target = url.appendingPathExtension("bak-" + suffix)
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".bistre-\(UUID().uuidString)")
        defer {
            for suffix in ["", "-wal", "-shm", "-journal"] { try? FileManager.default.removeItem(atPath: temporary.path + suffix) }
        }
        try snapshot(from: url, to: temporary, cancelled: cancelled)
        try FileManager.default.moveItem(at: temporary, to: target)
        return target
    }

    private static var failure: SettingsFailure {
        SettingsFailure(L10n.t("无法创建或校验数据库备份，升级已停止。请检查目录、空间和数据库占用。",
                               "Database backup or verification failed. Upgrade stopped. Check the path, free space and database locks."))
    }

    private static func snapshot(from url: URL, to temporary: URL, cancelled: () -> Bool) throws {
        var source: OpaquePointer?
        var dest: OpaquePointer?
        defer { sqlite3_close(source); sqlite3_close(dest) }
        guard sqlite3_open_v2(url.path, &source, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              sqlite3_open_v2(temporary.path, &dest, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK,
              let backup = sqlite3_backup_init(dest, "main", source, "main") else { throw failure }
        var rc = SQLITE_OK
        let deadline = DispatchTime.now() + 120
        while rc == SQLITE_OK && !cancelled() && DispatchTime.now() < deadline {
            rc = sqlite3_backup_step(backup, 256)
        }
        guard sqlite3_backup_finish(backup) == SQLITE_OK, rc == SQLITE_DONE, !cancelled() else { throw failure }
        // A portable backup must open read-only without creating WAL sidecars.
        guard sqlite3_exec(dest, "PRAGMA journal_mode=DELETE", nil, nil, nil) == SQLITE_OK else { throw failure }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(dest, "PRAGMA quick_check(1)", -1, &statement, nil) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_ROW, let value = sqlite3_column_text(statement, 0),
              String(cString: value) == "ok", !cancelled() else { throw failure }
    }
}
