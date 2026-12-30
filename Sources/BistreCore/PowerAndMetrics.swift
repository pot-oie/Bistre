import Darwin
import Foundation
import IOKit.pwr_mgt

// MARK: - Smart Caffeinate (IOPMAssertion)
public final class PowerAssertionManager {
    private var assertionID: IOPMAssertionID = 0
    public private(set) var isActive: Bool = false

    public init() {}

    public func setActive(_ active: Bool) {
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

    public func release() {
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
public enum MemoryPressureLevel: Equatable {
    case normal
    case warning
    case critical

    public var label: String {
        switch self {
        case .normal:
            return L10n.t("内存压力：正常", "Memory Pressure: Normal")
        case .warning:
            return L10n.t("内存压力：偏高", "Memory Pressure: High")
        case .critical:
            return L10n.t("内存压力：过高 · 建议重启", "Memory Pressure: Critical · Restart")
        }
    }

    public var shortLabel: String {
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

public struct ResourceSnapshot {
    public let backendBytes: UInt64?
    public let peakBackendBytes: UInt64?
    public let systemUsedBytes: UInt64
    public let totalPhysicalBytes: UInt64
    public let swapUsedBytes: UInt64
    public let swapTotalBytes: UInt64
    public let pressure: MemoryPressureLevel
    public let caffeinateActive: Bool

    /// Swap threshold (4 GB) above which Apple Silicon SSD paging noticeably degrades generation speed.
    public static let highSwapThresholdBytes: UInt64 = 4 * 1_073_741_824

    public var isSwapHigh: Bool {
        swapUsedBytes >= Self.highSwapThresholdBytes
    }

    /// True only when Swap is high AND system memory pressure is actively elevated,
    /// avoiding false alarms from stale historical Swap pages left over after idle recovery.
    public var isSwapActivelyPressured: Bool {
        isSwapHigh && pressure != .normal
    }

    public init(
        backendBytes: UInt64?,
        peakBackendBytes: UInt64?,
        systemUsedBytes: UInt64,
        totalPhysicalBytes: UInt64,
        swapUsedBytes: UInt64 = 0,
        swapTotalBytes: UInt64 = 0,
        pressure: MemoryPressureLevel,
        caffeinateActive: Bool
    ) {
        self.backendBytes = backendBytes
        self.peakBackendBytes = peakBackendBytes
        self.systemUsedBytes = systemUsedBytes
        self.totalPhysicalBytes = totalPhysicalBytes
        self.swapUsedBytes = swapUsedBytes
        self.swapTotalBytes = swapTotalBytes
        self.pressure = pressure
        self.caffeinateActive = caffeinateActive
    }

    public var consoleSummary: String? {
        var parts: [String] = []
        if let bytes = backendBytes {
            var memStr = L10n.t("后端 \(ResourceMetrics.formatBytes(bytes))", "Backend \(ResourceMetrics.formatBytes(bytes))")
            if let peak = peakBackendBytes, peak > bytes + 128 * 1_048_576 {
                memStr += L10n.t(" (峰值 \(ResourceMetrics.formatBytes(peak)))", " (Peak \(ResourceMetrics.formatBytes(peak)))")
            }
            parts.append(memStr)
        }
        if isSwapActivelyPressured {
            parts.append("Swap \(ResourceMetrics.formatBytes(swapUsedBytes))")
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

public final class ResourceMetricsTracker {
    private var trackedPID: Int32?
    private var peakBytes: UInt64 = 0
    private var cachedExternalPID: Int32?
    private var lastExternalLookup: Date = .distantPast

    public init() {}

    public func reset() {
        trackedPID = nil
        peakBytes = 0
        cachedExternalPID = nil
    }

    public func sample(managedPID: Int32?, isExternalHealthy: Bool, port: Int, caffeinateActive: Bool) -> ResourceSnapshot {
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
        let swap = ResourceMetrics.systemSwapUsageBytes()
        let pressure = ResourceMetrics.systemMemoryPressure()

        return ResourceSnapshot(
            backendBytes: backendBytes,
            peakBackendBytes: peakBytes > 0 ? peakBytes : nil,
            systemUsedBytes: systemUsed,
            totalPhysicalBytes: total,
            swapUsedBytes: swap.used,
            swapTotalBytes: swap.total,
            pressure: pressure,
            caffeinateActive: caffeinateActive
        )
    }
}

public enum ResourceMetrics {
    public static func isProcessAlive(pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    /// Reads physical memory footprint (`ri_phys_footprint`, matching Activity Monitor & including
    /// Apple Silicon Metal/MPS GPU allocations), falling back to resident size (RSS).
    public static func processFootprintBytes(pid: Int32) -> UInt64? {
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
    public static func processTreeFootprintBytes(rootPID: Int32) -> UInt64? {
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

    /// Walks only the descendant tree of `rootPID` via `proc_listchildpids`
    /// instead of scanning all system PIDs (~5 syscalls vs ~800).
    private static func childProcessIDs(of rootPID: Int32) -> [Int32] {
        var result: [Int32] = []
        var queue: [Int32] = [rootPID]
        var visited: Set<Int32> = [rootPID]
        var buffer = [Int32](repeating: 0, count: 64)

        while !queue.isEmpty {
            let current = queue.removeFirst()
            let estimatedBytes = proc_listchildpids(current, nil, 0)
            guard estimatedBytes > 0 else { continue }

            let neededCount = Int(estimatedBytes) / MemoryLayout<Int32>.size + 8
            if buffer.count < neededCount {
                buffer = [Int32](repeating: 0, count: neededCount)
            }
            let actualBytes = proc_listchildpids(
                current,
                &buffer,
                Int32(buffer.count * MemoryLayout<Int32>.size)
            )
            guard actualBytes > 0 else { continue }
            let actualCount = Int(actualBytes) / MemoryLayout<Int32>.size
            for i in 0..<actualCount {
                let child = buffer[i]
                if child > 0, visited.insert(child).inserted {
                    result.append(child)
                    queue.append(child)
                }
            }
        }
        return result
    }

    /// Computes macOS system "Memory Used" (App + Wired + Compressed) via Mach host_statistics64.
    public static func systemUsedMemoryBytes(totalPhysical: UInt64) -> UInt64 {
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

    /// Reads macOS Swap usage via `sysctlbyname("vm.swapusage")` (microsecond kernel query).
    public static func systemSwapUsageBytes() -> (used: UInt64, total: UInt64) {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        let res = sysctlbyname("vm.swapusage", &usage, &size, nil, 0)
        guard res == 0 else { return (0, 0) }
        return (usage.xsu_used, usage.xsu_total)
    }

    public static func systemMemoryPressure() -> MemoryPressureLevel {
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

    public static func formatBytes(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        if gb >= 1.0 {
            return String(format: "%.1f GB", gb)
        }
        let mb = Double(bytes) / 1_048_576.0
        return String(format: "%.0f MB", mb)
    }

    public static func formatGBCompact(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        if gb.truncatingRemainder(dividingBy: 1.0) < 0.05 {
            return String(format: "%.0f GB", gb)
        }
        return String(format: "%.1f GB", gb)
    }
}
