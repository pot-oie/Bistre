import Darwin
import Foundation

/// A listener can be displayed without granting control over it. Stop requires the
/// original process, launch path, user, start timestamp and exclusive port ownership.
public struct ExternalService: Equatable {
    let pid: pid_t
    let seconds: UInt64
    let micros: UInt64

    public static func identify(_ session: RuntimeSession) -> Self? {
        guard let pid = NetworkDiagnostics.listeningPID(port: session.port), pid > 1 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_uid == getuid(),
              let args = arguments(pid: pid),
              matchesLaunch(args, bin: session.bin, root: session.root) else { return nil }
        return Self(pid: pid, seconds: info.pbi_start_tvsec, micros: info.pbi_start_tvusec)
    }

    static func matchesLaunch(_ args: [String], bin: String, root: String) -> Bool {
        guard let first = args.first else { return false }
        if first != bin {
            let interpreter = (first as NSString).lastPathComponent
            guard interpreter.hasPrefix("python"), args.dropFirst().first == bin else { return false }
        }
        var declared = false
        for (index, argument) in args.enumerated() where argument == "--root" || argument.hasPrefix("--root=") {
            guard !declared else { return false }
            declared = true
            if argument == "--root" {
                guard args.indices.contains(index + 1), args[index + 1] == root else { return false }
            } else if argument != "--root=" + root { return false }
        }
        return true
    }

    private static func arguments(pid: pid_t) -> [String]? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid]
        var length = Int(ARG_MAX)
        var bytes = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 3, &bytes, &length, nil, 0) == 0, length > 4 else { return nil }
        let n = bytes.withUnsafeBytes { Int($0.loadUnaligned(as: Int32.self)) }
        guard (1...4096).contains(n) else { return nil }
        // Skip executable and alignment. Decode only argc entries, never the environment.
        let payload = bytes[4..<length].drop(while: { $0 != 0 }).drop(while: { $0 == 0 })
        return payload.split(separator: 0, maxSplits: n, omittingEmptySubsequences: false).prefix(n)
            .map { String(decoding: $0, as: UTF8.self) }
    }

    public func stop(_ session: RuntimeSession) throws {
        guard Self.identify(session) == self, kill(pid, SIGTERM) == 0 else { throw Self.unverified }
        let deadline = DispatchTime.now() + 5
        while ResourceMetrics.isProcessAlive(pid: pid) && DispatchTime.now() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        guard !ResourceMetrics.isProcessAlive(pid: pid) else { throw Self.unverified }
    }

    public static var unverified: SettingsFailure {
        SettingsFailure(L10n.t("无法确认外部实例身份或停服结果。请从原启动位置停止服务。",
                               "Cannot verify the external service or its shutdown. Stop it from its original launcher."))
    }
}
