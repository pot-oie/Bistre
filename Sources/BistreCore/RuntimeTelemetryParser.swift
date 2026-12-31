import Foundation

public struct ResidentModelInfo: Equatable {
    public let key: String
    public let displayName: String
    public let sizeMB: Double
    public let vramMB: Double

    public init(key: String, displayName: String, sizeMB: Double, vramMB: Double) {
        self.key = key
        self.displayName = displayName
        self.sizeMB = sizeMB
        self.vramMB = vramMB
    }

    public var formattedSize: String { Self.format(sizeMB) }
    public var formattedDeviceSize: String { Self.format(vramMB) }
    private static func format(_ sizeMB: Double) -> String {
        if sizeMB >= 1024.0 {
            return String(format: "%.1f GB", sizeMB / 1024.0)
        }
        return String(format: "%.0f MB", sizeMB)
    }
}

public struct StepProgressSnapshot: Equatable {
    public let currentStep: Int
    public let totalSteps: Int
    /// Seconds per iteration (e.g., 3.2 means 3.2s/it; 0.5 means 2.0it/s).
    public let secondsPerIteration: Double?
    public let etaText: String?

    public init(currentStep: Int, totalSteps: Int, secondsPerIteration: Double?, etaText: String?) {
        self.currentStep = currentStep
        self.totalSteps = totalSteps
        self.secondsPerIteration = secondsPerIteration
        self.etaText = etaText
    }

    public var compactBadge: String {
        var base = "\(currentStep)/\(totalSteps)"
        if let spi = secondsPerIteration, spi > 0 {
            if spi >= 1.0 {
                base += String(format: " (%.1fs/it)", spi)
            } else {
                base += String(format: " (%.1fit/s)", 1.0 / spi)
            }
        }
        return base
    }
}

public enum PerformanceWarning: Equatable {
    case vramShortfall(shortByMB: Int, workingMemMB: Int?)
    case sdpaMaterialization(extraGiB: Double)
    case highSwap(usedBytes: UInt64)

    public var dedupeKey: String {
        switch self {
        case .vramShortfall: return "vramShortfall"
        case .sdpaMaterialization: return "sdpaMaterialization"
        case .highSwap: return "highSwap"
        }
    }

    public var title: String {
        switch self {
        case .vramShortfall(let shortByMB, _):
            let gap = shortByMB >= 1024
                ? String(format: "%.1f GB", Double(shortByMB) / 1024.0)
                : "\(shortByMB) MB"
            return L10n.t("显存预算不足（缺口 \(gap)）", "VRAM Budget Short by \(gap)")
        case .sdpaMaterialization(let extraGiB):
            return L10n.t(
                String(format: "MPS 注意力显存激增（+%.1f GB）", extraGiB),
                String(format: "MPS Attention Overhead (+%.1f GB)", extraGiB)
            )
        case .highSwap(let usedBytes):
            return L10n.t(
                "统一内存吃紧（Swap \(ResourceMetrics.formatBytes(usedBytes))）",
                "High Swap Usage (\(ResourceMetrics.formatBytes(usedBytes)))"
            )
        }
    }

    public var subtitle: String {
        switch self {
        case .vramShortfall:
            return L10n.t(
                "模型已降级为最小权重常驻运行，建议开启分段加载或换轻量量化模型。",
                "Running with minimum weights resident. Enable partial loading or use a smaller model."
            )
        case .sdpaMaterialization:
            return L10n.t(
                "当前 PyTorch MPS 会额外分配大量注意力矩阵，24 GB 机型建议降分辨率或换模型。",
                "PyTorch MPS materializes the attention matrix here; lower resolution or switch model."
            )
        case .highSwap:
            return L10n.t(
                "当前内存压力较高，可降低生成分辨率或改用较小的模型。",
                "Memory pressure is elevated. Try a lower resolution or a smaller model."
            )
        }
    }
}

/// Zero-network, pure-function log parser for InvokeAI runtime telemetry:
/// resident models, tqdm step speed, VRAM shortfall, and MPS SDPA warnings.
public enum RuntimeTelemetryParser {
    private static let loadedModelRegex = try! NSRegularExpression(
        pattern: #"\[MODEL CACHE\] Loaded model '([^']+)' \(([^)]+)\) onto \S+ device in [0-9.]+s\. Total model size: ([0-9.]+)MB, VRAM: ([0-9.]+)MB"#
    )
    private static let unloadedModelRegex = try! NSRegularExpression(
        pattern: #"\[MODEL CACHE\] (?:Unloaded|Offloaded|Removed) model '([^']+)'"#
    )
    private static let vramShortfallRegex = try! NSRegularExpression(
        pattern: #"VRAM budget for '[^']+' is short by (\d+)MB(?:.*working memory reservation:\s*(\d+)MB)?"#
    )
    private static let sdpaRegex = try! NSRegularExpression(
        pattern: #"SDPA materializes its attention score matrix on mps.*reserve an extra ~([0-9.]+)\s*GiB"#
    )
    private static let tqdmRegex = try! NSRegularExpression(
        pattern: #"\|\s*(\d+)/(\d+)\s*\[[0-9:]+<([0-9:?]+),\s*([0-9.]+)(s/it|it/s)\]"#
    )

    public static func parseLoadedModel(from line: String) -> ResidentModelInfo? {
        guard line.contains("[MODEL CACHE] Loaded model") else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let m = loadedModelRegex.firstMatch(in: line, range: range),
              let keyRange = Range(m.range(at: 1), in: line),
              let classRange = Range(m.range(at: 2), in: line),
              let sizeRange = Range(m.range(at: 3), in: line),
              let vramRange = Range(m.range(at: 4), in: line),
              let sizeMB = Double(line[sizeRange]),
              let vramMB = Double(line[vramRange]) else {
            return nil
        }
        let rawKey = String(line[keyRange])
        let className = simplifyModelClassName(String(line[classRange]), rawKey: rawKey)
        return ResidentModelInfo(key: rawKey, displayName: className, sizeMB: sizeMB, vramMB: vramMB)
    }

    public static func parseUnloadedModelKey(from line: String) -> String? {
        guard line.contains("[MODEL CACHE]") else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let m = unloadedModelRegex.firstMatch(in: line, range: range),
              let keyRange = Range(m.range(at: 1), in: line) else {
            return nil
        }
        return String(line[keyRange])
    }

    public static func parseVRAMShortfall(from line: String) -> PerformanceWarning? {
        guard line.contains("VRAM budget for") && line.contains("is short by") else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let m = vramShortfallRegex.firstMatch(in: line, range: range),
              let shortRange = Range(m.range(at: 1), in: line),
              let shortMB = Int(line[shortRange]) else {
            return nil
        }
        var workingMB: Int?
        if m.range(at: 2).location != NSNotFound,
           let workRange = Range(m.range(at: 2), in: line) {
            workingMB = Int(line[workRange])
        }
        return .vramShortfall(shortByMB: shortMB, workingMemMB: workingMB)
    }

    public static func parseSDPAWarning(from line: String) -> PerformanceWarning? {
        guard line.contains("SDPA materializes") else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let m = sdpaRegex.firstMatch(in: line, range: range),
              let gibRange = Range(m.range(at: 1), in: line),
              let extraGiB = Double(line[gibRange]) else {
            return nil
        }
        return .sdpaMaterialization(extraGiB: extraGiB)
    }

    public static func parseStepProgress(from line: String) -> StepProgressSnapshot? {
        guard line.contains("/it]") || line.contains("it/s]") else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let m = tqdmRegex.firstMatch(in: line, range: range),
              let curRange = Range(m.range(at: 1), in: line),
              let totRange = Range(m.range(at: 2), in: line),
              let etaRange = Range(m.range(at: 3), in: line),
              let rateRange = Range(m.range(at: 4), in: line),
              let unitRange = Range(m.range(at: 5), in: line),
              let current = Int(line[curRange]),
              let total = Int(line[totRange]),
              total > 1,
              let rate = Double(line[rateRange]),
              rate > 0 else {
            return nil
        }
        let unit = String(line[unitRange])
        let spi = (unit == "s/it") ? rate : (1.0 / rate)
        let eta = String(line[etaRange])
        return StepProgressSnapshot(
            currentStep: current,
            totalSteps: total,
            secondsPerIteration: spi,
            etaText: eta == "?" ? nil : eta
        )
    }

    private static func simplifyModelClassName(_ rawClass: String, rawKey: String) -> String {
        let map: [(String, String)] = [
            ("QwenImageTransformer2DModel", "QwenImage Transformer"),
            ("Qwen2_5_VLForConditionalGeneration", "Qwen2.5-VL Encoder"),
            ("AutoencoderKLQwenImage", "QwenImage VAE"),
            ("FluxTransformer2DModel", "FLUX Transformer"),
            ("T5EncoderModel", "T5 Encoder"),
            ("CLIPTextModel", "CLIP Encoder"),
            ("UNet2DConditionModel", "SDXL UNet"),
            ("AutoencoderKL", "VAE")
        ]
        for (prefix, friendly) in map {
            if rawClass.contains(prefix) { return friendly }
        }
        if rawKey.contains(":vae") { return "VAE" }
        if rawKey.contains(":text_encoder") { return "Text Encoder" }
        if rawKey.contains(":transformer") { return "Transformer" }
        return rawClass
    }
}

/// Thread-safe, bounded runtime telemetry tracker fed incrementally by `LogRingBuffer`.
public final class RuntimeTelemetryTracker {
    private let lock = NSLock()
    private var models: [ResidentModelInfo] = []
    private var latestStep: StepProgressSnapshot?
    private var emittedWarningKeys: Set<String> = []
    private let maxTrackedModels = 12

    public init() {}

    public struct IngestResult {
        public let newWarning: PerformanceWarning?
        public let didChangeModels: Bool
        public let stepProgress: StepProgressSnapshot?
    }

    public func ingest(chunk: String) -> IngestResult {
        var newWarning: PerformanceWarning?
        var didChangeModels = false
        var parsedStep: StepProgressSnapshot?

        for rawLine in chunk.components(separatedBy: CharacterSet.newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if let loaded = RuntimeTelemetryParser.parseLoadedModel(from: line) {
                lock.lock()
                models.removeAll { $0.key == loaded.key }
                models.insert(loaded, at: 0)
                if models.count > maxTrackedModels { models.removeLast() }
                lock.unlock()
                didChangeModels = true
            } else if let unloadedKey = RuntimeTelemetryParser.parseUnloadedModelKey(from: line) {
                lock.lock()
                if let index = models.firstIndex(where: { $0.key == unloadedKey }) {
                    models.remove(at: index)
                    didChangeModels = true
                }
                lock.unlock()
            } else if let warn = RuntimeTelemetryParser.parseVRAMShortfall(from: line)
                        ?? RuntimeTelemetryParser.parseSDPAWarning(from: line) {
                lock.lock()
                if emittedWarningKeys.insert(warn.dedupeKey).inserted { newWarning = warn }
                lock.unlock()
            } else if let step = RuntimeTelemetryParser.parseStepProgress(from: line) {
                parsedStep = step
            }
        }

        if let parsedStep {
            lock.lock()
            latestStep = parsedStep
            lock.unlock()
        }
        return IngestResult(newWarning: newWarning, didChangeModels: didChangeModels, stepProgress: parsedStep)
    }

    public func checkSwapWarning(
        swapUsedBytes: UInt64,
        isQueueBusy: Bool,
        pressure: MemoryPressureLevel = .warning
    ) -> PerformanceWarning? {
        guard isQueueBusy,
              pressure != .normal,
              swapUsedBytes >= ResourceSnapshot.highSwapThresholdBytes else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let warn = PerformanceWarning.highSwap(usedBytes: swapUsedBytes)
        return emittedWarningKeys.insert(warn.dedupeKey).inserted ? warn : nil
    }

    public var topResidentModels: [ResidentModelInfo] {
        lock.lock()
        defer { lock.unlock() }
        return models
    }

    public var currentStepProgress: StepProgressSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        return latestStep
    }

    public func clearStepProgress() {
        lock.lock()
        defer { lock.unlock() }
        latestStep = nil
    }

    public func resetAll() {
        lock.lock()
        defer { lock.unlock() }
        models.removeAll()
        latestStep = nil
        emittedWarningKeys.removeAll()
    }
}
