import BistreCore
import Cocoa

extension AppCoordinator {
    // MARK: - Wiring
    func wireCallbacks() {
        installFlow.onStartService = { [weak self] in self?.startService() }
        installFlow.onShowConsole = { [weak self] in self?.showConsoleWindow() }
        installFlow.onShowPreferences = { [weak self] in self?.showPreferences() }
        installFlow.canInstall = { [weak self] in self?.canStart == true }
        installFlow.onUpgrade = { [weak self] current, target, root in
            self?.requestStop(.upgrade(current, target, root))
        }
        installFlow.onClearPendingUpdate = { [weak self] target in
            self?.updateScheduler.clearPending(target: target)
        }

        updateScheduler.runningInvokeVersionProvider = { [weak self] in
            self?.currentRunningInvokeVersion
        }
        updateScheduler.isMainWindowVisibleProvider = { [weak self] in
            self?.mainWindowController.isMainWindowVisible ?? false
        }
        updateScheduler.onPendingUpdatesChanged = { [weak self] bistre, invoke in
            self?.statusBarController.updatePendingUpdates(bistre: bistre, invoke: invoke)
        }
        updateScheduler.onShowToast = { [weak self] title, subtitle, target in
            self?.mainWindowController.toasts.update(
                title: title,
                subtitle: subtitle,
                actionTitle: L10n.t("查看", "View"),
                onAction: { [weak self] in
                    self?.openPendingUpdate(target: target)
                },
                onDismiss: { [weak self] in
                    self?.updateScheduler.markToastDismissed()
                }
            )
        }
        updateScheduler.onDismissToast = { [weak self] in
            self?.mainWindowController.toasts.dismissUpdate()
        }

        processManager.onUnexpectedExit = { [weak self] id, code in
            self?.handleUnexpectedExit(id: id, code: code)
        }
        healthMonitor.onProbeResult = { [weak self] in self?.handleHealthProbe($0) }
        healthMonitor.onQueueStatus = { [weak self] in self?.handleQueueReading($0) }
        mainWindowController.bridge.onQueueSnapshot = { [weak self] status in
            guard let self, self.state.isHealthy else { return }
            self.workbenchQueue = (status, Date())
            self.handleQueueStatus(status)
        }
        systemEvents.onSystemWake = { [weak self] in self?.healthMonitor.poll() }

        systemEvents.onGlobalHotkey = { [weak self] in
            self?.mainWindowController.toggleVisibility()
        }

        mainWindowController.onWindowDidBecomeKey = { [weak self] in
            self?.clearUnreadCompletion()
            self?.updateScheduler.presentPendingToastIfNeeded()
        }
        mainWindowController.onZoomChanged = { [weak self] percent in
            self?.actualSizeMenuItem?.title = MenuBuilder.actualSizeTitle(percent: percent)
        }

        mainWindowController.bridge.onRequestRestart = { [weak self] in self?.restartService() }
        mainWindowController.bridge.onRequestOpenConsole = { [weak self] in self?.showConsoleWindow() }
        mainWindowController.bridge.onRequestOpenPreferences = { [weak self] in
            if case .portConflict = self?.state { self?.presentPreferences(tab: .backendNetwork) }
            else { self?.showPreferences() }
        }
        mainWindowController.bridge.onRequestPickRootDir = { [weak self] in self?.installFlow.pickRootDirectoryAndStart() }
        mainWindowController.bridge.onRequestSetMirrors = { [weak self] pypi, hf in
            self?.installFlow.applyOnboardingMirrors(pypiRaw: pypi, hfRaw: hf)
        }
        mainWindowController.bridge.onRequestSetLanguage = { [weak self] langRaw in
            self?.applyOnboardingLanguage(langRaw)
        }
        mainWindowController.bridge.onRequestInstallInvokeAI = { [weak self] pypi, hf in
            self?.installFlow.applyOnboardingMirrors(pypiRaw: pypi, hfRaw: hf)
            self?.installFlow.pickDirectoryAndInstallInvokeAI()
        }
        mainWindowController.bridge.onRequestCancelInstall = { [weak self] in
            self?.invokeUpdater.cancelCurrentTask()
        }
        mainWindowController.bridge.onRequestResumeInstall = { [weak self] in
            self?.installFlow.resumePendingInstall()
        }

        statusBarController.onMenuWillOpen = { [weak self] in self?.refreshResourceMetrics(force: true) }
        statusBarController.onOpenMainWindow = { [weak self] in self?.showMainWindow() }
        statusBarController.onOpenInBrowser = { [weak self] in self?.openInDefaultBrowser() }
        statusBarController.onOpenConsole = { [weak self] in self?.showConsoleWindow() }
        statusBarController.onOpenTerminal = { [weak self] in self?.openTerminal() }
        statusBarController.onToggleService = { [weak self] in self?.toggleService() }
        statusBarController.onRestartService = { [weak self] in self?.restartService() }
        statusBarController.onOpenRootDir = { [weak self] in self?.openRootDirectory() }
        statusBarController.onOpenOutputsDir = { [weak self] in self?.openOutputsDirectory() }
        statusBarController.onCopyLANURL = { [weak self] in self?.copyLANURL() }
        statusBarController.onOpenPreferences = { [weak self] in self?.showPreferences() }
        statusBarController.onCheckInvokeUpdates = { [weak self] in self?.checkInvokeAIUpdates() }
        statusBarController.onCheckUpdates = { [weak self] in self?.checkForUpdates() }
        statusBarController.onOpenPendingUpdate = { [weak self] target in self?.openPendingUpdate(target: target) }
        statusBarController.onShowAbout = { [weak self] in self?.showAbout() }
        statusBarController.onQuit = { NSApp.terminate(nil) }

        logSubscriptionId = logBuffer.subscribe { [weak self, logPresentation, invokeUpdater] chunk in
            logPresentation.consume(chunk, installing: invokeUpdater.isUpdating) { [weak self] update in
                guard let self else { return }
                if let stage = update.stage, stage.installing ? self.invokeUpdater.isUpdating : self.state == .starting {
                    self.mainWindowController.updateStartingProgress(percent: stage.percent, stageText: stage.text, rawLog: stage.line)
                }
                guard self.state.isHealthy else { return }
                if let warning = update.warning { self.presentPerformanceWarning(warning) }
                if let step = update.step, case .busy = self.queueState {
                    self.statusBarController.updateStep(step)
                }
            }
        }
    }

    func makeConsole() -> ConsoleWindowController {
        let consoleWindowController = ConsoleWindowController(logBuffer: logBuffer)
        consoleWindowController.onBecameVisible = { [weak self, weak consoleWindowController] in
            guard let self else { return }
            consoleWindowController?.updateState(self.state)
            self.refreshResourceMetrics(force: true)
        }
        consoleWindowController.onOpenMainWindow = { [weak self] in self?.showMainWindow() }
        consoleWindowController.onOpenTerminal = { [weak self] in self?.openTerminal() }
        consoleWindowController.onToggleService = { [weak self] in self?.toggleService() }
        consoleWindowController.onRestartService = { [weak self] in self?.restartService() }
        consoleWindowController.onCopyDiagnostics = { [weak self] in self?.copyDiagnosticsReport() }
        return consoleWindowController
    }

    func makePreferences() -> PreferencesWindowController {
        let preferencesWindowController = PreferencesWindowController()
        preferencesWindowController.canModifyInstallation = { [weak self] in
            guard let self else { return false }
            return !self.operationInFlight && !self.invokeUpdater.isUpdating
        }
        preferencesWindowController.onShowAbout = { [weak self] in
            self?.showAbout()
        }
        preferencesWindowController.onHardReloadWebUI = { [weak self] in
            self?.mainWindowController.hardReload()
        }
        preferencesWindowController.isBackendActiveProvider = { [weak self] in
            self?.state.isActive ?? false
        }

        preferencesWindowController.onSettingsChanged = { [weak self] needsRestart in
            guard let self = self else { return }
            let cfg = ConfigStore.shared
            self.mainWindowController.setWebInspectorEnabled(cfg.webInspectorEnabled)
            self.mainWindowController.applyTitlebarStyle()
            self.systemEvents.setGlobalHotkeyEnabled(cfg.globalHotkeyEnabled)
            self.logBuffer.updateLogFilePath(cfg.logFilePath)
            self.syncPowerAssertion()
            self.updateScheduler.handleSettingsChanged()
            self.rebuildMenusAndLocalization()
            self.syncUIWithState()
            if needsRestart && self.state.isActive {
                self.promptGentleRestartAfterSettingsChange()
            }
        }
        return preferencesWindowController
    }
}
