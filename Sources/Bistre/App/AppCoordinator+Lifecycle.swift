import BistreCore
import Cocoa

/// Entry points and state transitions run on the main queue. Blocking work is serialized off it.
extension AppCoordinator {
    enum StopIntent {
        case stop, restart, quit, upgrade(String?, String, String)
        var quitting: Bool { if case .quit = self { return true }; return false }
    }

    var canStart: Bool {
        runtime == nil && !operationInFlight && !invokeUpdater.isUpdating &&
        !hasPendingWrite && processManager.managedPID == nil
    }

    private func background<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            EngineSettings.io.async { continuation.resume(with: Result { try work() }) }
        }
    }

    @objc func startService() {
        guard canStart else { return }
        let endpoint = RuntimeSession()
        healthFailures = 0
        runtime = endpoint
        operationInFlight = true
        state = .starting
        mainWindowController.showStartingPage(status: L10n.t("正在检测本地 InvokeAI 服务…", "Checking local InvokeAI service…"))
        Task { @MainActor in
            defer { operationInFlight = false }
            do {
                if try await background({ HealthMonitor.isPortListening(host: endpoint.host, port: endpoint.port) }) {
                    let probe = await healthMonitor.probe(endpoint, verify: true)
                    guard probe.isHealthy else {
                        let occupant = try await background { NetworkDiagnostics.describePortOccupant(port: endpoint.port) }
                        runtime = nil
                        state = .portConflict(port: endpoint.port)
                        mainWindowController.showServicePage(
                            kind: .conflict, title: L10n.t("端口 \(endpoint.port) 已被占用", "Port \(endpoint.port) Is In Use"),
                            detail: L10n.t("无法确认该服务是 InvokeAI。请检查占用程序或更改端口。",
                                         "Could not verify InvokeAI. Check the listener or change the port.") + "\n" + (occupant ?? ""),
                            showPreferencesButton: true)
                        return
                    }
                    external = try await background { ExternalService.identify(endpoint) }
                    runningOutputs = try await background {
                        let values = (try? EngineSettings.load(endpoint.root).values) ?? [:]
                        return RuntimeSession.outputPath(root: endpoint.root, values: values, environment: ProcessInfo.processInfo.environment)
                    }
                    state = .externalAttached(version: probe.version)
                    queueState = .unknown(.unavailable)
                    mainWindowController.loadInvokeAppIfNeeded(at: endpoint.baseURL, force: true)
                    healthMonitor.start(endpoint, interval: 4.5, verified: true)
                    healthMonitor.poll()
                    return
                }

                let settings = try await background { () -> EngineSettings? in
                    guard FileManager.default.isExecutableFile(atPath: endpoint.bin) else { return nil }
                    return try EngineSettings.load(endpoint.root)
                }
                guard let settings else {
                    runtime = nil
                    state = .idle
                    mainWindowController.showOnboardingPage(currentPath: endpoint.root)
                    return
                }
                runningOutputs = RuntimeSession.outputPath(root: endpoint.root, values: settings.values, environment: ProcessInfo.processInfo.environment)
                let choice = MultiuserPromptFlow.promptIfNeededBeforeStart(settings: settings, allowLANAccess: endpoint.allowLAN)
                let multiuser = choice?.useMultiuser ?? (settings.values["multiuser"]?.lowercased() != "false")
                if endpoint.allowLAN && !multiuser {
                    MultiuserPromptFlow.warnIfLANWithSingleUser(values: ["multiuser": "false"])
                }
                let manager = processManager
                try await background {
                    let changes: [String: String?] = choice.map { ["multiuser": $0.useMultiuser ? "true" : "false"] } ?? [:]
                    _ = try settings.commit(root: endpoint.root, changes: changes)
                    try manager.start(endpoint)
                }
                if choice?.dontAskAgain == true { ConfigStore.shared.didDismissMultiuserPrompt = true }
                guard runtime?.id == endpoint.id, state == .starting else { return }
                healthMonitor.start(endpoint, interval: 1.5)
            } catch {
                runtime = nil
                state = .crashed(exitCode: -1)
                mainWindowController.showServicePage(title: L10n.t("无法启动 InvokeAI 后端", "Failed to Start InvokeAI"),
                                                   detail: error.localizedDescription, showPreferencesButton: true)
            }
        }
    }

    func handleHealthProbe(_ result: HealthProbeResult) {
        guard let runtime, state != .stopping else { return }
        if result.isHealthy {
            healthFailures = 0
            if let pid = processManager.managedPID {
                let justStarted = state == .starting
                state = .running(pid: pid, version: result.version)
                if justStarted { queueState = .unknown(.unavailable) }
            } else if case .externalAttached = state {
                state = .externalAttached(version: result.version)
            } else { return }
            mainWindowController.loadInvokeAppIfNeeded(at: runtime.baseURL)
        } else if state.isHealthy {
            healthFailures += 1
            guard healthFailures >= 2 else { return }
            handleQueueReading(.unknown(.unavailable))
            if case .externalAttached = state, healthFailures >= 3 {
                healthMonitor.stop()
                self.runtime = nil
                external = nil
                state = .idle
                mainWindowController.showServicePage(kind: .disconnected, title: L10n.t("外部服务已断开", "External Service Disconnected"),
                    detail: L10n.t("请检查服务后重试。", "Check the service and retry."), showPreferencesButton: true)
            }
        }
        refreshResourceMetrics()
    }

    func handleQueueReading(_ result: QueueReading) {
        guard state.isHealthy else { return }
        switch result {
        case .known(let status): handleQueueStatus(status)
        case .unknown(let issue):
            if issue == .unauthorized, let latest = workbenchQueue, Date().timeIntervalSince(latest.time) < 10 {
                handleQueueStatus(latest.status)
            } else {
                queueState = .unknown(issue)
                syncPowerAssertion()
            }
        }
    }

    func handleUnexpectedExit(id: UUID, code: Int32) {
        guard runtime?.id == id, state != .stopping else { return }
        healthMonitor.stop()
        state = .crashed(exitCode: code)
        let manager = processManager
        Task { @MainActor in
            do {
                try await background { try manager.stopSync() }
                guard runtime?.id == id else { return }
                runtime = nil
                let tail = logBuffer.tailLines(6).joined(separator: "\n")
                mainWindowController.showServicePage(
                    title: L10n.t("InvokeAI 后端异常退出 (Code \(code))", "InvokeAI Exited Unexpectedly (Code \(code))"),
                    detail: tail, showPreferencesButton: true)
            } catch { showOperationFailure(error) }
        }
    }

    @objc func stopService() { requestStop(.stop) }
    @objc func restartService() {
        if runtime == nil { startService() } else { requestStop(.restart) }
    }

    func confirmTerminationIfNeeded() -> NSApplication.TerminateReply {
        guard !operationInFlight, !invokeUpdater.isUpdating, !hasPendingWrite else {
            NSSound.beep()
            return .terminateCancel
        }
        guard runtime != nil else {
            operationInFlight = true
            logBuffer.finishWriting { NSApp.reply(toApplicationShouldTerminate: true) }
            return .terminateLater
        }
        requestStop(.quit)
        return .terminateLater
    }

    func requestStop(_ intent: StopIntent) {
        guard !operationInFlight, !invokeUpdater.isUpdating, !hasPendingWrite else {
            NSSound.beep()
            return
        }
        operationInFlight = true
        Task { @MainActor in
            var quit = false
            var restarting = false
            defer {
                if quit {
                    logBuffer.finishWriting { NSApp.reply(toApplicationShouldTerminate: true) }
                } else {
                    if !restarting { operationInFlight = false }
                    if intent.quitting { NSApp.reply(toApplicationShouldTerminate: false) }
                }
            }
            let endpoint = active
            let managed = processManager.managedPID != nil
            let attached = runtime != nil && !managed
            if case .upgrade(let current, let target, let root) = intent {
                guard root == endpoint.root, root == ConfigStore.shared.invokeRoot,
                      endpoint.port == ConfigStore.shared.port else {
                    showOperationFailure(SettingsFailure(L10n.t("请重启服务以应用新目录或端口，再检查更新。",
                                                              "Restart to apply the new root or port before updating.")))
                    return
                }
                let updater = invokeUpdater
                do {
                    _ = try await background {
                        try updater.validateUpgrade(root: root, current: current, target: target)
                    }
                } catch {
                    showOperationFailure(error)
                    return
                }
                guard (!managed && !attached) || runtime?.id == endpoint.id else { return }
            }
            if attached {
                let choice = confirmExternalStop(quitting: intent.quitting)
                if choice == .alertFirstButtonReturn && intent.quitting { quit = true; return }
                guard choice == .alertSecondButtonReturn else { return }
                guard external != nil else { showOperationFailure(ExternalService.unverified); return }
            }
            if runtime != nil && (!intent.quitting || ConfigStore.shared.smartQuitProtection) {
                let reading = await healthMonitor.readQueue(endpoint)
                guard runtime?.id == endpoint.id, confirmQueue(reading) else { return }
            }
            // Modal decisions run a nested event loop. An exit or disconnect can invalidate the session.
            guard (!managed && !attached) || runtime?.id == endpoint.id else { return }
            let previous = state
            healthMonitor.stop()
            state = .stopping
            let manager = processManager
            let listener = external
            do {
                try await background {
                    if managed { try manager.stopSync() }
                    else if attached, let listener { try listener.stop(endpoint) }
                    if HealthMonitor.isPortListening(host: endpoint.host, port: endpoint.port) {
                        throw SettingsFailure(L10n.t("原端口仍被占用，操作已停止。", "The port is still in use. Operation stopped."))
                    }
                }
            } catch {
                if manager.managedPID != nil || attached {
                    state = previous
                    healthMonitor.start(endpoint, interval: 4.5)
                    healthMonitor.poll()
                } else {
                    runtime = nil
                    state = .idle
                }
                showOperationFailure(error)
                return
            }
            runtime = nil
            external = nil
            healthFailures = 0
            state = .idle
            switch intent {
            case .quit: quit = true
            case .stop:
                mainWindowController.showServicePage(kind: .stopped, title: L10n.t("InvokeAI 已停止", "InvokeAI Stopped"),
                    detail: L10n.t("可随时重新启动服务。", "Restart the service whenever you need it."))
            case .restart:
                restarting = true
                operationInFlight = false
                startService()
            case .upgrade(let current, let target, let root):
                installFlow.runUpgrade(currentVersion: current, targetVersion: target, root: root)
            }
        }
    }

    private func confirmExternalStop(quitting: Bool) -> NSApplication.ModalResponse {
        let alert = NSAlert()
        alert.messageText = L10n.t("当前连接的是外部 InvokeAI", "Connected to External InvokeAI")
        alert.informativeText = L10n.t("继续会停止这个外部服务。", "Continuing will stop the external service.")
        alert.addButton(withTitle: quitting ? L10n.t("仅退出 Bistre", "Quit Bistre Only") : L10n.t("取消", "Cancel"))
        alert.addButton(withTitle: L10n.t("停止外部服务并继续", "Stop External Service and Continue"))
        if quitting { alert.addButton(withTitle: L10n.t("取消", "Cancel")) }
        return alert.runModal()
    }

    private func confirmQueue(_ reading: QueueReading) -> Bool {
        guard !reading.safeToStop else { return true }
        let alert = NSAlert()
        switch reading {
        case .known(let jobs):
            alert.messageText = L10n.t("仍有 \(jobs.inProgress) 项运行，\(jobs.pending) 项排队",
                                       "\(jobs.inProgress) active, \(jobs.pending) pending jobs")
        case .unknown(let issue): alert.messageText = issue.label
        }
        alert.informativeText = L10n.t("停止服务会中断尚未完成的任务。确定继续吗？",
                                      "Stopping the service interrupts unfinished jobs. Continue?")
        alert.addButton(withTitle: L10n.t("取消", "Cancel"))
        alert.addButton(withTitle: L10n.t("仍然停止并继续", "Stop and Continue"))
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func showOperationFailure(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = L10n.t("操作未完成", "Operation Incomplete")
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}
