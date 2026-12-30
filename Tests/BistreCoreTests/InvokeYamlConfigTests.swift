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

        let reloaded = InvokeYamlConfig.readContent(invokeRoot: tempDir.path)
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
        let changes = InvokeYamlConfig.diffChanges(loaded: loaded, desired: desired)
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
