import XCTest
@testable import BistreCore

final class UpdatePolicyTests: XCTestCase {
    func testShouldRunAutoCheckTable() {
        let day: TimeInterval = 24 * 60 * 60
        let now: TimeInterval = 1_700_000_000

        let cases: [(enabled: Bool, last: TimeInterval, expected: Bool)] = [
            (false, 0, false),
            (false, now - 2 * day, false),
            (true, 0, true),
            (true, now - 60, false),
            (true, now - day + 1, false),
            (true, now - day, true),
            (true, now - 2 * day, true)
        ]

        for c in cases {
            XCTAssertEqual(
                UpdatePolicy.shouldRunAutoCheck(enabled: c.enabled, lastCheckAt: c.last, now: now, interval: day),
                c.expected
            )
        }
    }

    func testShouldNotifyTable() {
        let cases: [(latest: String?, current: String?, ignored: String?, expected: Bool)] = [
            (nil, "1.2.2", nil, false),
            ("1.3.0", nil, nil, false),
            ("1.2.2", "1.2.2", nil, false),
            ("1.2.1", "1.2.2", nil, false),
            ("1.3.0", "1.2.2", nil, true),
            ("1.3.0", "1.2.2", "1.3.0", false),
            ("1.3.0", "1.2.2", "1.3.1", false),
            ("1.3.1", "1.2.2", "1.3.0", true),
            ("v7.1.0", "7.0.1", "v7.0.2", true),
            ("v7.1.0", "7.0.1", "7.1.0", false)
        ]

        for c in cases {
            XCTAssertEqual(
                UpdatePolicy.shouldNotify(latestVersion: c.latest, currentVersion: c.current, ignoredVersion: c.ignored),
                c.expected,
                "latest=\(String(describing: c.latest)) current=\(String(describing: c.current)) ignored=\(String(describing: c.ignored))"
            )
        }
    }
}
