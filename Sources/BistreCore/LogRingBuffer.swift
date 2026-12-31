import Foundation

public final class LogRingBuffer {
    private let lock = NSLock()
    private var history: LogHistory
    private var pending = Data()
    private var droppedBytes = 0
    private var scheduled = false
    private var writesToFile: Bool
    private let pendingLimit = 512 * 1024
    private let maxLogFileBytes: UInt64

    private var fileHandle: FileHandle?
    private var currentFileBytes: UInt64 = 0
    private let fileQueue = DispatchQueue(label: "dev.bistre.invoke.logwriter", qos: .utility)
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
        self.writesToFile = logFilePath != nil
        self.history = LogHistory(capacity: maxLines)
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
        lock.lock()
        writesToFile = true
        lock.unlock()
        fileQueue.async { [weak self] in
            guard let self, self.logFilePath != newPath else { return }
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
                return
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
        do { try fm.moveItem(atPath: path, toPath: backupPath) } catch { return }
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
        var chunk = Self.stripANSI(rawChunk)
        if chunk.utf8.contains(13) {
            chunk = chunk.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        }
        guard !chunk.isEmpty else { return }

        lock.lock()
        history.append(chunk)
        guard writesToFile || !subscribers.isEmpty else { lock.unlock(); return }
        let size = chunk.utf8.count
        if pending.count + size > pendingLimit {
            droppedBytes += pending.count
            pending.removeAll(keepingCapacity: true)
        }
        if size <= pendingLimit { pending.append(contentsOf: chunk.utf8) }
        else { droppedBytes += size }
        let enqueue = !scheduled
        scheduled = true
        lock.unlock()
        if enqueue {
            fileQueue.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.flushBatch() }
        }
    }

    /// One bounded batch in flight and at most one waiting, even when disk I/O stalls.
    private func flushBatch() {
        lock.lock()
        var data = pending
        pending = Data()
        let lost = droppedBytes
        droppedBytes = 0
        scheduled = false
        let callbacks = Array(subscribers.values)
        if lost > 0 { history.append("[Bistre] Log backlog dropped \(lost) bytes\n") }
        lock.unlock()

        guard !data.isEmpty || lost > 0 else { return }
        if lost > 0 { data.insert(contentsOf: "[Bistre] Log backlog dropped \(lost) bytes\n".utf8, at: 0) }
        let text = String(decoding: data, as: UTF8.self)
        for callback in callbacks { callback(text) }
        guard let path = logFilePath else { return }
        if fileHandle == nil { openLogFileLocked() }
        guard fileHandle != nil else { return }
        if currentFileBytes + UInt64(data.count) > maxLogFileBytes { rotateFileLocked(at: path) }
        guard let handle = fileHandle else { return }
        do {
            try handle.write(contentsOf: data)
            currentFileBytes += UInt64(data.count)
        } catch {
            try? handle.close()
            fileHandle = nil
        }
    }

    /// Flush the last shutdown lines without waiting on disk from the main thread.
    public func finishWriting(completion: @escaping () -> Void) {
        fileQueue.async {
            self.flushBatch()
            try? self.fileHandle?.close()
            self.fileHandle = nil
            DispatchQueue.main.async { completion() }
        }
    }

    public func appendSystem(_ message: String) {
        Self.timestampLock.lock()
        let ts = Self.timestampFormatter.string(from: Date())
        Self.timestampLock.unlock()
        append("[\(ts)] [Bistre] \(message)\n")
    }

    public func snapshot() -> String { read(after: nil).text }

    public func read(after cursor: UInt64?) -> (text: String, cursor: UInt64, reset: Bool) {
        lock.lock()
        let slice = history.read(after: cursor)
        lock.unlock()
        return (slice.lines.joined(separator: "\n"), slice.cursor, slice.reset)
    }

    public func tailLines(_ count: Int) -> [String] {
        lock.lock()
        let tail = history.tail(count)
        lock.unlock()
        return tail.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public func clear() {
        lock.lock()
        history.clear()
        lock.unlock()
    }

    /// Delivered on the serial utility queue. UI consumers must coalesce before dispatch.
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
