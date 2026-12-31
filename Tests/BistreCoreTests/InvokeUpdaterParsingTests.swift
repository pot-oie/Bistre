import XCTest
@testable import BistreCore

final class InvokeUpdaterParsingTests: XCTestCase {
    func testSimpleIndexHTMLExtractsHighestStableVersion() {
        let html = """
        <a href="invokeai-5.9.0-py3-none-any.whl">invokeai-5.9.0-py3-none-any.whl</a>
        <a href="invokeai-5.12.0rc1-py3-none-any.whl">invokeai-5.12.0rc1-py3-none-any.whl</a>
        <a href="invokeai-5.10.2.tar.gz">invokeai-5.10.2.tar.gz</a>
        <a href="invokeai-5.11.0a1-py3-none-any.whl">invokeai-5.11.0a1-py3-none-any.whl</a>
        <a href="invokeai-5.10.1-py3-none-any.whl">invokeai-5.10.1-py3-none-any.whl</a>
        """
        XCTAssertEqual(InvokeUpdater.extractHighestStableVersion(fromSimpleHTML: html), "5.10.2")
        XCTAssertNil(InvokeUpdater.extractHighestStableVersion(fromSimpleHTML: "<html>no wheels</html>"))
    }

    func testPyPIAndGitHubParsersTable() {
        let pypiJSON = Data(#"{"info":{"version":" 5.13.1 "}}"#.utf8)
        XCTAssertEqual(InvokeUpdater.parsePyPIJSONVersion(from: pypiJSON), "5.13.1")
        XCTAssertNil(InvokeUpdater.parsePyPIJSONVersion(from: Data(#"{}"#.utf8)))

        let redirectCases: [(url: String, expected: String?)] = [
            ("https://github.com/invoke-ai/InvokeAI/releases/tag/v5.12.0", "5.12.0"),
            ("https://github.com/pot-oie/bistre/releases/tag/V1.4.2?ref=app", "1.4.2"),
            ("https://github.com/pot-oie/bistre/releases/latest", nil)
        ]
        for c in redirectCases {
            XCTAssertEqual(InvokeUpdater.extractTagVersion(fromGitHubRedirectURL: c.url), c.expected)
        }

        let ghAPI = Data(#"{"tag_name":"v1.5.0","html_url":"https://github.com/pot-oie/bistre/releases/tag/v1.5.0"}"#.utf8)
        let parsed = AppUpdateChecker.parseReleaseAPIResponse(ghAPI)
        XCTAssertEqual(parsed?.version, "1.5.0")
        XCTAssertEqual(parsed?.url?.absoluteString, "https://github.com/pot-oie/bistre/releases/tag/v1.5.0")
    }

    func testProgressClassifiersTable() {
        let installCases: [(line: String, expectedPercent: Int)] = [
            ("Creating virtual environment at .venv", 22),
            ("Resolved 120 packages in 1.2s", 36),
            ("Downloading torch-2.5.1.whl", 56),
            ("Installing collected packages: invokeai", 78),
            ("Successfully installed invokeai-5.12.0", 94),
            ("unrelated log line", 18)
        ]
        for c in installCases {
            XCTAssertEqual(InvokeUpdater.classifyProgress(for: c.line).0, c.expectedPercent)
        }

        let startupCases: [(line: String, expectedPercent: Int)] = [
            ("Using torch device: mps", 48),
            ("Initializing database at invokeai.db", 78),
            ("Invoke running on http://127.0.0.1:9090", 96),
            ("booting...", 22)
        ]
        for c in startupCases {
            XCTAssertEqual(BackendProcessManager.classifyStartupProgress(for: c.line).0, c.expectedPercent)
        }
    }

    func testBackupPathAndUpgradeTarget() throws {
        for (yaml, env, directory) in [("", "", "/root/databases"), ("db_dir: 'data dir'", "", "/root/data dir"),
                                      ("db_dir: /Volumes/DB", "", "/Volumes/DB"), ("db_dir: other", "override", "/root/override")] {
            let url = try DatabaseBackup.databaseURL(root: "/root", yaml: yaml, environment: ["INVOKEAI_DB_DIR": env])
            XCTAssertEqual(url.path, directory + "/invokeai.db")
        }
        for yaml in ["db_dir: |", "db_dir: *path", "db_dir: a\ndb_dir: b", "db_dir:"] {
            XCTAssertThrowsError(try DatabaseBackup.databaseURL(root: "/root", yaml: yaml, environment: [:]))
        }
        for (version, ok) in [("7.0.1",true),("7.0.1.dev0",false),("7.0.*",false),(" 7.0.1",false)] {
            XCTAssertEqual(InvokeUpdater.isStableRelease(version), ok)
        }
    }
}
