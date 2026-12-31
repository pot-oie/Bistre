import Foundation

/// Mutable only under LogRingBuffer's lock. Cursors identify complete line boundaries.
struct LogHistory {
    private var slots: [String]
    private var head = 0
    private var count = 1
    private var bytes = 0
    private var cursor: UInt64 = 0
    private let byteLimit: Int
    private let lineLimit: Int

    init(capacity: Int, byteLimit: Int = 2 * 1024 * 1024) {
        slots = Array(repeating: "", count: max(1, capacity))
        self.byteLimit = max(1, byteLimit)
        lineLimit = min(self.byteLimit, 16 * 1024)
    }

    private mutating func evict() {
        bytes -= slots[head].utf8.count + 1
        slots[head] = ""
        head = (head + 1) % slots.count
        count -= 1
    }

    mutating func append(_ text: String) {
        var start = text.startIndex
        while start < text.endIndex {
            let end = text[start...].firstIndex(of: "\n") ?? text.endIndex
            let index = (head + count - 1) % slots.count
            bytes -= slots[index].utf8.count
            let segment = text[start..<end]
            if segment.utf8.count >= lineLimit {
                slots[index] = Self.suffix(segment, limit: lineLimit)
            } else {
                slots[index].append(contentsOf: segment)
                if slots[index].utf8.count > lineLimit {
                    slots[index] = Self.suffix(slots[index][...], limit: lineLimit)
                }
            }
            bytes += slots[index].utf8.count
            while count > 1 && bytes > byteLimit { evict() }
            guard end < text.endIndex else { break }
            if count == slots.count { evict() }
            count += 1
            bytes += 1
            cursor &+= 1
            if bytes > byteLimit { evict() }
            start = text.index(after: end)
        }
    }

    private static func suffix(_ line: Substring, limit: Int) -> String {
        let bytes = line.utf8.suffix(limit).drop(while: { $0 & 0xc0 == 0x80 })
        return String(decoding: bytes, as: UTF8.self)
    }

    func tail(_ n: Int) -> [String] {
        let amount = max(0, min(count, n))
        return ((count - amount)..<count).map { slots[(head + $0) % slots.count] }
    }

    func read(after previous: UInt64?) -> (lines: [String], cursor: UInt64, reset: Bool) {
        if let previous, previous <= cursor, cursor - previous < UInt64(count) {
            return (tail(Int(cursor - previous) + 1), cursor, false)
        }
        return (tail(count), cursor, true)
    }

    mutating func clear() {
        slots = Array(repeating: "", count: slots.count)
        head = 0
        count = 1
        bytes = 0
        cursor &+= 1
    }
}

/// Decode complete lines, retaining incomplete UTF-8 only until the next pipe read.
/// A pathological line is truncated once and discarded until the next delimiter.
final class LogStream {
    private var line = [UInt8]()
    private var afterCR = false
    private var truncated = false
    private let limit = 16 * 1024

    func consume(_ bytes: Data, end: Bool = false) -> String {
        var result = ""
        func finish() {
            if truncated {
                var n = limit - 20
                while n > 0 && line[n] & 0xc0 == 0x80 { n -= 1 }
                result += String(decoding: line.prefix(n), as: UTF8.self) + " … [truncated]"
            } else {
                result += String(decoding: line, as: UTF8.self)
            }
            result += "\n"
            line.removeAll(keepingCapacity: true)
            truncated = false
        }
        for byte in bytes {
            let skip = afterCR && byte == 10
            afterCR = byte == 13
            if skip { continue }
            if byte == 10 || afterCR { finish() }
            else if line.count < limit { line.append(byte) }
            else { truncated = true }
        }
        if end && !line.isEmpty { finish() }
        return result
    }
}
