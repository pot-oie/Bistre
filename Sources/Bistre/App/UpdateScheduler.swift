import BistreCore
import Foundation

/// Coordinates silent, low-frequency background update checks for both Bistre and InvokeAI.
/// Keeps `AppCoordinator` lean and respects macOS battery/CPU with delayed startup + timer tolerance.
final class UpdateScheduler {
    private let invokeUpdater: InvokeUpdater
    private var startupWorkItem: DispatchWorkItem?
    private var periodicTimer: Timer?
    private var isChecking = false

    private(set) var pendingBistre: AvailableUpdate?
    private var pendingRoot: String?
    private(set) var pendingInvoke: AvailableUpdate?
    private var dismissedSignature: String?

    var runningInvokeVersionProvider: (() -> String?)?
    var isMainWindowVisibleProvider: (() -> Bool)?

    var onPendingUpdatesChanged: ((AvailableUpdate?, AvailableUpdate?) -> Void)?
    var onShowToast: ((String, String, UpdateTarget?) -> Void)?
    var onDismissToast: (() -> Void)?

    private static let startupDelaySeconds: TimeInterval = 45.0
    private static let timerIntervalSeconds: TimeInterval = 6 * 60 * 60 // poll gate every 6h; actual network check is 24h-throttled
    private static let timerToleranceSeconds: TimeInterval = 30 * 60

    init(invokeUpdater: InvokeUpdater) {
        self.invokeUpdater = invokeUpdater
    }

    deinit {
        stop()
    }

    func start() {
        stop()
        guard ConfigStore.shared.autoCheckUpdates else { return }

        let work = DispatchWorkItem { [weak self] in
            self?.runSilentCheckIfDue()
        }
        startupWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.startupDelaySeconds, execute: work)

        let timer = Timer.scheduledTimer(withTimeInterval: Self.timerIntervalSeconds, repeats: true) { [weak self] _ in
            self?.runSilentCheckIfDue()
        }
        timer.tolerance = Self.timerToleranceSeconds
        periodicTimer = timer
    }

    func stop() {
        startupWorkItem?.cancel()
        startupWorkItem = nil
        periodicTimer?.invalidate()
        periodicTimer = nil
    }

    func handleSettingsChanged() {
        if pendingInvoke != nil, pendingRoot != ConfigStore.shared.invokeRoot { clearPending(target: .invokeAI) }
        if ConfigStore.shared.autoCheckUpdates {
            if periodicTimer == nil {
                start()
            }
        } else {
            stop()
            clearAllPending()
        }
    }

    func clearPending(target: UpdateTarget) {
        switch target {
        case .bistre:
            pendingBistre = nil
        case .invokeAI:
            pendingInvoke = nil
        }
        notifyPendingChanged()
        if pendingBistre == nil && pendingInvoke == nil {
            onDismissToast?()
        }
    }

    func clearAllPending() {
        pendingBistre = nil
        pendingInvoke = nil
        dismissedSignature = nil
        notifyPendingChanged()
        onDismissToast?()
    }

    func markToastDismissed() {
        dismissedSignature = currentPendingSignature()
    }

    /// When the main window becomes visible, show a pending update toast once if it hasn't been dismissed yet.
    func presentPendingToastIfNeeded() {
        guard isMainWindowVisibleProvider?() == true else { return }
        guard let sig = currentPendingSignature(), sig != dismissedSignature else { return }

        if let b = pendingBistre, let inv = pendingInvoke {
            let title = L10n.t("发现 2 项可用更新", "2 Updates Available")
            let subtitle = L10n.t(
                "Bistre v\(b.latestVersion) · InvokeAI v\(inv.latestVersion)",
                "Bistre v\(b.latestVersion) · InvokeAI v\(inv.latestVersion)"
            )
            onShowToast?(title, subtitle, nil)
        } else if let b = pendingBistre {
            let title = L10n.t("Bistre v\(b.latestVersion) 可用", "Bistre v\(b.latestVersion) Available")
            let cur = b.currentVersion.map { "v\($0)" } ?? ""
            let subtitle = L10n.t(
                "当前 \(cur) · 点击查看更新",
                "Current \(cur) · Click to view"
            )
            onShowToast?(title, subtitle, .bistre)
        } else if let inv = pendingInvoke {
            let title = L10n.t("InvokeAI v\(inv.latestVersion) 可用", "InvokeAI v\(inv.latestVersion) Available")
            let cur = inv.currentVersion.map { "v\($0)" } ?? ""
            let subtitle = L10n.t(
                "当前 \(cur) · 点击查看更新",
                "Current \(cur) · Click to view"
            )
            onShowToast?(title, subtitle, .invokeAI)
        }
    }

    // MARK: - Silent Check Pipeline
    private func runSilentCheckIfDue() {
        guard !isChecking else { return }
        let cfg = ConfigStore.shared
        guard cfg.autoCheckUpdates else { return }

        let now = Date().timeIntervalSince1970
        let checkBistre = UpdatePolicy.shouldRunAutoCheck(
            enabled: cfg.autoCheckUpdates,
            lastCheckAt: cfg.lastBistreUpdateCheckAt,
            now: now
        )
        let root = cfg.invokeRoot
        let bin = cfg.invokeBinPath
        isChecking = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let installed = FileManager.default.isExecutableFile(atPath: bin)
            DispatchQueue.main.async {
                self?.performCheck(root: root, hasLocalInvoke: installed, checkBistre: checkBistre, now: now)
            }
        }
    }

    private func performCheck(root: String, hasLocalInvoke: Bool, checkBistre: Bool, now: TimeInterval) {
        let cfg = ConfigStore.shared
        guard cfg.autoCheckUpdates, root == cfg.invokeRoot else { isChecking = false; return }
        let checkInvoke = hasLocalInvoke && !invokeUpdater.isUpdating && UpdatePolicy.shouldRunAutoCheck(
            enabled: cfg.autoCheckUpdates,
            lastCheckAt: cfg.lastInvokeUpdateCheckAt,
            now: now
        )

        guard checkBistre || checkInvoke else { isChecking = false; return }

        let group = DispatchGroup()

        if checkBistre {
            group.enter()
            AppUpdateChecker.checkLatestRelease { [weak self] result in
                defer { group.leave() }
                guard let self, cfg.autoCheckUpdates else { return }
                if let latest = result.latestVersion {
                    ConfigStore.shared.lastBistreUpdateCheckAt = Date().timeIntervalSince1970
                    if UpdatePolicy.shouldNotify(
                        latestVersion: latest,
                        currentVersion: result.currentVersion,
                        ignoredVersion: ConfigStore.shared.ignoredBistreVersion
                    ) {
                        self.pendingBistre = AvailableUpdate(
                            target: .bistre,
                            currentVersion: result.currentVersion,
                            latestVersion: latest,
                            releaseURL: result.releaseURL,
                            sourceLabel: nil
                        )
                    } else {
                        self.pendingBistre = nil
                    }
                }
            }
        }

        if checkInvoke {
            group.enter()
            let runningVer = runningInvokeVersionProvider?()
            invokeUpdater.checkLatestVersion(runningVersion: runningVer) { [weak self] result in
                defer { group.leave() }
                guard let self, cfg.autoCheckUpdates, root == cfg.invokeRoot, !self.invokeUpdater.isUpdating else { return }
                if let latest = result.latestVersion {
                    ConfigStore.shared.lastInvokeUpdateCheckAt = Date().timeIntervalSince1970
                    if UpdatePolicy.shouldNotify(
                        latestVersion: latest,
                        currentVersion: result.localVersion,
                        ignoredVersion: ConfigStore.shared.ignoredInvokeVersion
                    ) {
                        self.pendingRoot = root
                        self.pendingInvoke = AvailableUpdate(
                            target: .invokeAI,
                            currentVersion: result.localVersion,
                            latestVersion: latest,
                            releaseURL: result.releaseNotesURL,
                            sourceLabel: result.sourceLabel
                        )
                    } else {
                        self.pendingInvoke = nil
                    }
                }
            }
        }

        group.notify(queue: .main) { [weak self] in
            guard let self = self else { return }
            self.isChecking = false
            self.notifyPendingChanged()
            self.presentPendingToastIfNeeded()
        }
    }

    private func notifyPendingChanged() {
        onPendingUpdatesChanged?(pendingBistre, pendingInvoke)
    }

    private func currentPendingSignature() -> String? {
        let parts = [
            pendingBistre.map { "b:\($0.latestVersion)" },
            pendingInvoke.map { "i:\($0.latestVersion)" }
        ].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: "|")
    }
}
