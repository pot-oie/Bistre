import Foundation
import Darwin

enum ServiceState: Equatable {
    case idle
    case starting
    case running(pid: Int32, version: String?)
    case externalAttached(version: String?)
    case stopping
    case portConflict(port: Int)
    case crashed(exitCode: Int32)

    var isHealthy: Bool {
        switch self {
        case .running, .externalAttached:
            return true
        default:
            return false
        }
    }

    var isActive: Bool {
        switch self {
        case .starting, .running, .externalAttached:
            return true
        default:
            return false
        }
    }

    var statusDescription: String {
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

struct HealthProbeResult {
    let isHealthy: Bool
    let version: String?
}

enum QueueActivityState: Equatable {
    case idle
    case busy(inProgress: Int, pending: Int)
    case completedUnread(count: Int)

    var statusLabel: String? {
        switch self {
        case .idle:
            return nil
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

struct QueueBusyStatus {
    let inProgress: Int
    let pending: Int
    let completed: Int
    var isBusy: Bool { inProgress > 0 || pending > 0 }
}

final class HealthMonitor {
    private var timer: Timer?
    private let session: URLSession
    var onProbeResult: ((HealthProbeResult) -> Void)?
    var onQueueStatus: ((QueueBusyStatus) -> Void)?

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 1.2
        cfg.timeoutIntervalForResource = 1.5
        self.session = URLSession(configuration: cfg)
    }

    func start(interval: TimeInterval = 1.8) {
        stop()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.probeOnce { result in
                DispatchQueue.main.async {
                    self?.onProbeResult?(result)
                }
                if result.isHealthy {
                    self?.probeQueueAsync { status in
                        guard let status = status else { return }
                        DispatchQueue.main.async {
                            self?.onQueueStatus?(status)
                        }
                    }
                }
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Two-tier health check: tries /api/v1/app/version first; if 404 (future API path change),
    /// gracefully falls back to probing the root endpoint `/`.
    func probeOnce(completion: @escaping (HealthProbeResult) -> Void) {
        let versionURL = ConfigStore.shared.healthURL
        var request = URLRequest(url: versionURL)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        session.dataTask(with: request) { [weak self] data, response, error in
            if let http = response as? HTTPURLResponse, error == nil {
                if (200..<300).contains(http.statusCode) {
                    var version: String?
                    if let data = data,
                       let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let v = json["version"] as? String {
                        version = v
                    }
                    completion(HealthProbeResult(isHealthy: true, version: version))
                    return
                }
                if http.statusCode == 404 {
                    self?.probeRootFallback(completion: completion)
                    return
                }
            }
            completion(HealthProbeResult(isHealthy: false, version: nil))
        }.resume()
    }

    private func probeRootFallback(completion: @escaping (HealthProbeResult) -> Void) {
        var req = URLRequest(url: ConfigStore.shared.baseURL)
        req.httpMethod = "HEAD"
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        session.dataTask(with: req) { _, response, error in
            if error == nil, let http = response as? HTTPURLResponse, http.statusCode < 500 {
                completion(HealthProbeResult(isHealthy: true, version: nil))
            } else {
                completion(HealthProbeResult(isHealthy: false, version: nil))
            }
        }.resume()
    }

    /// Lightweight synchronous TCP connect check to detect whether a port is already bound.
    func isPortListening(host: String, port: Int) -> Bool {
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

    func probeQueueAsync(completion: @escaping (QueueBusyStatus?) -> Void) {
        var req = URLRequest(url: ConfigStore.shared.queueStatusURL)
        req.httpMethod = "GET"
        req.timeoutInterval = 1.0
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        session.dataTask(with: req) { data, response, error in
            guard error == nil,
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let queue = json["queue"] as? [String: Any] else {
                completion(nil)
                return
            }
            let inProgress = queue["in_progress"] as? Int ?? 0
            let pending = queue["pending"] as? Int ?? 0
            let completed = queue["completed"] as? Int ?? 0
            completion(QueueBusyStatus(inProgress: inProgress, pending: pending, completed: completed))
        }.resume()
    }

    /// Queries InvokeAI queue status synchronously (bounded to 1s) to protect active generation jobs on quit.
    /// Gracefully returns nil if endpoint is unavailable or changed in a future InvokeAI release.
    func fetchQueueBusyStatusSync(timeout: TimeInterval = 1.0) -> QueueBusyStatus? {
        let semaphore = DispatchSemaphore(value: 0)
        var status: QueueBusyStatus?
        probeQueueAsync { result in
            status = result
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + timeout)
        return status
    }
}
