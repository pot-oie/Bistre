import XCTest
@testable import BistreCore

final class LogRingBufferTests: XCTestCase {
    func testStripANSITable() {
        let cases: [(input: String, expected: String)] = [
            ("plain text", "plain text"),
            ("\u{001B}[32mINFO\u{001B}[0m ready", "INFO ready"),
            ("\u{001B}[1;31mERROR\u{001B}[0m: boom", "ERROR: boom"),
            ("\u{001B}]0;Window Title\u{0007}hello", "hello")
        ]
        for c in cases {
            XCTAssertEqual(LogRingBuffer.stripANSI(c.input), c.expected)
        }
    }

    func testChunkJoiningLineNormalizationAndRingCap() {
        let buffer = LogRingBuffer(logFilePath: nil, maxLines: 4)
        buffer.append("line1-a")
        buffer.append("line1-b\r\nline2\rline3\nline4\nline5\n")

        let tail = buffer.tailLines(10)
        XCTAssertEqual(tail, ["line3", "line4", "line5"])

        buffer.clear()
        XCTAssertEqual(buffer.snapshot(), "")
    }
}
