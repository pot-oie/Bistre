import BistreCore
import Cocoa

/// Handles interactive user flows for InvokeAI installation, resume, root picking,
/// InvokeAI updates, and Bistre update alerts—keeping AppCoordinator focused on state coordination.
final class InvokeInstallFlow {
    private let logBuffer: LogRingBuffer
    private let processManager: BackendProcessManager
    private let invokeUpdater: InvokeUpdater
    private let mainWindowController: MainWebWindowController
    private let sparkleUpdater = SparkleUpdaterBridge()
    private var updateWindowController: UpdateWindowController?

    private var lastInstallTargetRoot: String?
    private var isCheckingBistreUpdate = false

    var onStartService: (() -> Void)?
    var onShowConsole: (() -> Void)?
    var onShowPreferences: (() -> Void)?
    var onUpdateState: ((ServiceState) -> Void)?
    var onClearPendingUpdate: ((UpdateTarget) -> Void)?

    init(
        logBuffer: LogRingBuffer,
        processManager: BackendProcessManager,
        invokeUpdater: InvokeUpdater,
        mainWindowController: MainWebWindowController
    ) {
        self.logBuffer = logBuffer
        self.processManager = processManager
        self.invokeUpdater = invokeUpdater
        self.mainWindowController = mainWindowController
    }

    func applyOnboardingMirrors(pypiRaw: String?, hfRaw: String?) {
        let cfg = ConfigStore.shared
        if let pypi = pypiRaw, let preset = PyPIMirrorPreset(rawValue: pypi) {
            cfg.pypiMirrorPreset = preset
        }
        if let hf = hfRaw, let preset = HFMirrorPreset(rawValue: hf) {
            cfg.hfMirrorPreset = preset
        }
    }

    func pickRootDirectoryAndStart() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = L10n.t("请选择包含 .venv 的 InvokeAI 根目录", "Select your InvokeAI root directory containing .venv")
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self = self, response == .OK, let url = panel.url else { return }
            let binPath = "\(url.path)/.venv/bin/invokeai-web"
            if FileManager.default.isExecutableFile(atPath: binPath) {
                ConfigStore.shared.invokeRoot = url.path
                self.logBuffer.updateLogFilePath(ConfigStore.shared.logFilePath)
                self.onStartService?()
            } else {
                let alert = NSAlert()
                alert.messageText = L10n.t("未检测到 InvokeAI 环境", "InvokeAI Not Found")
                alert.informativeText = L10n.t(
                    "所选目录下未找到 .venv/bin/invokeai-web，请重新选择正确的 InvokeAI 根目录。",
                    "Could not find .venv/bin/invokeai-web inside the selected folder."
                )
                alert.addButton(withTitle: L10n.t("好的", "OK"))
                alert.runModal()
            }
        }
        presentPanel(panel, completion: finish)
    }

    func pickDirectoryAndInstallInvokeAI() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.t("安装到此目录", "Install Here")
        panel.message = L10n.t(
            "请选择或新建 InvokeAI 的安装根目录（推荐 ~/InvokeAI）",
            "Select or create a root directory for InvokeAI (e.g. ~/InvokeAI)"
        )
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)

        presentPanel(panel) { [weak self] response in
            guard let self = self, response == .OK, let url = panel.url else { return }
            self.runFreshInvokeInstall(into: url.path)
        }
    }

    func resumePendingInstall() {
        let target = lastInstallTargetRoot ?? ConfigStore.shared.invokeRoot
        runFreshInvokeInstall(into: target)
    }

    private func runFreshInvokeInstall(into targetPath: String) {
        lastInstallTargetRoot = targetPath
        let existingBin = "\(targetPath)/.venv/bin/invokeai-web"
        if FileManager.default.isExecutableFile(atPath: existingBin) {
            ConfigStore.shared.invokeRoot = targetPath
            onStartService?()
            return
        }

        let isResumingVenv = FileManager.default.isExecutableFile(atPath: "\(targetPath)/.venv/bin/python")
        let cfg = ConfigStore.shared
        let mirrorLabel = cfg.effectivePyPIIndexURL != nil
            ? cfg.pypiMirrorPreset.displayName
            : L10n.t("PyPI 官方源", "Official PyPI")

        mainWindowController.showInstallProgressPage(
            title: isResumingVenv
                ? L10n.t("继续安装 InvokeAI", "Resuming InvokeAI Install")
                : L10n.t("正在安装 InvokeAI", "Installing InvokeAI"),
            targetPath: targetPath,
            mirrorLabel: mirrorLabel,
            isResumingVenv: isResumingVenv
        )

        invokeUpdater.installInvokeAI(into: targetPath) { [weak self] outcome, message in
            guard let self = self else { return }
            switch outcome {
            case .succeeded:
                ConfigStore.shared.invokeRoot = targetPath
                self.onStartService?()
            case .cancelled:
                self.mainWindowController.showErrorPage(
                    title: L10n.t("安装已暂停", "Installation Paused"),
                    detail: L10n.t("已下载的部分已保留，随时可点击下方按钮继续安装。", "Already downloaded files are preserved. Click below to continue anytime."),
                    showPreferencesButton: true,
                    showResumeInstallButton: true
                )
            case .failed:
                self.mainWindowController.showErrorPage(
                    title: L10n.t("InvokeAI 安装未完成", "InvokeAI Installation Failed"),
                    detail: message ?? L10n.t("已下载的部分已保留，请查看日志或切换镜像后继续安装。", "Downloaded files are preserved. Check logs or switch mirror and retry."),
                    showPreferencesButton: true,
                    showResumeInstallButton: true
                )
            }
        }
    }

    // MARK: - InvokeAI Update Flow
    func checkInvokeAIUpdates(runningVersion: String?, queueState: QueueActivityState) {
        if invokeUpdater.isUpdating {
            onShowConsole?()
            return
        }

        let cfg = ConfigStore.shared
        guard FileManager.default.isExecutableFile(atPath: cfg.invokeBinPath) else {
            let alert = NSAlert()
            alert.messageText = L10n.t("未检测到 InvokeAI 环境", "InvokeAI Not Found")
            alert.informativeText = L10n.t(
                "请先在偏好设置中选择正确的 InvokeAI 根目录（包含 .venv）。",
                "Please select a valid InvokeAI root directory (containing .venv) in Settings first."
            )
            alert.addButton(withTitle: L10n.t("打开偏好设置", "Open Settings"))
            alert.addButton(withTitle: L10n.t("取消", "Cancel"))
            if alert.runModal() == .alertFirstButtonReturn {
                onShowPreferences?()
            }
            return
        }

        logBuffer.appendSystem("正在查询 InvokeAI 最新版本…")
        invokeUpdater.checkLatestVersion(runningVersion: runningVersion) { [weak self] result in
            guard let self = self else { return }

            if let latest = result.latestVersion {
                ConfigStore.shared.lastInvokeUpdateCheckAt = Date().timeIntervalSince1970
                if result.hasUpdate {
                    self.presentInvokeUpdateAlert(
                        currentVersion: result.localVersion,
                        latestVersion: latest,
                        sourceLabel: result.sourceLabel,
                        releaseNotesURL: result.releaseNotesURL,
                        queueState: queueState
                    )
                } else {
                    self.onClearPendingUpdate?(.invokeAI)
                    let currentText = result.localVersion.map { "v\($0)" } ?? "v\(latest)"
                    let alert = NSAlert()
                    alert.messageText = L10n.t("InvokeAI 已是最新版本", "InvokeAI Is Up to Date")
                    alert.informativeText = L10n.t(
                        "当前本地版本 \(currentText) 已是最新正式版。\n查询来源：\(result.sourceLabel)",
                        "Your local InvokeAI (\(currentText)) is already up to date.\nSource: \(result.sourceLabel)"
                    )
                    alert.addButton(withTitle: L10n.t("好的", "OK"))
                    alert.addButton(withTitle: L10n.t("查看更新日志", "Release Notes"))
                    if alert.runModal() == .alertSecondButtonReturn {
                        NSWorkspace.shared.open(result.releaseNotesURL)
                    }
                }
            } else {
                let alert = NSAlert()
                alert.messageText = L10n.t("检查 InvokeAI 更新失败", "Failed to Check InvokeAI Updates")
                alert.informativeText = L10n.t(
                    "无法从 \(result.sourceLabel) 获取最新版本信息。\n\(result.errorMessage ?? "")\n\n你可以在「偏好设置 → PyPI 镜像源」中切换国内镜像后重试。",
                    "Could not fetch latest version from \(result.sourceLabel).\n\(result.errorMessage ?? "")\n\nYou can try switching the PyPI mirror in Settings."
                )
                alert.addButton(withTitle: L10n.t("打开偏好设置", "Open Settings"))
                alert.addButton(withTitle: L10n.t("关闭", "Close"))
                if alert.runModal() == .alertFirstButtonReturn {
                    self.onShowPreferences?()
                }
            }
        }
    }

    private func ensureUpdateWindowController() -> UpdateWindowController {
        if let existing = updateWindowController { return existing }
        let wc = UpdateWindowController()
        updateWindowController = wc
        return wc
    }

    func presentInvokeUpdateAlert(
        currentVersion: String?,
        latestVersion: String,
        sourceLabel: String?,
        releaseNotesURL: URL,
        queueState: QueueActivityState
    ) {
        let currentText = currentVersion.map { "v\($0)" } ?? L10n.t("未知", "unknown")
        let subtitle = sourceLabel.map { L10n.t("查询来源：\($0)", "Source: \($0)") }
            ?? L10n.t("升级前会自动备份 invokeai.db 数据库", "invokeai.db will be backed up automatically")

        let row = UpdateWindowController.UpdateRowItem(
            target: .invokeAI,
            name: "InvokeAI",
            versionTransition: "\(currentText) → v\(latestVersion)",
            detail: L10n.t("自动停服、备份数据库并在应用内升级重启", "Auto-backup invokeai.db & upgrade in-app"),
            primaryTitle: L10n.t("立即更新", "Update"),
            showReleaseNotes: true,
            onPrimary: { [weak self] in
                self?.onClearPendingUpdate?(.invokeAI)
                self?.confirmAndStartInvokeUpgrade(
                    currentVersion: currentVersion,
                    targetVersion: latestVersion,
                    queueState: queueState
                )
            },
            onReleaseNotes: {
                NSWorkspace.shared.open(releaseNotesURL)
            },
            onSkip: { [weak self] in
                ConfigStore.shared.ignoredInvokeVersion = latestVersion
                self?.onClearPendingUpdate?(.invokeAI)
            }
        )

        ensureUpdateWindowController().present(
            title: L10n.t("发现新版 InvokeAI", "InvokeAI Update Available"),
            subtitle: subtitle,
            items: [row]
        )
    }

    private func confirmAndStartInvokeUpgrade(
        currentVersion: String?,
        targetVersion: String,
        queueState: QueueActivityState
    ) {
        if case .busy(let inProgress, let pending) = queueState {
            let alert = NSAlert()
            alert.messageText = L10n.t("InvokeAI 当前正在生图", "InvokeAI Jobs Are Running")
            alert.informativeText = L10n.t(
                "当前有 \(inProgress) 个进行中、\(pending) 个排队中的任务。立即更新将停止 InvokeAI 并中断当前任务，确定继续吗？",
                "There are \(inProgress) active and \(pending) queued jobs. Updating now will stop InvokeAI. Continue?"
            )
            alert.addButton(withTitle: L10n.t("停止任务并更新", "Stop Jobs & Update"))
            alert.addButton(withTitle: L10n.t("取消", "Cancel"))
            if alert.runModal() != .alertFirstButtonReturn {
                return
            }
        }

        let cfg = ConfigStore.shared
        let mirrorLabel = cfg.effectivePyPIIndexURL != nil
            ? cfg.pypiMirrorPreset.displayName
            : L10n.t("PyPI 官方源", "Official PyPI")

        onUpdateState?(.stopping)
        mainWindowController.showInstallProgressPage(
            title: L10n.t("正在更新 InvokeAI 至 v\(targetVersion)", "Updating InvokeAI to v\(targetVersion)"),
            targetPath: cfg.invokeRoot,
            mirrorLabel: mirrorLabel,
            isResumingVenv: true
        )

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            self.processManager.stopSync(includeExternal: true, timeoutSeconds: 5.0)

            DispatchQueue.main.async {
                self.onUpdateState?(.idle)
                self.invokeUpdater.upgradeInvokeAI(
                    currentVersion: currentVersion,
                    targetVersion: targetVersion
                ) { [weak self] outcome, message in
                    guard let self = self else { return }
                    switch outcome {
                    case .succeeded:
                        if ConfigStore.shared.didApplyZhCNLocalePatch {
                            let tip = NSAlert()
                            tip.alertStyle = .informational
                            tip.messageText = L10n.t("InvokeAI 已更新", "InvokeAI Updated")
                            tip.informativeText = L10n.t(
                                "你此前应用过增强简体中文界面补丁。升级可能会覆盖前端语言文件，如需继续使用增强中文，请前往「偏好设置 → 高级」重新应用。",
                                "You previously applied the enhanced zh-CN WebUI patch. Upgrades overwrite frontend locales; you can reapply it in Settings → Advanced."
                            )
                            tip.addButton(withTitle: L10n.t("知道了", "OK"))
                            tip.runModal()
                        }
                        self.onStartService?()
                    case .cancelled:
                        self.mainWindowController.showErrorPage(
                            title: L10n.t("InvokeAI 更新已取消", "InvokeAI Update Cancelled"),
                            detail: message ?? L10n.t("已下载的依赖包已保留本地缓存，可随时重启原版本或再次更新。", "Downloaded packages are cached locally. You can restart or update again anytime."),
                            showPreferencesButton: true
                        )
                    case .failed:
                        self.mainWindowController.showErrorPage(
                            title: L10n.t("InvokeAI 更新未完成", "InvokeAI Update Failed"),
                            detail: message ?? L10n.t("请打开实时日志查看详细输出。", "Open Live Logs for detailed output."),
                            showPreferencesButton: true
                        )
                    }
                }
            }
        }
    }

    // MARK: - Bistre App Update Flow
    func checkBistreUpdates(completion: (() -> Void)? = nil) {
        guard !isCheckingBistreUpdate else {
            completion?()
            return
        }
        isCheckingBistreUpdate = true

        AppUpdateChecker.checkLatestRelease { [weak self] result in
            self?.isCheckingBistreUpdate = false
            completion?()

            guard let latest = result.latestVersion else {
                let alert = NSAlert()
                alert.messageText = L10n.t("检查更新失败", "Update Check Failed")
                alert.informativeText = L10n.t(
                    "暂时无法连接到 GitHub Releases，请稍后再试或手动访问发布页面。",
                    "Could not reach GitHub Releases right now. Please try again later."
                )
                alert.addButton(withTitle: L10n.t("打开 Releases 页面", "Open Releases Page"))
                alert.addButton(withTitle: L10n.t("取消", "Cancel"))
                if alert.runModal() == .alertFirstButtonReturn {
                    NSWorkspace.shared.open(result.releaseURL)
                }
                return
            }

            ConfigStore.shared.lastBistreUpdateCheckAt = Date().timeIntervalSince1970

            if result.hasUpdate {
                self?.presentBistreUpdateAlert(
                    currentVersion: result.currentVersion,
                    latestVersion: latest,
                    releaseURL: result.releaseURL
                )
            } else {
                self?.onClearPendingUpdate?(.bistre)
                let alert = NSAlert()
                alert.messageText = L10n.t("已是最新版本", "You're Up to Date")
                alert.informativeText = L10n.t(
                    "当前 Bistre v\(result.currentVersion) 已是最新版本。",
                    "Bistre v\(result.currentVersion) is currently the newest version available."
                )
                alert.addButton(withTitle: L10n.t("好的", "OK"))
                alert.runModal()
            }
        }
    }

    func presentCombinedUpdateAlert(
        bistre: AvailableUpdate,
        invoke: AvailableUpdate,
        queueState: QueueActivityState
    ) {
        let bistreCur = bistre.currentVersion.map { "v\($0)" } ?? "v\(AboutWindowController.appVersionString)"
        let invokeCur = invoke.currentVersion.map { "v\($0)" } ?? L10n.t("未知", "unknown")

        let invokeRow = UpdateWindowController.UpdateRowItem(
            target: .invokeAI,
            name: "InvokeAI",
            versionTransition: "\(invokeCur) → v\(invoke.latestVersion)",
            detail: L10n.t("自动备份 invokeai.db 并在应用内升级", "Auto-backup invokeai.db & upgrade in-app"),
            primaryTitle: L10n.t("立即更新", "Update"),
            showReleaseNotes: true,
            onPrimary: { [weak self] in
                self?.onClearPendingUpdate?(.invokeAI)
                self?.confirmAndStartInvokeUpgrade(
                    currentVersion: invoke.currentVersion,
                    targetVersion: invoke.latestVersion,
                    queueState: queueState
                )
            },
            onReleaseNotes: {
                NSWorkspace.shared.open(invoke.releaseURL)
            },
            onSkip: { [weak self] in
                ConfigStore.shared.ignoredInvokeVersion = invoke.latestVersion
                self?.onClearPendingUpdate?(.invokeAI)
            }
        )

        let bistreRow = makeBistreRowItem(
            currentVersion: bistreCur,
            latestVersion: bistre.latestVersion,
            releaseURL: bistre.releaseURL
        )

        ensureUpdateWindowController().present(
            title: L10n.t("发现 2 项可用更新", "2 Updates Available"),
            subtitle: L10n.t("可任选一项优先处理，另一项会保留在菜单栏入口", "Handle either update now; the other stays in the menu bar"),
            items: [invokeRow, bistreRow]
        )
    }

    func presentBistreUpdateAlert(currentVersion: String, latestVersion: String, releaseURL: URL) {
        let cur = currentVersion.hasPrefix("v") ? currentVersion : "v\(currentVersion)"
        let row = makeBistreRowItem(
            currentVersion: cur,
            latestVersion: latestVersion,
            releaseURL: releaseURL
        )
        ensureUpdateWindowController().present(
            title: L10n.t("发现新版 Bistre", "Bistre Update Available"),
            subtitle: sparkleUpdater.isAvailable
                ? L10n.t("支持 Sparkle 应用内安全校验与一键升级", "In-app EdDSA-verified update via Sparkle")
                : L10n.t("最新版本已在 GitHub Releases 发布", "A new release is available on GitHub Releases"),
            items: [row]
        )
    }

    private func makeBistreRowItem(
        currentVersion: String,
        latestVersion: String,
        releaseURL: URL
    ) -> UpdateWindowController.UpdateRowItem {
        let useSparkle = sparkleUpdater.isAvailable
        return UpdateWindowController.UpdateRowItem(
            target: .bistre,
            name: "Bistre",
            versionTransition: "\(currentVersion) → v\(latestVersion)",
            detail: useSparkle
                ? L10n.t("应用内自动下载、校验签名并重启", "Download, verify & relaunch via Sparkle")
                : L10n.t("前往 GitHub Releases 页面下载新版", "Download latest release from GitHub"),
            primaryTitle: useSparkle ? L10n.t("自动更新", "Install") : L10n.t("前往下载", "Download"),
            showReleaseNotes: true,
            onPrimary: { [weak self] in
                self?.onClearPendingUpdate?(.bistre)
                if useSparkle {
                    self?.sparkleUpdater.checkForUpdates()
                } else {
                    NSWorkspace.shared.open(releaseURL)
                }
            },
            onReleaseNotes: {
                NSWorkspace.shared.open(releaseURL)
            },
            onSkip: { [weak self] in
                ConfigStore.shared.ignoredBistreVersion = latestVersion
                self?.onClearPendingUpdate?(.bistre)
            }
        )
    }

    private func presentPanel(_ panel: NSOpenPanel, completion: @escaping (NSApplication.ModalResponse) -> Void) {
        if let win = mainWindowController.window {
            panel.beginSheetModal(for: win, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }
}
