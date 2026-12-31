import BistreCore
import Foundation

/// Reduces log batches on the writer queue. A slow main loop can retain only one pending update.
final class LogPresentation {
    struct Update {
        var warning: PerformanceWarning?
        var step: StepProgressSnapshot?
        var stage: (percent: Int, text: String?, line: String, installing: Bool)?
    }

    private let lock = NSLock()
    private var pending = Update()
    private var scheduled = false
    private var running: RuntimeTelemetryTracker?
    private var starting = false
    private var generation = 0

    func setState(_ state: ServiceState, tracker: RuntimeTelemetryTracker) {
        lock.lock()
        defer { lock.unlock() }
        generation &+= 1
        pending = Update()
        running = state.isHealthy ? tracker : nil
        starting = state == .starting
    }

    func consume(_ chunk: String, installing: Bool, deliver: @escaping (Update) -> Void) {
        lock.lock()
        let tracker = running
        let loading = starting || installing
        let ticket = generation
        lock.unlock()

        var update = Update()
        if let tracker, !installing {
            let result = tracker.ingest(chunk: chunk)
            update.warning = result.newWarning
            update.step = result.stepProgress
            guard update.warning != nil || update.step != nil else { return }
        } else if loading {
            guard let last = chunk.split(separator: "\n").last else { return }
            let (percent, text) = installing ? InvokeUpdater.classifyProgress(for: chunk)
                : BackendProcessManager.classifyStartupProgress(for: chunk)
            update.stage = (percent, text, String(last.prefix(110)), installing)
        } else { return }

        lock.lock()
        guard generation == ticket else { lock.unlock(); return }
        pending.warning = update.warning ?? pending.warning
        pending.step = update.step ?? pending.step
        if let stage = update.stage, stage.percent >= (pending.stage?.percent ?? 0) { pending.stage = stage }
        let send = !scheduled
        scheduled = true
        lock.unlock()
        if send {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let snapshot = self.pending
                self.pending = Update()
                self.scheduled = false
                self.lock.unlock()
                deliver(snapshot)
            }
        }
    }
}
