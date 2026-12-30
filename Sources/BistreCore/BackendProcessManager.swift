import Foundation
import Darwin

public final class BackendProcessManager {
    private let logBuffer: LogRingBuffer
    private let stateLock = NSLock()
    private var process: Process?
    private var processGroupId: pid_t = 0
    private var outputPipe: Pipe?
    private var intentionalStop = false

    public var onUnexpectedExit: ((Int32) -> Void)?
    public var onProcessStopped: (() -> Void)?

    public var isManagedProcessRunning: Bool {
        stateLock.lock()
        let proc = process
        stateLock.unlock()
        return proc?.isRunning == true
    }

    public var managedPID: Int32? {
        stateLock.lock()
        let proc = process
        stateLock.unlock()
        guard let p = proc, p.isRunning else { return nil }
        return p.processIdentifier
    }

    public init(logBuffer: LogRingBuffer) {
        self.logBuffer = logBuffer
    }

    public func start() throws {
        guard !isManagedProcessRunning else { return }

        let config = ConfigStore.shared
        let binPath = config.invokeBinPath
        guard FileManager.default.isExecutableFile(atPath: binPath) else {
            let msg = "未找到可执行文件：\(binPath)"
            logBuffer.appendSystem(msg)
            throw NSError(domain: "dev.bistre.app", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
        }

        stateLock.lock()
        intentionalStop = false
        stateLock.unlock()

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binPath)
        var args = ["--root", config.invokeRoot]
        let extra = config.extraLaunchArgs
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        args.append(contentsOf: extra)
        proc.arguments = args
        proc.currentDirectoryURL = URL(fileURLWithPath: config.invokeRoot)

        var env = ProcessInfo.processInfo.environment
        env["PYTHONUNBUFFERED"] = "1"
        env["NO_COLOR"] = "1"
        env["FORCE_COLOR"] = "0"
        env["TERM"] = "dumb"
        env["INVOKEAI_HOST"] = config.bindHost
        env["INVOKEAI_PORT"] = String(config.port)
        env["PATH"] = "\(config.venvPath)/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        for (k, v) in config.mirrorEnvironmentVariables() {
            env[k] = v
        }
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let str = String(data: data, encoding: .utf8) else { return }
            self?.logBuffer.append(str)
        }

        proc.terminationHandler = { [weak self] terminated in
            guard let self = self else { return }
            pipe.fileHandleForReading.readabilityHandler = nil
            let code = terminated.terminationStatus

            self.stateLock.lock()
            let wasIntentional = self.intentionalStop
            if self.process === terminated {
                self.process = nil
                self.processGroupId = 0
                self.outputPipe = nil
            }
            self.stateLock.unlock()

            DispatchQueue.main.async {
                if wasIntentional {
                    self.logBuffer.appendSystem("后端服务已优雅停止 (exit code: \(code))")
                    self.onProcessStopped?()
                } else {
                    self.logBuffer.appendSystem("后端服务异常退出 (exit code: \(code))")
                    self.onUnexpectedExit?(code)
                }
            }
        }

        let hostNote = config.allowLANAccess ? "host 0.0.0.0 (LAN)" : "host \(config.host)"
        logBuffer.appendSystem("正在启动 invokeai-web (--root \(config.invokeRoot), \(hostNote), port \(config.port))…")
        try proc.run()

        // Put child into its own POSIX process group so killpg terminates all PyTorch/multiprocessing workers
        let childPid = proc.processIdentifier
        let pgid: pid_t = (setpgid(childPid, childPid) == 0) ? childPid : 0

        stateLock.lock()
        self.process = proc
        self.processGroupId = pgid
        self.outputPipe = pipe
        stateLock.unlock()

        logBuffer.appendSystem("进程已启动 (PID \(childPid))，等待 API 健康检查就绪…")
    }

    /// Synchronously stops the managed process group (and optionally any external invokeai-web matching this root).
    public func stopSync(includeExternal: Bool = true, timeoutSeconds: TimeInterval = 5.0) {
        stateLock.lock()
        intentionalStop = true
        let proc = process
        let pgid = processGroupId
        let pipe = outputPipe
        stateLock.unlock()

        if let proc = proc, proc.isRunning {
            let pid = proc.processIdentifier
            logBuffer.appendSystem("正在发送 SIGTERM 优雅停止进程 (PID \(pid))…")

            if pgid > 0 {
                killpg(pgid, SIGTERM)
            } else {
                proc.terminate()
            }

            let deadline = Date().addingTimeInterval(timeoutSeconds)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.1)
            }

            if proc.isRunning {
                logBuffer.appendSystem("优雅停止超时，发送 SIGKILL 强制回收进程组…")
                if pgid > 0 {
                    killpg(pgid, SIGKILL)
                } else {
                    kill(pid, SIGKILL)
                }
                Thread.sleep(forTimeInterval: 0.2)
            }

            pipe?.fileHandleForReading.readabilityHandler = nil
            stateLock.lock()
            if self.process === proc {
                self.process = nil
                self.processGroupId = 0
                self.outputPipe = nil
            }
            stateLock.unlock()
        }

        if includeExternal {
            terminateExternalProcesses()
        }
    }

    private func terminateExternalProcesses() {
        let binPath = ConfigStore.shared.invokeBinPath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        task.arguments = ["-TERM", "-f", binPath]
        try? task.run()
        task.waitUntilExit()
    }

    /// Maps backend startup log lines into coarse startup progress milestones.
    public static func classifyStartupProgress(for text: String) -> (Int, String?) {
        if text.contains("Invoke running on") {
            return (96, L10n.t("画布就绪，正在进入…", "Canvas ready, entering workspace…"))
        }
        if text.contains("Initializing database") || text.contains("Model cache") || text.contains("ModelInstallService") {
            return (78, L10n.t("正在加载数据库与模型缓存…", "Loading database & model cache…"))
        }
        if text.contains("Using torch device") || text.contains("Patchmatch") || text.contains("InvokeAI version") {
            return (48, L10n.t("正在初始化 MPS 图形引擎…", "Initializing MPS / PyTorch runtime…"))
        }
        return (22, nil)
    }
}
