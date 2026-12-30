import Foundation
import Darwin

final class BackendProcessManager {
    private let logBuffer: LogRingBuffer
    private var process: Process?
    private var processGroupId: pid_t = 0
    private var outputPipe: Pipe?
    private var intentionalStop = false

    var onUnexpectedExit: ((Int32) -> Void)?
    var onProcessStopped: (() -> Void)?

    var isManagedProcessRunning: Bool {
        process?.isRunning == true
    }

    var managedPID: Int32? {
        guard let p = process, p.isRunning else { return nil }
        return p.processIdentifier
    }

    init(logBuffer: LogRingBuffer) {
        self.logBuffer = logBuffer
    }

    func start() throws {
        guard process?.isRunning != true else { return }

        let config = ConfigStore.shared
        let binPath = config.invokeBinPath
        guard FileManager.default.isExecutableFile(atPath: binPath) else {
            let msg = "未找到可执行文件：\(binPath)"
            logBuffer.appendSystem(msg)
            throw NSError(domain: "dev.bistre.app", code: 1, userInfo: [NSLocalizedDescriptionKey: msg])
        }

        intentionalStop = false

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
            let wasIntentional = self.intentionalStop

            DispatchQueue.main.async {
                self.process = nil
                self.processGroupId = 0
                self.outputPipe = nil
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
        if setpgid(childPid, childPid) == 0 {
            self.processGroupId = childPid
        } else {
            self.processGroupId = 0
        }

        self.process = proc
        self.outputPipe = pipe
        logBuffer.appendSystem("进程已启动 (PID \(childPid))，等待 API 健康检查就绪…")
    }

    /// Synchronously stops the managed process group (and optionally any external invokeai-web matching this root).
    func stopSync(includeExternal: Bool = true, timeoutSeconds: TimeInterval = 5.0) {
        intentionalStop = true

        if let proc = process, proc.isRunning {
            let pid = proc.processIdentifier
            let pgid = processGroupId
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

            outputPipe?.fileHandleForReading.readabilityHandler = nil
            process = nil
            processGroupId = 0
            outputPipe = nil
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
}
