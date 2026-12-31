import XCTest
@testable import BistreCore

final class DiagnosticsParsingTests: XCTestCase {
    func testLsofParsersTable() {
        XCTAssertEqual(NetworkDiagnostics.parseListeningPID(fromLsofOutput: "p4321\ncPython\n"), 4321)
        XCTAssertNil(NetworkDiagnostics.parseListeningPID(fromLsofOutput: "cPython\n"))

        let occupantCases: [(output: String, expected: String?)] = [
            ("p12345\ncpython3.12\n", "python3.12 (PID 12345)"),
            ("p999\n", "PID 999"),
            ("cnode\n", nil),
            ("", nil)
        ]
        for c in occupantCases {
            XCTAssertEqual(NetworkDiagnostics.parsePortOccupant(fromLsofOutput: c.output), c.expected)
        }
    }

    func testHealthMonitorPayloadParsers() {
        let versionData = Data(#"{"version":"5.12.0"}"#.utf8)
        XCTAssertEqual(HealthMonitor.parseAppVersion(from: versionData), "5.12.0")
        XCTAssertNil(HealthMonitor.parseAppVersion(from: Data(#"{"version":""}"#.utf8)))

        let queueData = Data(#"{"queue":{"in_progress":1,"pending":3,"completed":12}}"#.utf8)
        let queue = HealthMonitor.parseQueueStatus(from: queueData)
        XCTAssertEqual(queue, QueueBusyStatus(inProgress: 1, pending: 3, completed: 12))
        XCTAssertEqual(queue?.isBusy, true)
        XCTAssertNil(HealthMonitor.parseQueueStatus(from: Data(#"{}"#.utf8)))
    }

    func testServiceStateFlagsAndByteFormatting() {
        let states: [(state: ServiceState, healthy: Bool, active: Bool)] = [
            (.idle, false, false),
            (.starting, false, true),
            (.running(pid: 42, version: "5.12.0"), true, true),
            (.externalAttached(version: nil), true, true),
            (.stopping, false, false),
            (.portConflict(port: 9090), false, false),
            (.crashed(exitCode: 1), false, false)
        ]
        for s in states {
            XCTAssertEqual(s.state.isHealthy, s.healthy)
            XCTAssertEqual(s.state.isActive, s.active)
        }

        XCTAssertEqual(ResourceMetrics.formatBytes(512 * 1_048_576), "512 MB")
        XCTAssertEqual(ResourceMetrics.formatBytes(2_147_483_648), "2.0 GB")
        XCTAssertEqual(ResourceMetrics.formatGBCompact(16 * 1_073_741_824), "16 GB")
    }

    func testSystemProxyParserTable() {
        let cases: [(dict: [AnyHashable: Any], expected: String?)] = [
            ([:], nil),
            (["HTTPEnable": 0, "HTTPProxy": "127.0.0.1", "HTTPPort": 7890], nil),
            (["HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": 7890], "http://127.0.0.1:7890"),
            (["HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": 7891], "http://127.0.0.1:7891"),
            (["SOCKSEnable": 1, "SOCKSProxy": "127.0.0.1", "SOCKSPort": 1080], "socks5://127.0.0.1:1080")
        ]
        for c in cases {
            XCTAssertEqual(NetworkDiagnostics.parseSystemProxySettings(c.dict), c.expected)
        }
    }

    func testQueueAndIdentityContracts() {
        for counts in ["{}", #"{"pending":1,"in_progress":0}"#,
                       #"{"in_progress":false,"pending":0,"completed":0}"#,
                       #"{"pending":0,"in_progress":-1,"completed":0}"#] {
            XCTAssertNil(HealthMonitor.parseQueueStatus(from: Data("{\"queue\":\(counts)}".utf8)))
        }
        for issue in [QueueIssue.unavailable, .invalid, .unauthorized] {
            XCTAssertFalse(QueueReading.unknown(issue).safeToStop)
        }
        for (running, pending, safe) in [(0,0,true), (0,1,false), (1,0,false)] {
            let jobs = QueueBusyStatus(inProgress: running, pending: pending, completed: 2)
            XCTAssertEqual(QueueReading.known(jobs).safeToStop, safe)
        }
        for (before, after, expected) in [(10,10,0), (3,0,0), (4,6,2)] {
            XCTAssertEqual(QueueReading.completionDelta(from: before, to: after), expected)
        }
        XCTAssertTrue(HealthMonitor.isSetupStatus(Data(#"{"setup_required":false,"multiuser_enabled":true}"#.utf8)))
        XCTAssertFalse(HealthMonitor.isSetupStatus(Data(#"{"version":"1.2.3"}"#.utf8)))
        for v in ["ok", "7", "7.0 beta", "<html>"] {
            XCTAssertNil(HealthMonitor.parseAppVersion(from: Data("{\"version\":\"\(v)\"}".utf8)))
        }
    }

    func testExternalLaunchIdentity() {
        let bin = "/A/.venv/bin/invokeai-web"
        let cases: [([String], Bool)] = [
            ([bin, "--root", "/A"], true), (["/A/.venv/bin/python3.12", bin, "--root=/A"], true),
            (["other", bin], false), (["python", "other", bin], false), ([bin, "--root"], false),
            ([bin, "--root=/B"], false), ([bin, "--root", "/A", "--root", "/B"], false),
            (["/B/.venv/bin/invokeai-web"], false)
        ]
        for (args, valid) in cases {
            XCTAssertEqual(ExternalService.matchesLaunch(args, bin: bin, root: "/A"), valid)
        }
    }

    func testWebPermissions() throws {
        let base = try XCTUnwrap(URL(string: "http://127.0.0.1:9090"))
        for (url, allowed) in [("http://127.0.0.1:9090/gallery", true), ("http://localhost:9090", false),
                               ("https://127.0.0.1:9090", false), ("http://127.0.0.1:9091", false),
                               ("about:blank", false), ("http://name@127.0.0.1:9090", false)] {
            XCTAssertEqual(WebPageRole.matchesOrigin(try XCTUnwrap(URL(string: url)), base: base), allowed)
        }
        let cases: [(WebPageRole, String, Bool)] = [
            (.workspace,"restart",false), (.workspace,"queueSnapshot",true), (.workspace,"installInvokeAI",false),
            (.onboarding,"installInvokeAI",true), (.installing,"openConsole",true), (.installing,"cancelInstall",true),
            (.installing,"restart",false), (.inactive,"openConsole",false), (.error(resumable:false),"resumeInstall",false),
            (.error(resumable:true),"resumeInstall",true), (.onboarding,"saveBlob",false)
        ]
        for (role, action, allowed) in cases { XCTAssertEqual(role.allows(action), allowed) }
        for (color, valid) in [("#1234af",true), ("000000",false), ("#fff;xx",false), ("#abcdef ",false)] {
            XCTAssertEqual(WebPageRole.validTheme(color), valid)
        }
    }

    func testOutputDirectoryResolution() {
        let cases = [("", "", "/root/outputs"), ("folder name", "", "/root/folder name"),
                     ("/Volumes/Images", "", "/Volumes/Images"), ("images", "/Volumes/Custom", "/Volumes/Custom")]
        for (yaml, env, expected) in cases {
            XCTAssertEqual(RuntimeSession.outputPath(root: "/root", values: ["outputs_dir": yaml],
                environment: ["INVOKEAI_OUTPUTS_DIR": env]), expected)
        }
    }
}
