import XCTest
@testable import BistreCore

final class SemVerTests: XCTestCase {
    func testVersionComparisonTable() {
        let cases: [(lhs: String, rhs: String, expected: Bool, label: String)] = [
            ("5.12.0", "5.11.9", true, "minor bump"),
            ("5.10.0", "5.9.9", true, "double-digit minor > single-digit"),
            ("v5.12.1", "5.12.0", true, "leading v prefix"),
            ("V6.0", "5.99.99", true, "two-segment major bump"),
            ("5.12.0", "5.12", false, "missing patch equals zero"),
            ("5.12.0", "5.12.0", false, "identical versions"),
            ("5.11.0", "5.12.0", false, "older version"),
            ("5.12.1-rc1", "5.12.0", true, "prerelease suffix stripped to base"),
            ("5.12.0+build.42", "5.12.0", false, "build metadata ignored"),
            ("", "1.0.0", false, "empty lhs"),
            ("invalid", "1.0.0", false, "non-numeric lhs")
        ]

        for c in cases {
            XCTAssertEqual(
                SemVer.isVersion(c.lhs, newerThan: c.rhs),
                c.expected,
                "Failed case: \(c.label) (\(c.lhs) > \(c.rhs))"
            )
        }
    }
}
