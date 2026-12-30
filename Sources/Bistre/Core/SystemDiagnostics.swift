import Cocoa
import Darwin
import Foundation
import IOKit.pwr_mgt

// MARK: - Smart Caffeinate (IOPMAssertion)
final class PowerAssertionManager {
    private var assertionID: IOPMAssertionID = 0
    private(set) var isActive: Bool = false

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        if active {
            var id: IOPMAssertionID = 0
            let reason = "Bistre: InvokeAI generation queue is active" as CFString
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason,
                &id
            )
            if result == kIOReturnSuccess {
                assertionID = id
                isActive = true
            }
        } else {
            release()
        }
    }

    func release() {
        guard isActive else { return }
        IOPMAssertionRelease(assertionID)
        assertionID = 0
        isActive = false
    }

    deinit {
        release()
    }
}

// MARK: - Process Memory Footprint (CPU + MPS) & Apple Silicon Memory Pressure
enum MemoryPressureLevel {
    case normal
    case warning
    case critical

    var label: String {
        switch self {
        case .normal:
            return L10n.t("内存压力：正常", "Memory Pressure: Normal")
        case .warning:
            return L10n.t("内存压力：偏高", "Memory Pressure: High")
        case .critical:
            return L10n.t("内存压力：过高 · 建议重启", "Memory Pressure: Critical · Restart")
        }
    }

    var shortLabel: String {
        switch self {
        case .normal:
            return L10n.t("压力正常", "Normal")
        case .warning:
            return L10n.t("压力偏高", "High")
        case .critical:
            return L10n.t("压力过高", "Critical")
        }
    }
}

struct ResourceSnapshot {
    let backendBytes: UInt64?
    let peakBackendBytes: UInt64?
    let systemUsedBytes: UInt64
    let totalPhysicalBytes: UInt64
    let pressure: MemoryPressureLevel
    let caffeinateActive: Bool

    var consoleSummary: String? {
        var parts: [String] = []
        if let bytes = backendBytes {
            var memStr = L10n.t("后端 \(ResourceMetrics.formatBytes(bytes))", "Backend \(ResourceMetrics.formatBytes(bytes))")
            if let peak = peakBackendBytes, peak > bytes + 128 * 1_048_576 {
                memStr += L10n.t(" (峰值 \(ResourceMetrics.formatBytes(peak)))", " (Peak \(ResourceMetrics.formatBytes(peak)))")
            }
            parts.append(memStr)
        }
        if !parts.isEmpty || pressure != .normal {
            parts.append(pressure.shortLabel)
        }
        if caffeinateActive {
            parts.append(L10n.t("防休眠中", "Awake"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

final class ResourceMetricsTracker {
    private var trackedPID: Int32?
    private var peakBytes: UInt64 = 0
    private var cachedExternalPID: Int32?
    private var lastExternalLookup: Date = .distantPast

    func reset() {
        trackedPID = nil
        peakBytes = 0
        cachedExternalPID = nil
    }

    func sample(managedPID: Int32?, isExternalHealthy: Bool, port: Int, caffeinateActive: Bool) -> ResourceSnapshot {
        let rootPID: Int32?
        if let managed = managedPID, managed > 0 {
            rootPID = managed
            cachedExternalPID = nil
        } else if isExternalHealthy {
            if let cached = cachedExternalPID, ResourceMetrics.isProcessAlive(pid: cached) {
                rootPID = cached
            } else if Date().timeIntervalSince(lastExternalLookup) > 5.0 {
                lastExternalLookup = Date()
                cachedExternalPID = NetworkDiagnostics.listeningPID(port: port)
                rootPID = cachedExternalPID
            } else {
                rootPID = cachedExternalPID
            }
        } else {
            rootPID = nil
            cachedExternalPID = nil
        }

        if rootPID != trackedPID {
            trackedPID = rootPID
            peakBytes = 0
        }

        let backendBytes = rootPID.flatMap { ResourceMetrics.processTreeFootprintBytes(rootPID: $0) }
        if let b = backendBytes, b > peakBytes {
            peakBytes = b
        }

        let total = ProcessInfo.processInfo.physicalMemory
        let systemUsed = ResourceMetrics.systemUsedMemoryBytes(totalPhysical: total)
        let pressure = ResourceMetrics.systemMemoryPressure()

        return ResourceSnapshot(
            backendBytes: backendBytes,
            peakBackendBytes: peakBytes > 0 ? peakBytes : nil,
            systemUsedBytes: systemUsed,
            totalPhysicalBytes: total,
            pressure: pressure,
            caffeinateActive: caffeinateActive
        )
    }
}

enum ResourceMetrics {
    static func isProcessAlive(pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    /// Reads physical memory footprint (`ri_phys_footprint`, matching Activity Monitor & including
    /// Apple Silicon Metal/MPS GPU allocations), falling back to resident size (RSS).
    static func processFootprintBytes(pid: Int32) -> UInt64? {
        guard pid > 0 else { return nil }
        var usage = rusage_info_v4()
        let rusageResult = withUnsafeMutablePointer(to: &usage) { ptr -> Int32 in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
            }
        }
        if rusageResult == 0 && usage.ri_phys_footprint > 0 {
            return usage.ri_phys_footprint
        }

        var info = proc_taskinfo()
        let expectedSize = Int32(MemoryLayout<proc_taskinfo>.size)
        let actualSize = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, expectedSize)
        guard actualSize == expectedSize else { return nil }
        return info.pti_resident_size
    }

    /// Sums memory footprint across the root process and any direct/indirect child workers.
    static func processTreeFootprintBytes(rootPID: Int32) -> UInt64? {
        guard let rootBytes = processFootprintBytes(pid: rootPID) else { return nil }
        let childPIDs = childProcessIDs(of: rootPID)
        var total = rootBytes
        for pid in childPIDs {
            if let b = processFootprintBytes(pid: pid) {
                total += b
            }
        }
        return total
    }

    private static func childProcessIDs(of rootPID: Int32) -> [Int32] {
        let bufferSize = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard bufferSize > 0 else { return [] }
        let count = Int(bufferSize) / MemoryLayout<Int32>.size
        var pids = [Int32](repeating: 0, count: count)
        let actualBytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, bufferSize)
        guard actualBytes > 0 else { return [] }
        let actualCount = Int(actualBytes) / MemoryLayout<Int32>.size

        var childrenByParent: [Int32: [Int32]] = [:]
        var bsdInfo = proc_bsdinfo()
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)

        for i in 0..<actualCount {
            let pid = pids[i]
            guard pid > 0 && pid != rootPID else { continue }
            if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, bsdSize) == bsdSize {
                let ppid = Int32(bsdInfo.pbi_ppid)
                childrenByParent[ppid, default: []].append(pid)
            }
        }

        var result: [Int32] = []
        var queue: [Int32] = [rootPID]
        var visited: Set<Int32> = [rootPID]
        while !queue.isEmpty {
            let current = queue.removeFirst()
            for child in childrenByParent[current] ?? [] {
                if visited.insert(child).inserted {
                    result.append(child)
                    queue.append(child)
                }
            }
        }
        return result
    }

    /// Computes macOS system "Memory Used" (App + Wired + Compressed) via Mach host_statistics64.
    static func systemUsedMemoryBytes(totalPhysical: UInt64) -> UInt64 {
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        let pageSize = UInt64(vm_kernel_page_size)
        let internalPages = UInt64(vmStats.internal_page_count)
        let purgeablePages = UInt64(vmStats.purgeable_count)
        let appPages = internalPages > purgeablePages ? (internalPages - purgeablePages) : 0
        let wiredPages = UInt64(vmStats.wire_count)
        let compressedPages = UInt64(vmStats.compressor_page_count)
        let used = (appPages + wiredPages + compressedPages) * pageSize
        return min(used, totalPhysical)
    }

    static func systemMemoryPressure() -> MemoryPressureLevel {
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        let res = sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
        guard res == 0 else { return .normal }
        switch level {
        case 4:
            return .critical
        case 2:
            return .warning
        default:
            return .normal
        }
    }

    static func formatBytes(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        if gb >= 1.0 {
            return String(format: "%.1f GB", gb)
        }
        let mb = Double(bytes) / 1_048_576.0
        return String(format: "%.0f MB", mb)
    }

    static func formatGBCompact(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        if gb.truncatingRemainder(dividingBy: 1.0) < 0.05 {
            return String(format: "%.0f GB", gb)
        }
        return String(format: "%.1f GB", gb)
    }
}

// MARK: - Recent Output Image Discovery & Clipboard
enum OutputFinder {
    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp"]

    static func latestOutputImageURL(in outputsDir: String) -> URL? {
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

    @discardableResult
    static func copyImageToPasteboard(_ url: URL) -> Bool {
        guard let image = NSImage(contentsOf: url) else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        let wroteImage = pb.writeObjects([image])
        if let rawData = try? Data(contentsOf: url), url.pathExtension.lowercased() == "png" {
            pb.setData(rawData, forType: .png)
        }
        return wroteImage
    }
}

// MARK: - Network & Port Conflict Diagnostics
enum NetworkDiagnostics {
    /// Returns the Mac's primary IPv4 LAN address (preferring en0 Wi-Fi/Ethernet).
    static func localLANIPAddress() -> String? {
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
    static func listeningPID(port: Int) -> Int32? {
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
        for line in output.components(separatedBy: .newlines) where line.hasPrefix("p") {
            if let pid = Int32(line.dropFirst()) {
                return pid
            }
        }
        return nil
    }

    /// Identifies the process listening on a given TCP port via `lsof` (e.g. "python3 (PID 12345)").
    static func describePortOccupant(port: Int) -> String? {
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

        var pid: String?
        var command: String?
        for line in output.components(separatedBy: .newlines) {
            if line.hasPrefix("p"), pid == nil {
                pid = String(line.dropFirst())
            } else if line.hasPrefix("c"), command == nil {
                command = String(line.dropFirst())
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
enum DiagnosticsReportBuilder {
    static func build(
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
        Extra CLI Args: \(cfg.extraLaunchArgs.isEmpty ? "(none)" : cfg.extraLaunchArgs)

        --- Recent Logs (Last 80 Lines) ---
        \(recentLogs.isEmpty ? "(no logs captured)" : recentLogs)
        """
    }
}

// MARK: - Lightweight GitHub Releases Update Checker
enum UpdateChecker {
    private static let latestReleaseAPI = URL(string: "https://api.github.com/repos/pot-oie/bistre/releases/latest")!
    private static let releasesPageURL = URL(string: "https://github.com/pot-oie/bistre/releases")!

    static func checkForUpdatesInteractive() {
        var req = URLRequest(url: latestReleaseAPI)
        req.timeoutInterval = 8.0
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Bistre-macOS", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { data, response, error in
            DispatchQueue.main.async {
                guard error == nil,
                      let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode),
                      let data = data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tagName = json["tag_name"] as? String else {
                    let alert = NSAlert()
                    alert.messageText = L10n.t("检查更新失败", "Update Check Failed")
                    alert.informativeText = L10n.t(
                        "暂时无法连接到 GitHub Releases，请稍后再试或手动访问发布页面。",
                        "Could not reach GitHub Releases right now. Please try again later."
                    )
                    alert.addButton(withTitle: L10n.t("打开 Releases 页面", "Open Releases Page"))
                    alert.addButton(withTitle: L10n.t("取消", "Cancel"))
                    if alert.runModal() == .alertFirstButtonReturn {
                        NSWorkspace.shared.open(releasesPageURL)
                    }
                    return
                }

                let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
                let latest = tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                let htmlURL = (json["html_url"] as? String).flatMap(URL.init(string:)) ?? releasesPageURL

                if isVersion(latest, newerThan: current) {
                    let alert = NSAlert()
                    alert.messageText = L10n.t("发现新版本 Bistre v\(latest)", "Bistre v\(latest) Available")
                    alert.informativeText = L10n.t(
                        "当前版本为 v\(current)，最新版本 v\(latest) 已发布。",
                        "You are currently running v\(current). Version v\(latest) is now available."
                    )
                    alert.addButton(withTitle: L10n.t("前往下载", "Download Release"))
                    alert.addButton(withTitle: L10n.t("稍后再说", "Later"))
                    if alert.runModal() == .alertFirstButtonReturn {
                        NSWorkspace.shared.open(htmlURL)
                    }
                } else {
                    let alert = NSAlert()
                    alert.messageText = L10n.t("已是最新版本", "You're Up to Date")
                    alert.informativeText = L10n.t(
                        "当前 Bistre v\(current) 已是最新版本。",
                        "Bistre v\(current) is currently the newest version available."
                    )
                    alert.addButton(withTitle: L10n.t("好的", "OK"))
                    alert.runModal()
                }
            }
        }.resume()
    }

    private static func isVersion(_ lhs: String, newerThan rhs: String) -> Bool {
        let a = lhs.split(separator: ".").compactMap { Int($0) }
        let b = rhs.split(separator: ".").compactMap { Int($0) }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }
}
