import Darwin
import Foundation

/// One nonblocking reader per subprocess. Serialize decoder state and the final drain
/// so an exit notification cannot race or discard the last unterminated diagnostic.
final class LogPipe {
    private let queue = DispatchQueue(label: "dev.bistre.logpipe", qos: .utility)
    private let source: DispatchSourceRead
    private let buffer: LogRingBuffer
    private let stream = LogStream()
    private var bytes = [UInt8](repeating: 0, count: 32 * 1024)
    private var finished = false

    init(_ pipe: Pipe, buffer: LogRingBuffer) throws {
        let input = pipe.fileHandleForReading
        let fd = input.fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        self.buffer = buffer
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.drain(final: false) }
        source.setCancelHandler { try? input.close() }
        source.resume()
    }

    deinit { source.cancel() }

    /// Called only from worker queues after the producer exits.
    func finish() { queue.sync { drain(final: true) } }

    private func drain(final: Bool) {
        guard !finished else { return }
        // Bound work per event even if another descendant still owns a writer.
        for _ in 0..<16 {
            let n = read(Int32(source.handle), &bytes, bytes.count)
            if n > 0 {
                let text = stream.consume(Data(bytes.prefix(n)))
                if !text.isEmpty { buffer.append(text) }
                continue
            }
            if n == -1 && errno == EINTR { continue }
            if !final && n == -1 && errno == EAGAIN { return }
            closeStream()
            return
        }
        if final { closeStream() }
    }

    private func closeStream() {
        finished = true
        let tail = stream.consume(Data(), end: true)
        if !tail.isEmpty { buffer.append(tail) }
        source.cancel()
    }
}
