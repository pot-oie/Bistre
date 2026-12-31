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

    func testStreamSplitsAndTerminators() {
        let input = Array("中文 🖌️\r\n2/20\r3/20\nlast".utf8)
        for i in 0...input.count {
            let stream = LogStream()
            let text = stream.consume(Data(input[..<i])) + stream.consume(Data(input[i...]), end: true)
            // EOF closes the last record so the next process starts on a separate line.
            XCTAssertEqual(text, "中文 🖌️\n2/20\n3/20\nlast\n")
        }
        let stream = LogStream()
        XCTAssertTrue(stream.consume(Data(repeating: 65, count: 100_000)).isEmpty)
        let truncated = stream.consume(Data("\nokay\n".utf8))
        XCTAssertLessThan(truncated.utf8.count, 16_420)
        XCTAssertTrue(truncated.hasSuffix("[truncated]\nokay\n"))
    }

    func testHistoryEvictionAndCursor() {
        for cap in [1, 2, 5, 17] {
            var history = LogHistory(capacity: cap, byteLimit: 16)
            for i in 0..<64 {
                history.append("第\(i)行\n")
                let lines = history.tail(100)
                XCTAssertLessThanOrEqual(lines.count, cap)
                XCTAssertLessThanOrEqual(lines.joined(separator: "\n").utf8.count, 16)
                XCTAssertEqual(lines.last, "")
            }
        }
        var history = LogHistory(capacity: 4, byteLimit: 9)
        history.append("a\nb\n")
        let first = history.read(after: nil)
        history.append("c\n")
        XCTAssertEqual(history.read(after: first.cursor).lines, ["c", ""])
        history.append(String(repeating: "水", count: 100))
        XCTAssertEqual(history.tail(4), ["水水水"])
        XCTAssertTrue(history.read(after: first.cursor).reset)
        let old = history.read(after: nil).cursor
        history.clear()
        XCTAssertTrue(history.read(after: old).reset)
        XCTAssertEqual(history.tail(1), [""])
    }
}
