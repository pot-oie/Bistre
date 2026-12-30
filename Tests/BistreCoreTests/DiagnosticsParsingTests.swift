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
}
