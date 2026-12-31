import XCTest
@testable import BistreCore

final class RuntimeTelemetryParserTests: XCTestCase {
    func testParseLoadedAndUnloadedModels() {
        let loadedLines: [(String, String, Double)] = [
            (
                "[2026-12-30 23:25:50,422]::[ModelManagerService]::INFO --> [MODEL CACHE] Loaded model 'd6ff7542:transformer' (QwenImageTransformer2DModel) onto mps device in 176.77s. Total model size: 12247.74MB, VRAM: 12247.74MB (100.0%)",
                "QwenImage Transformer",
                12247.74
            ),
            (
                "[2026-12-30 23:18:39,874]::[ModelManagerService]::INFO --> [MODEL CACHE] Loaded model '699f6bf1:text_encoder:storage=full-bfloat16' (Qwen2_5_VLForConditionalGeneration) onto mps device in 57.60s. Total model size: 14776.55MB, VRAM: 14776.55MB (100.0%)",
                "Qwen2.5-VL Encoder",
                14776.55
            ),
            (
                "[2026-12-30 23:17:23,595]::[ModelManagerService]::INFO --> [MODEL CACHE] Loaded model '80177456:vae' (AutoencoderKLQwenImage) onto mps device in 0.17s. Total model size: 242.03MB, VRAM: 242.03MB (100.0%)",
                "QwenImage VAE",
                242.03
            )
        ]

        for (line, expectedName, expectedMB) in loadedLines {
            let info = RuntimeTelemetryParser.parseLoadedModel(from: line)
            XCTAssertNotNil(info)
            XCTAssertEqual(info?.displayName, expectedName)
            XCTAssertEqual(info?.sizeMB ?? 0, expectedMB, accuracy: 0.01)
        }

        let unloaded = "[MODEL CACHE] Unloaded model 'd6ff7542:transformer' from mps"
        XCTAssertEqual(RuntimeTelemetryParser.parseUnloadedModelKey(from: unloaded), "d6ff7542:transformer")
        XCTAssertNil(RuntimeTelemetryParser.parseLoadedModel(from: "unrelated info line"))
    }

    func testParseWarnings() {
        let vramLine = "[2026-12-30 23:22:53,657]::[ModelManagerService]::WARNING --> [MODEL CACHE] VRAM budget for 'd6ff7542:transformer' is short by 11133MB even after offloading (working memory reservation: 31025MB); the model will run with minimum weights resident."
        XCTAssertEqual(
            RuntimeTelemetryParser.parseVRAMShortfall(from: vramLine),
            .vramShortfall(shortByMB: 11133, workingMemMB: 31025)
        )

        let sdpaLine = "[2026-12-30 23:22:53,553]::[invokeai.backend.util.attention]::INFO --> SDPA materializes its attention score matrix on mps for head_dim=128 (this torch build), so working-memory estimates reserve an extra ~26.8 GiB for it."
        XCTAssertEqual(
            RuntimeTelemetryParser.parseSDPAWarning(from: sdpaLine),
            .sdpaMaterialization(extraGiB: 26.8)
        )
    }

    func testParseStepProgressTable() {
        let slow = "  3%|▎         | 1/30 [05:52<2:50:34, 352.93s/it]"
        let pSlow = RuntimeTelemetryParser.parseStepProgress(from: slow)
        XCTAssertEqual(pSlow?.currentStep, 1)
        XCTAssertEqual(pSlow?.totalSteps, 30)
        XCTAssertEqual(pSlow?.secondsPerIteration ?? 0, 352.93, accuracy: 0.01)
        XCTAssertEqual(pSlow?.compactBadge, "1/30 (352.9s/it)")

        let fast = " 60%|██████    | 12/20 [00:06<00:04, 2.00it/s]"
        let pFast = RuntimeTelemetryParser.parseStepProgress(from: fast)
        XCTAssertEqual(pFast?.currentStep, 12)
        XCTAssertEqual(pFast?.totalSteps, 20)
        XCTAssertEqual(pFast?.secondsPerIteration ?? 0, 0.5, accuracy: 0.01)
        XCTAssertEqual(pFast?.compactBadge, "12/20 (2.0it/s)")

        // Single-file hashing progress (1/1) should be ignored (total > 1)
        XCTAssertNil(RuntimeTelemetryParser.parseStepProgress(from: "Hashing file: 100%|████| 1/1 [00:06<00:00, 6.48s/file]"))
    }

    func testTrackerDeduplicatesWarningsAndOrdersModels() {
        let tracker = RuntimeTelemetryTracker()
        let chunk = """
        [MODEL CACHE] Loaded model 'a:vae' (AutoencoderKL) onto mps device in 0.10s. Total model size: 320.00MB, VRAM: 320.00MB (100.0%)
        [MODEL CACHE] Loaded model 'b:transformer' (FluxTransformer2DModel) onto mps device in 2.40s. Total model size: 6800.00MB, VRAM: 6800.00MB (100.0%)
        VRAM budget for 'b:transformer' is short by 2048MB even after offloading (working memory reservation: 8192MB)
        """
        let first = tracker.ingest(chunk: chunk)
        XCTAssertTrue(first.didChangeModels)
        XCTAssertEqual(first.newWarning, .vramShortfall(shortByMB: 2048, workingMemMB: 8192))
        XCTAssertEqual(tracker.topResidentModels.map(\.displayName), ["FLUX Transformer", "VAE"])

        // Same warning should not re-fire in the same session
        let second = tracker.ingest(chunk: chunk)
        XCTAssertNil(second.newWarning)

        // High swap fires once when queue is busy
        let swapWarn = tracker.checkSwapWarning(swapUsedBytes: 5 * 1_073_741_824, isQueueBusy: true)
        XCTAssertNotNil(swapWarn)
        XCTAssertNil(tracker.checkSwapWarning(swapUsedBytes: 6 * 1_073_741_824, isQueueBusy: true))

        tracker.resetAll()
        XCTAssertTrue(tracker.topResidentModels.isEmpty)
    }

    func testRecentModelOrderAndPressure() {
        let tracker = RuntimeTelemetryTracker()
        for n in (1...20).reversed() {
            let line = "[MODEL CACHE] Loaded model 'model-\(n)' (VAE) onto mps device in 1.0s. Total model size: \(n)MB, VRAM: 0MB"
            _ = tracker.ingest(chunk: line)
        }
        XCTAssertEqual(tracker.topResidentModels.count, 12)
        XCTAssertEqual(tracker.topResidentModels.first?.key, "model-1")
        XCTAssertEqual(tracker.topResidentModels.first?.formattedDeviceSize, "0 MB")
        XCTAssertNil(tracker.checkSwapWarning(swapUsedBytes: 9_000_000_000, isQueueBusy: true, pressure: .normal))
        XCTAssertNotNil(tracker.checkSwapWarning(swapUsedBytes: 9_000_000_000, isQueueBusy: true, pressure: .warning))
    }
}
