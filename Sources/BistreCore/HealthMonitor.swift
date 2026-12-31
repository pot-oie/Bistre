import Foundation
import Darwin

public enum ServiceState: Equatable {
    case idle
    case starting
    case running(pid: Int32, version: String?)
    case externalAttached(version: String?)
    case stopping
    case portConflict(port: Int)
    case crashed(exitCode: Int32)

    public var isHealthy: Bool {
        switch self {
        case .running, .externalAttached:
            return true
        default:
            return false
        }
    }

    public var isActive: Bool {
        switch self {
        case .starting, .running, .externalAttached:
            return true
        default:
            return false
        }
    }

    public var statusDescription: String {
        switch self {
        case .idle:
            return L10n.t("已停止", "Stopped")
        case .starting:
            return L10n.t("正在启动…", "Starting…")
        case .running(let pid, let version):
            if let v = version {
                return L10n.t("运行中 · v\(v) (PID \(pid))", "Running · v\(v) (PID \(pid))")
            }
            return L10n.t("运行中 (PID \(pid))", "Running (PID \(pid))")
        case .externalAttached(let version):
            if let v = version {
                return L10n.t("运行中 · v\(v) (外部进程)", "Running · v\(v) (External)")
            }
            return L10n.t("运行中 (外部进程)", "Running (External)")
        case .stopping:
            return L10n.t("正在停止…", "Stopping…")
        case .portConflict(let port):
            return L10n.t("端口 \(port) 被其他程序占用", "Port \(port) is in use")
        case .crashed(let code):
            return L10n.t("异常退出 (Code \(code))", "Crashed (Code \(code))")
        }
    }
}

public struct HealthProbeResult {
    public let isHealthy: Bool
    public let version: String?

    public init(isHealthy: Bool, version: String?) {
        self.isHealthy = isHealthy
        self.version = version
    }
}

public enum QueueActivityState: Equatable {
    case idle
    case unknown(QueueIssue)
    case busy(inProgress: Int, pending: Int)
    case completedUnread(count: Int)

    public var statusLabel: String? {
        switch self {
        case .idle:
            return nil
        case .unknown(let issue): return issue.label
        case .busy(let inProgress, let pending):
            if pending > 0 {
                return L10n.t("生图进行中 · \(inProgress) 运行 / \(pending) 排队", "Generating · \(inProgress) active / \(pending) queued")
            }
            return L10n.t("生图进行中 · \(inProgress) 运行", "Generating · \(inProgress) active")
        case .completedUnread(let count):
            return L10n.t("已完成 \(count) 项（待查看）", "Completed \(count) (Unread)")
        }
    }
}

public struct QueueBusyStatus: Equatable {
    public let inProgress: Int
    public let pending: Int
    public let completed: Int
    public var isBusy: Bool { inProgress > 0 || pending > 0 }

    public init(inProgress: Int, pending: Int, completed: Int) {
        self.inProgress = inProgress
        self.pending = pending
        self.completed = completed
    }
}

public enum QueueIssue: Equatable {
    case unauthorized, unavailable, invalid
    public var label: String {
        switch self {
        case .unauthorized: return L10n.t("队列未知 · 需要登录或刷新", "Queue unknown · Sign in or refresh")
        case .unavailable: return L10n.t("队列未知 · 暂时无法连接", "Queue unknown · Unreachable")
        case .invalid: return L10n.t("队列未知 · 响应格式异常", "Queue unknown · Invalid response")
        }
    }
}

public enum QueueReading: Equatable {
    case known(QueueBusyStatus)
    case unknown(QueueIssue)

    public var safeToStop: Bool {
        if case .known(let status) = self { return !status.isBusy }
        return false
    }

    public static func completionDelta(from baseline: Int?, to completed: Int) -> Int {
        guard let baseline, baseline >= 0, completed > baseline else { return 0 }
        return completed - baseline
    }
}

private final class LocalRequests: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Main-run-loop scheduling. Network work is asynchronous and stopped cycles cannot publish results.
public final class HealthMonitor {
    private var timer: Timer?
    private var cycle: Task<Void, Never>?
    private var endpoint: RuntimeSession?
    private let session: URLSession
    private var needsVerification = true
    private var retryQueueAfter: Date = .distantPast
    public var onProbeResult: ((HealthProbeResult) -> Void)?
    public var onQueueStatus: ((QueueReading) -> Void)?

    public init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 1.2
        cfg.timeoutIntervalForResource = 1.5
        cfg.urlCache = nil
        cfg.connectionProxyDictionary = [:]
        self.session = URLSession(configuration: cfg, delegate: LocalRequests(), delegateQueue: nil)
    }

    public func start(_ endpoint: RuntimeSession, interval: TimeInterval, verified: Bool = false) {
        stop()
        self.endpoint = endpoint
        needsVerification = !verified
        setInterval(interval)
    }

    public func setInterval(_ interval: TimeInterval) {
        guard endpoint != nil, timer?.timeInterval != interval else { return }
        timer?.invalidate()
        let next = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in self?.poll() }
        next.tolerance = min(1, interval * 0.25)
        timer = next
    }

    public func poll() {
        guard let endpoint, cycle == nil else { return }
        cycle = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { self.cycle = nil } }
            let result = await self.probe(endpoint, verify: self.needsVerification)
            guard !Task.isCancelled else { return }
            self.needsVerification = !result.isHealthy
            self.onProbeResult?(result)
            guard result.isHealthy, !Task.isCancelled else { return }
            let queue: QueueReading
            if Date() < self.retryQueueAfter {
                queue = .unknown(.unauthorized)
            } else {
                queue = await self.readQueue(endpoint)
                guard !Task.isCancelled else { return }
                if queue == .unknown(.unauthorized) { self.retryQueueAfter = Date().addingTimeInterval(60) }
            }
            self.onQueueStatus?(queue)
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        cycle?.cancel()
        cycle = nil
        endpoint = nil
        retryQueueAfter = .distantPast
    }

    private func get(_ url: URL) async -> (Int, Data)? {
        do {
            let (bytes, response) = try await session.bytes(from: url)
            let limit = 128 * 1024
            guard let http = response as? HTTPURLResponse, http.url == url,
                  response.expectedContentLength <= limit else { bytes.task.cancel(); return nil }
            guard http.statusCode == 200 else { bytes.task.cancel(); return (http.statusCode, Data()) }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit else { bytes.task.cancel(); return nil }
                data.append(byte)
            }
            return (http.statusCode, data)
        } catch { return nil }
    }

    public func probe(_ endpoint: RuntimeSession, verify: Bool) async -> HealthProbeResult {
        let failed = HealthProbeResult(isHealthy: false, version: nil)
        guard case let (200, data)? = await get(endpoint.baseURL.appendingPathComponent("api/v1/app/version")),
              let version = Self.parseAppVersion(from: data) else { return failed }
        if verify {
            // A generic HTTP server, SPA fallback or version string alone isn't sufficient.
            if case let (200, auth)? = await get(endpoint.baseURL.appendingPathComponent("api/v1/auth/status")),
               Self.isSetupStatus(auth) {
                return HealthProbeResult(isHealthy: true, version: version)
            }
            guard case .known = await readQueue(endpoint) else { return failed }
        }
        return HealthProbeResult(isHealthy: true, version: version)
    }

    public func readQueue(_ endpoint: RuntimeSession) async -> QueueReading {
        guard let (code, data) = await get(endpoint.baseURL.appendingPathComponent("api/v1/queue/default/status")) else {
            return .unknown(.unavailable)
        }
        if code == 401 || code == 403 { return .unknown(.unauthorized) }
        guard code == 200, let status = Self.parseQueueStatus(from: data) else { return .unknown(.invalid) }
        return .known(status)
    }

    /// Lightweight synchronous TCP connect check to detect whether a port is already bound.
    public static func isPortListening(host: String, port: Int) -> Bool {
        let sock = socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else { return false }
        defer { close(sock) }

        var tv = timeval(tv_sec: 0, tv_usec: 250_000)
        setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        let ipStr = (host == "localhost") ? "127.0.0.1" : host
        guard inet_pton(AF_INET, ipStr, &addr.sin_addr) == 1 else { return false }

        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    public static func parseAppVersion(from data: Data) -> String? {
        struct Version: Decodable { let version: String }
        guard let v = try? JSONDecoder().decode(Version.self, from: data).version,
              v.utf8.count <= 64, v.range(of: #"^[0-9]+\.[0-9]+(?:\.[0-9]+)?[a-zA-Z0-9.+_-]*$"#,
                                          options: .regularExpression) != nil else { return nil }
        return v
    }

    static func isSetupStatus(_ data: Data) -> Bool {
        struct Setup: Decodable { let setup_required: Bool; let multiuser_enabled: Bool }
        return (try? JSONDecoder().decode(Setup.self, from: data)) != nil
    }

    public static func parseQueueStatus(from data: Data) -> QueueBusyStatus? {
        struct Payload: Decodable {
            struct Counts: Decodable { let in_progress: Int; let pending: Int; let completed: Int }
            let queue: Counts
        }
        guard let q = try? JSONDecoder().decode(Payload.self, from: data).queue,
              min(q.in_progress, q.pending, q.completed) >= 0 else { return nil }
        return QueueBusyStatus(inProgress: q.in_progress, pending: q.pending, completed: q.completed)
    }
}
