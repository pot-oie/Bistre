import Foundation

public final class LogRingBuffer {
    private let lock = NSLock()
    private var lines: [String] = []
    private let maxLines: Int
    private let maxLogFileBytes: UInt64

    private var fileHandle: FileHandle?
    private var currentFileBytes: UInt64 = 0
    private let fileQueue = DispatchQueue(label: "dev.bistre.app.logwriter", qos: .utility)
    private var logFilePath: String?

    private var subscribers: [UUID: (String) -> Void] = [:]

    private static let timestampLock = NSLock()
    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    public init(logFilePath: String?, maxLines: Int = 5000, maxLogFileBytes: UInt64 = 10 * 1024 * 1024) {
        self.logFilePath = logFilePath
        self.maxLines = maxLines
        self.maxLogFileBytes = maxLogFileBytes
        if logFilePath != nil {
            fileQueue.async { [weak self] in
                self?.openLogFileLocked()
            }
        }
    }

    deinit {
        try? fileHandle?.close()
    }

    public func updateLogFilePath(_ newPath: String) {
        fileQueue.async { [weak self] in
            guard let self = self else { return }
            try? self.fileHandle?.close()
            self.fileHandle = nil
            self.currentFileBytes = 0
            self.logFilePath = newPath
            self.openLogFileLocked()
        }
    }

    private func openLogFileLocked() {
        guard let path = logFilePath, !path.isEmpty else { return }
        let fm = FileManager.default
        let dir = (path as NSString).deletingLastPathComponent
        if !fm.fileExists(atPath: dir) {
            try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        if fm.fileExists(atPath: path),
           let attrs = try? fm.attributesOfItem(atPath: path),
           let size = attrs[.size] as? UInt64 {
            if size >= maxLogFileBytes {
                rotateFileLocked(at: path)
            } else {
                currentFileBytes = size
            }
        } else {
            currentFileBytes = 0
        }
        if !fm.fileExists(atPath: path) {
            fm.createFile(atPath: path, contents: nil)
        }
        fileHandle = FileHandle(forWritingAtPath: path)
        fileHandle?.seekToEndOfFile()
    }

    private func rotateFileLocked(at path: String) {
        try? fileHandle?.close()
        fileHandle = nil
        let fm = FileManager.default
        let backupPath = path + ".old"
        try? fm.removeItem(atPath: backupPath)
        try? fm.moveItem(atPath: path, toPath: backupPath)
        fm.createFile(atPath: path, contents: nil)
        fileHandle = FileHandle(forWritingAtPath: path)
        fileHandle?.seekToEndOfFile()
        currentFileBytes = 0
    }

    private static let ansiRegex = try? NSRegularExpression(
        pattern: "\\x1B\\[[0-9;?]*[ -/]*[@-~]|\\x1B\\][^\\x07]*\\x07",
        options: []
    )

    public static func stripANSI(_ text: String) -> String {
        guard text.contains("\u{001B}"), let regex = ansiRegex else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
    }

    public func append(_ rawChunk: String) {
        let chunk = Self.stripANSI(rawChunk)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        guard !chunk.isEmpty else { return }

        // Persist asynchronously with runtime size-based rotation
        if logFilePath != nil {
            fileQueue.async { [weak self] in
                guard let self = self,
                      let path = self.logFilePath,
                      let data = chunk.data(using: .utf8) else { return }
                if self.fileHandle == nil {
                    self.openLogFileLocked()
                }
                if self.currentFileBytes + UInt64(data.count) > self.maxLogFileBytes {
                    self.rotateFileLocked(at: path)
                }
                self.fileHandle?.write(data)
                self.currentFileBytes += UInt64(data.count)
            }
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

        if !callbacks.isEmpty {
            DispatchQueue.main.async {
                for cb in callbacks {
                    cb(chunk)
                }
            }
        }
    }

    public func appendSystem(_ message: String) {
        Self.timestampLock.lock()
        let ts = Self.timestampFormatter.string(from: Date())
        Self.timestampLock.unlock()
        append("[\(ts)] [Bistre] \(message)\n")
    }

    public func snapshot() -> String {
        lock.lock()
        defer { lock.unlock() }
        return lines.joined(separator: "\n")
    }

    public func tailLines(_ count: Int) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(lines.suffix(count)).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public func clear() {
        lock.lock()
        lines.removeAll()
        lock.unlock()
    }

    @discardableResult
    public func subscribe(_ handler: @escaping (String) -> Void) -> UUID {
        let id = UUID()
        lock.lock()
        subscribers[id] = handler
        lock.unlock()
        return id
    }

    public func unsubscribe(_ id: UUID) {
        lock.lock()
        subscribers.removeValue(forKey: id)
        lock.unlock()
    }
}
