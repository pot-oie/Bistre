import XCTest
@testable import BistreCore

final class WebUILocalePatcherTests: XCTestCase {
    func testPatchIndexHTML() {
        let original = #"<script>var ready = ["en"];</script>"#
        guard case .patched(let updated) = WebUILocalePatcher.patchIndexHTML(original) else {
            return XCTFail("Expected index.html to be patched")
        }
        XCTAssertTrue(updated.contains(#"var ready = ["en","zh-CN","zh"];"#))
        XCTAssertEqual(WebUILocalePatcher.patchIndexHTML(updated), .alreadyPatched)
        XCTAssertEqual(WebUILocalePatcher.patchIndexHTML("<html>no gate</html>"), .patternNotFound)
    }

    func testPatchShellSharedBundle() {
        let cases: [(String, Bool)] = [
            (#"const l={"en":{"translated":6469,"ready":true},"zh-CN":{"translated":512}}"#, true),
            (#"const l={"zh-CN":{"translated":1200,"ready":false}}"#, true),
            (#"const l={"fr":{"translated":100}}"#, false)
        ]

        for (source, shouldPatch) in cases {
            let outcome = WebUILocalePatcher.patchShellSharedBundle(source)
            if shouldPatch {
                guard case .patched(let updated) = outcome else {
                    XCTFail("Expected patch for: \(source)")
                    continue
                }
                XCTAssertTrue(updated.contains(#""ready":true"#))
                XCTAssertEqual(WebUILocalePatcher.patchShellSharedBundle(updated), .alreadyPatched)
            } else {
                XCTAssertEqual(outcome, .patternNotFound)
            }
        }
    }

    func testBackupPathAllowlist() {
        for (path, allowed) in [("locales/zh.json",true), ("locales/zh-CN.metadata.json",true),
                                ("assets/shell-shared-42.js",true), ("assets/shell-shared-a/../b.js",false),
                                ("assets/other.js",false), ("../index.html",false), ("locales/en.json",false)] {
            XCTAssertEqual(WebUILocalePatcher.isManagedPath(path), allowed)
        }
    }

    func testApplyAndRestoreRoundTripInTempDir() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("bistre-locale-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let distDir = tempRoot.appendingPathComponent(".venv/lib/python3.12/site-packages/invokeai/frontend/webv2/dist", isDirectory: true)
        let localesDir = distDir.appendingPathComponent("locales", isDirectory: true)
        let assetsDir = distDir.appendingPathComponent("assets", isDirectory: true)
        let srcDir = tempRoot.appendingPathComponent("src_locales", isDirectory: true)

        try fm.createDirectory(at: localesDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: srcDir, withIntermediateDirectories: true)

        let origZh = #"{"hello":"old"}"#
        let newZh = #"{"hello":"你好"}"#
        let origIndex = #"<script>var ready = ["en"];</script>"#
        let origBundle = #"const l={"en":{"translated":100,"ready":true},"zh-CN":{"translated":10}};"#

        try origZh.write(to: localesDir.appendingPathComponent("zh-CN.json"), atomically: true, encoding: .utf8)
        try origIndex.write(to: distDir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        try origBundle.write(to: assetsDir.appendingPathComponent("shell-shared-abc123.js"), atomically: true, encoding: .utf8)
        try newZh.write(to: srcDir.appendingPathComponent("zh-CN.json"), atomically: true, encoding: .utf8)

        let report = try WebUILocalePatcher.apply(invokeRoot: tempRoot.path, sourceLocalesURL: srcDir)
        XCTAssertEqual(report.copiedLocaleFiles, 2) // zh-CN.json + zh.json
        XCTAssertTrue(report.indexHtmlPatched)
        XCTAssertEqual(report.bundlePatchedCount, 1)
        XCTAssertTrue(report.warnings.isEmpty)
        XCTAssertTrue(WebUILocalePatcher.hasBackup(invokeRoot: tempRoot.path))
        XCTAssertEqual(try String(contentsOf: localesDir.appendingPathComponent("zh.json"), encoding: .utf8), newZh)

        try WebUILocalePatcher.restore(invokeRoot: tempRoot.path)
        XCTAssertEqual(try String(contentsOf: localesDir.appendingPathComponent("zh-CN.json"), encoding: .utf8), origZh)
        XCTAssertFalse(fm.fileExists(atPath: localesDir.appendingPathComponent("zh.json").path))
        XCTAssertEqual(try String(contentsOf: distDir.appendingPathComponent("index.html"), encoding: .utf8), origIndex)
        XCTAssertEqual(try String(contentsOf: assetsDir.appendingPathComponent("shell-shared-abc123.js"), encoding: .utf8), origBundle)
    }

    func testLegacyGateReversal() {
        for (value, expected) in [(1125, true), (6469, true), (8000, false)] {
            let line = #""zh-CN":{"translated":\#(value),"ready":true}"#
            let result = WebUILocalePatcher.revertLegacyGate(line, index: false)
            XCTAssertEqual(result, expected ? #""zh-CN":{"translated":1125}"# : line)
        }
        XCTAssertEqual(WebUILocalePatcher.revertLegacyGate(#"var ready = ["en","zh-CN","zh"];"#, index: true),
                       #"var ready = ["en"];"#)
    }
}
