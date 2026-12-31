import XCTest
@testable import BistreCore

final class InvokeYamlConfigTests: XCTestCase {
    func testParseTopLevelValues() {
        let yaml = """
        # Internal metadata - do not edit:
        schema_version: 4.0.3
        # multiuser: true
        multiuser: false # single user
        precision: "float32"
        models_dir: '/Volumes/SSD/Invoke Models'
        nested:
          precision: float16
        """
        let parsed = InvokeYamlConfig.parseTopLevelValues(from: yaml)
        XCTAssertEqual(parsed["schema_version"], "4.0.3")
        XCTAssertEqual(parsed["multiuser"], "false")
        XCTAssertEqual(parsed["precision"], "float32")
        XCTAssertEqual(parsed["models_dir"], "/Volumes/SSD/Invoke Models")
        XCTAssertNil(parsed["nested"])
        XCTAssertTrue(InvokeYamlConfig.hasExplicitKey(in: yaml, key: "multiuser"))
        XCTAssertFalse(InvokeYamlConfig.hasExplicitKey(in: yaml, key: "clear_vram_after_session"))
    }

    func testSettingValuePreservesCommentsAndSkipsProtectedKeys() {
        let original = """
        # Keep this header
        schema_version: 4.0.3
        multiuser: true # keep inline comment
        precision: float16
        unmanaged_custom_key: hello
        """

        let updated = InvokeYamlConfig.settingValue(in: original, key: "multiuser", value: "false")
        XCTAssertTrue(updated.contains("# Keep this header"))
        XCTAssertTrue(updated.contains("multiuser: false # keep inline comment"))
        XCTAssertTrue(updated.contains("unmanaged_custom_key: hello"))

        let withPath = InvokeYamlConfig.settingValue(in: updated, key: "models_dir", value: "/Volumes/My SSD/models")
        XCTAssertTrue(withPath.contains("models_dir: \"/Volumes/My SSD/models\""))

        // Protected keys must not be modified
        XCTAssertEqual(InvokeYamlConfig.settingValue(in: original, key: "port", value: "9999"), original)
        XCTAssertEqual(InvokeYamlConfig.settingValue(in: original, key: "host", value: "0.0.0.0"), original)
        XCTAssertEqual(InvokeYamlConfig.settingValue(in: original, key: "schema_version", value: "9.9.9"), original)
    }

    func testRemovingKeyAndNewFile() {
        let original = """
        schema_version: 4.0.3
        multiuser: false
        precision: float32
        """
        let removed = InvokeYamlConfig.removingKey(in: original, key: "precision")
        XCTAssertFalse(removed.contains("precision:"))
        XCTAssertTrue(removed.contains("multiuser: false"))

        let created = InvokeYamlConfig.settingValue(in: "", key: "multiuser", value: "false")
        XCTAssertTrue(created.contains("schema_version: 4.0.3"))
        XCTAssertTrue(created.contains("multiuser: false"))
    }

    func testSnapshotCommitPlan() throws {
        let input = "auto_tiled_decode: false # manual\nenable_partial_loading: false\nmodel_cache_keep_alive_min: 5\n"
        let settings = EngineSettings(root: "/A", source: input)
        let noEdits = InvokeYamlConfig.diffChanges(loaded: settings.values, desired: settings.values)
        XCTAssertTrue(noEdits.isEmpty)
        let defaults = Dictionary(uniqueKeysWithValues: InvokeYamlConfig.managedFields.map { ($0.key, $0.defaultValue) })
        XCTAssertEqual(defaults["auto_tiled_decode"], "true")
        XCTAssertEqual(defaults["enable_partial_loading"], "true")
        XCTAssertEqual(defaults["model_cache_keep_alive_min"], "0")
        let changes = InvokeYamlConfig.diffChanges(loaded: settings.values, desired: ["precision": "float32"])
        XCTAssertEqual(try settings.updatedSource(root: "/A", current: input, changes: changes), input + "precision: float32\n")
        for (root, text) in [("/B", input), ("/A", input + "# external")] {
            XCTAssertThrowsError(try settings.updatedSource(root: root, current: text, changes: changes))
        }
        for bad in ["-1", "nan", "1e900", "abc", "5\nport: 1"] {
            XCTAssertThrowsError(try settings.updatedSource(root: "/A", current: input, changes: ["device_working_mem_gb": bad]))
        }
        let manual = InvokeYamlConfig.diffChanges(loaded: [:], desired: settings.values)
        XCTAssertEqual(manual.count, 3)
        let reset = InvokeYamlConfig.diffChanges(loaded: settings.values, desired: defaults, reset: true)
        XCTAssertEqual(reset.count, 3)
        XCTAssertTrue(reset.values.allSatisfy { $0 == nil })
    }

    func testEditingOnlyUnambiguousScalars() throws {
        for input in ["models_dir: a\nmodels_dir: b", "models_dir: |\n  dir", "models_dir:\n  path: old"] {
            let settings = EngineSettings(root: "/A", source: input)
            XCTAssertThrowsError(try settings.updatedSource(root: "/A", current: input, changes: ["models_dir": "new"]))
        }
        let source = "'models_dir': 'it''s here' # custom\r\ncustom: 5\r\n"
        let snapshot = EngineSettings(root: "/A", source: source)
        XCTAssertEqual(snapshot.values["models_dir"], "it's here")
        for path in ["#draft", "true", "0", "a\\b", "one \"two\"", "foo/bar"] {
            let text = try snapshot.updatedSource(root: "/A", current: source, changes: ["models_dir": path])
            XCTAssertTrue(text.hasSuffix(" # custom\r\ncustom: 5\r\n"))
            XCTAssertEqual(InvokeYamlConfig.parseTopLevelValues(from: text)["models_dir"], path)
        }
        let zero = InvokeYamlConfig.diffChanges(loaded: [:], desired: ["model_cache_keep_alive_min": "0"])
        XCTAssertEqual(zero["model_cache_keep_alive_min"] ?? nil, "0")
    }

    func testAtomicFileRoundTripPreservesComments() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("bistre-yaml-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempDir) }
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let initial = """
        # Header comment
        schema_version: 4.0.3
        precision: auto # keep me
        custom_flag: true
        """
        try InvokeYamlConfig.writeContent(initial, invokeRoot: tempDir.path)
        try InvokeYamlConfig.setSingleValue("float32", forKey: "precision", invokeRoot: tempDir.path)

        let reloaded = try InvokeYamlConfig.readContent(invokeRoot: tempDir.path)
        XCTAssertTrue(reloaded.contains("# Header comment"))
        XCTAssertTrue(reloaded.contains("precision: float32 # keep me"))
        XCTAssertTrue(reloaded.contains("custom_flag: true"))
    }

    func testDiffChangesRemovesDefaultsExceptMultiuser() {
        let loaded: [String: String] = [
            "precision": "float32",
            "clear_vram_after_session": "true",
            "device_working_mem_gb": "6",
            "multiuser": "false"
        ]
        let desired: [String: String] = [
            "precision": "auto",               // back to default -> remove
            "clear_vram_after_session": "false", // back to default -> remove
            "device_working_mem_gb": "3",      // back to default -> remove
            "models_dir": "models",            // already absent & default -> no-op
            "multiuser": "true"                // default, but multiuser keeps explicit value
        ]
        let changes = InvokeYamlConfig.diffChanges(loaded: loaded, desired: desired, reset: true)
        XCTAssertTrue(changes.keys.contains("precision"))
        XCTAssertNil(changes["precision"]!)
        XCTAssertTrue(changes.keys.contains("clear_vram_after_session"))
        XCTAssertNil(changes["clear_vram_after_session"]!)
        XCTAssertTrue(changes.keys.contains("device_working_mem_gb"))
        XCTAssertNil(changes["device_working_mem_gb"]!)
        XCTAssertFalse(changes.keys.contains("models_dir"))
        XCTAssertEqual(changes["multiuser"] ?? nil, "true")
    }
}
