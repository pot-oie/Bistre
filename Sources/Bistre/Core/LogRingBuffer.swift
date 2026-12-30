import Foundation

final class LogRingBuffer {
    private let lock = NSLock()
    private var lines: [String] = []
    private let maxLines: Int
    private let maxLogFileBytes: UInt64 = 10 * 1024 * 1024 // 10 MB rotation threshold

    private var fileHandle: FileHandle?
    private let fileQueue = DispatchQueue(label: "dev.bistre.app.logwriter", qos: .utility)
    private var logFilePath: String

    private var subscribers: [UUID: (String) -> Void] = [:]

    init(logFilePath: String, maxLines: Int = 5000) {
        self.logFilePath = logFilePath
        self.maxLines = maxLines
        openLogFile()
    }

    deinit {
        try? fileHandle?.close()
    }

    func updateLogFilePath(_ newPath: String) {
        fileQueue.async {
            try? self.fileHandle?.close()
            self.fileHandle = nil
            self.logFilePath = newPath
            self.openLogFile()
        }
    }

    private func openLogFile() {
        let fm = FileManager.default
        let dir = (logFilePath as NSString).deletingLastPathComponent
        if !fm.fileExists(atPath: dir) {
            try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        if fm.fileExists(atPath: logFilePath),
           let attrs = try? fm.attributesOfItem(atPath: logFilePath),
           let size = attrs[.size] as? UInt64,
           size > maxLogFileBytes {
            let backupPath = logFilePath + ".old"
            try? fm.removeItem(atPath: backupPath)
            try? fm.moveItem(atPath: logFilePath, toPath: backupPath)
        }
        if !fm.fileExists(atPath: logFilePath) {
            fm.createFile(atPath: logFilePath, contents: nil)
        }
        fileHandle = FileHandle(forWritingAtPath: logFilePath)
        fileHandle?.seekToEndOfFile()
    }

    private static let ansiRegex = try? NSRegularExpression(
        pattern: "\\x1B\\[[0-9;?]*[ -/]*[@-~]|\\x1B\\][^\\x07]*\\x07",
        options: []
    )

    static func stripANSI(_ text: String) -> String {
        guard text.contains("\u{001B}"), let regex = ansiRegex else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
    }

    func append(_ rawChunk: String) {
        let chunk = Self.stripANSI(rawChunk).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        guard !chunk.isEmpty else { return }

        // Persist asynchronously
        fileQueue.async { [weak self] in
            guard let self = self, let data = chunk.data(using: .utf8) else { return }
            self.fileHandle?.write(data)
        }

        // Store in bounded ring buffer and notify subscribers
        let callbacks: [(String) -> Void]
        lock.lock()
        let newLines = chunk.components(separatedBy: .newlines)
        if !lines.isEmpty, let first = newLines.first {
            lines[lines.count - 1] += first
            if newLines.count > 1 {
                lines.append(contentsOf: newLines.dropFirst())
            }
        } else {
            lines.append(contentsOf: newLines)
        }
        if lines.count > maxLines {
            lines.removeFirst(lines.count - maxLines)
        }
        callbacks = Array(subscribers.values)
        lock.unlock()

        DispatchQueue.main.async {
            for cb in callbacks {
                cb(chunk)
            }
        }
    }

    func appendSystem(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        let ts = formatter.string(from: Date())
        append("[\(ts)] [Bistre] \(message)\n")
    }

    func snapshot() -> String {
        lock.lock()
        defer { lock.unlock() }
        return lines.joined(separator: "\n")
    }

    func tailLines(_ count: Int) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(lines.suffix(count)).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    func clear() {
        lock.lock()
        lines.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    @discardableResult
    func subscribe(_ handler: @escaping (String) -> Void) -> UUID {
        let id = UUID()
        lock.lock()
        subscribers[id] = handler
        lock.unlock()
        return id
    }

    func unsubscribe(_ id: UUID) {
        lock.lock()
        subscribers.removeValue(forKey: id)
        lock.unlock()
    }
}
