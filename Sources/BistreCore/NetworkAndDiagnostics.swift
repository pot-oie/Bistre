import CFNetwork
import Darwin
import Foundation

// MARK: - Recent Output Image Discovery (Filesystem Only)
public enum OutputFinder {
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp"]

    public static func latestOutputImageURL(in outputsDir: String) -> URL? {
        let fm = FileManager.default
        let imagesSubdir = (outputsDir as NSString).appendingPathComponent("images")
        let searchRoot = fm.fileExists(atPath: imagesSubdir) ? imagesSubdir : outputsDir
        let rootURL = URL(fileURLWithPath: searchRoot, isDirectory: true)

        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        var newestURL: URL?
        var newestDate = Date.distantPast

        for case let fileURL as URL in enumerator {
            if fileURL.lastPathComponent.lowercased() == "thumbnails" {
                enumerator.skipDescendants()
                continue
            }
            let ext = fileURL.pathExtension.lowercased()
            guard imageExtensions.contains(ext) else { continue }
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                  values.isRegularFile == true,
                  let modDate = values.contentModificationDate else { continue }
            if modDate > newestDate {
                newestDate = modDate
                newestURL = fileURL
            }
        }
        return newestURL
    }
}

// MARK: - Network & Port Conflict Diagnostics
public enum NetworkDiagnostics {
    /// Returns the Mac's primary IPv4 LAN address (preferring en0 Wi-Fi/Ethernet).
    public static func localLANIPAddress() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var preferredIP: String?
        var fallbackIP: String?

        var ptr = firstAddr
        while true {
            let interface = ptr.pointee
            let flags = Int32(interface.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if isUp && !isLoopback, let sa = interface.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let res = getnameinfo(
                    sa,
                    socklen_t(sa.pointee.sa_len),
                    &hostname,
                    socklen_t(hostname.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if res == 0 {
                    let ip = String(cString: hostname)
                    if !ip.hasPrefix("169.254.") && !ip.hasPrefix("127.") {
                        if name == "en0" {
                            preferredIP = ip
                            break
                        } else if name.hasPrefix("en"), fallbackIP == nil {
                            fallbackIP = ip
                        }
                    }
                }
            }

            guard let next = interface.ifa_next else { break }
            ptr = next
        }

        return preferredIP ?? fallbackIP
    }

    /// Returns the PID of the process listening on a given TCP port via `lsof`.
    public static func listeningPID(port: Int) -> Int32? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        task.arguments = ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-F", "p"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
        } catch {
            return nil
        }
        task.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8) else { return nil }
        return parseListeningPID(fromLsofOutput: output)
    }

    /// Identifies the process listening on a given TCP port via `lsof` (e.g. "python3 (PID 12345)").
    public static func describePortOccupant(port: Int) -> String? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        task.arguments = ["-nP", "-iTCP:\(port)", "-sTCP:LISTEN", "-F", "pc"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()

        do {
            try task.run()
        } catch {
            return nil
        }
        task.waitUntilExit()

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8), !output.isEmpty else { return nil }
        return parsePortOccupant(fromLsofOutput: output)
    }

    /// Reads the current macOS system HTTP/HTTPS/SOCKS proxy setting (e.g. `http://127.0.0.1:7890`).
    public static func detectSystemHTTPProxy() -> String? {
        guard let unmanaged = CFNetworkCopySystemProxySettings(),
              let dict = unmanaged.takeRetainedValue() as? [AnyHashable: Any] else {
            return nil
        }
        return parseSystemProxySettings(dict)
    }

    /// Pure parser for a CFNetwork system proxy dictionary.
    public static func parseSystemProxySettings(_ dict: [AnyHashable: Any]) -> String? {
        func intValue(_ key: String) -> Int? {
            if let num = dict[key] as? NSNumber { return num.intValue }
            if let str = dict[key] as? String { return Int(str) }
            return nil
        }
        func strValue(_ key: String) -> String? {
            let raw = (dict[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (raw?.isEmpty == false) ? raw : nil
        }

        if intValue(kCFNetworkProxiesHTTPEnable as String) == 1,
           let host = strValue(kCFNetworkProxiesHTTPProxy as String),
           let port = intValue(kCFNetworkProxiesHTTPPort as String), port > 0 {
            return "http://\(host):\(port)"
        }
        if intValue(kCFNetworkProxiesHTTPSEnable as String) == 1,
           let host = strValue(kCFNetworkProxiesHTTPSProxy as String),
           let port = intValue(kCFNetworkProxiesHTTPSPort as String), port > 0 {
            return "http://\(host):\(port)"
        }
        if intValue(kCFNetworkProxiesSOCKSEnable as String) == 1,
           let host = strValue(kCFNetworkProxiesSOCKSProxy as String),
           let port = intValue(kCFNetworkProxiesSOCKSPort as String), port > 0 {
            return "socks5://\(host):\(port)"
        }
        return nil
    }

    // MARK: - Pure Parsers
    public static func parseListeningPID(fromLsofOutput output: String) -> Int32? {
        for line in output.components(separatedBy: .newlines) where line.hasPrefix("p") {
            if let pid = Int32(line.dropFirst()) {
                return pid
            }
        }
        return nil
    }

    public static func parsePortOccupant(fromLsofOutput output: String) -> String? {
        var pid: String?
        var command: String?
        for line in output.components(separatedBy: .newlines) {
            if line.hasPrefix("p"), pid == nil {
                let raw = String(line.dropFirst())
                if !raw.isEmpty { pid = raw }
            } else if line.hasPrefix("c"), command == nil {
                let raw = String(line.dropFirst())
                if !raw.isEmpty { command = raw }
            }
            if pid != nil && command != nil { break }
        }

        switch (command, pid) {
        case let (c?, p?):
            return "\(c) (PID \(p))"
        case let (_, p?):
            return "PID \(p)"
        default:
            return nil
        }
    }
}

// MARK: - Diagnostics Bundle Builder
public enum DiagnosticsReportBuilder {
    public static func build(
        serviceState: ServiceState,
        managedPID: Int32?,
        caffeinateActive: Bool,
        logBuffer: LogRingBuffer
    ) -> String {
        let cfg = ConfigStore.shared
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        let buildNumber = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let totalRAM = ResourceMetrics.formatBytes(ProcessInfo.processInfo.physicalMemory)
        let backendFootprint = managedPID.flatMap { ResourceMetrics.processTreeFootprintBytes(rootPID: $0) }
            .map { ResourceMetrics.formatBytes($0) } ?? "N/A"
        let pressure = ResourceMetrics.systemMemoryPressure().label
        let lanIP = NetworkDiagnostics.localLANIPAddress() ?? "N/A"
        let recentLogs = logBuffer.tailLines(80).joined(separator: "\n")

        return """
        === Bistre Diagnostics Report ===
        Generated: \(ISO8601DateFormatter().string(from: Date()))
        Bistre Version: \(appVersion) (\(buildNumber))
        macOS: \(osVersion)
        Physical RAM: \(totalRAM) (\(pressure))
        Service State: \(serviceState.statusDescription)
        Backend Memory (CPU+MPS): \(backendFootprint)
        Prevent Sleep Active: \(caffeinateActive)
        InvokeAI Root: \(cfg.invokeRoot)
        Local URL: \(cfg.baseURLString)
        LAN Access: \(cfg.allowLANAccess ? "Enabled (http://\(lanIP):\(cfg.port))" : "Disabled")
        PyPI Mirror: \(cfg.effectivePyPIIndexURL ?? "Official (pypi.org)")
        HF Endpoint: \(cfg.effectiveHFEndpoint ?? "Official (huggingface.co)")
        Download Proxy: \(cfg.effectiveDownloadProxy.map { ConfigStore.redactedProxyURL($0) } ?? "(none)")
        Extra CLI Args: \(cfg.extraLaunchArgs.isEmpty ? "(none)" : cfg.extraLaunchArgs)

        --- Recent Logs (Last 80 Lines) ---
        \(recentLogs.isEmpty ? "(no logs captured)" : recentLogs)
        """
    }
}
