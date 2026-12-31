import Foundation
import Darwin

public final class BackendProcessManager {
    private let logBuffer: LogRingBuffer
    private let stateLock = NSLock()
    private struct Child {
        let pid: pid_t
        let sessionID: UUID
        let reader: LogPipe
        let source: DispatchSourceProcess
        var stopping = false
        var exited = false
    }
    private var child: Child?
    public var onUnexpectedExit: ((UUID, Int32) -> Void)?

    public var managedPID: Int32? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return child?.pid
    }

    public init(logBuffer: LogRingBuffer) { self.logBuffer = logBuffer }

    /// Call start and stop on the lifecycle queue. Set the group before exec.
    public func start(_ session: RuntimeSession) throws {
        guard managedPID == nil else { throw SettingsFailure("InvokeAI is still running.") }
        guard FileManager.default.isExecutableFile(atPath: session.bin) else {
            throw SettingsFailure(L10n.t("未找到可执行文件：\(session.bin)", "Executable not found: \(session.bin)"))
        }
        guard !session.arguments.contains(where: { $0 == "--root" || $0.hasPrefix("--root=") }) else {
            throw SettingsFailure(L10n.t("请在目录设置中指定根目录。", "Set the root directory in Settings."))
        }
        var env = ProcessInfo.processInfo.environment
        env["PYTHONUNBUFFERED"] = "1"
        env["NO_COLOR"] = "1"
        env["FORCE_COLOR"] = "0"
        env["TERM"] = "dumb"
        env["INVOKEAI_HOST"] = session.bindHost
        env["INVOKEAI_PORT"] = String(session.port)
        env["PATH"] = "\(session.root)/.venv/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env.merge(session.environment) { _, new in new }
        let pipe = Pipe()
        let reader = try LogPipe(pipe, buffer: logBuffer)
        let args = [session.bin, "--root", session.root] + session.arguments
        let pid = try spawn(args, env: env, directory: session.root, pipe: pipe)
        try? pipe.fileHandleForWriting.close()
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .global(qos: .utility))
        stateLock.lock()
        child = Child(pid: pid, sessionID: session.id, reader: reader, source: source)
        stateLock.unlock()
        source.setEventHandler { [weak self] in self?.reap(pid: pid, sessionID: session.id) }
        source.resume()
        logBuffer.appendSystem("进程已启动 (PID \(pid), \(session.bindHost):\(session.port))，等待 API 就绪…")
    }

    private func spawn(_ args: [String], env: [String: String], directory: String, pipe: Pipe) throws -> pid_t {
        func check(_ code: Int32) throws {
            if code != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
        }
        var attr: posix_spawnattr_t?
        var actions: posix_spawn_file_actions_t?
        try check(posix_spawnattr_init(&attr))
        defer { posix_spawnattr_destroy(&attr) }
        try check(posix_spawn_file_actions_init(&actions))
        defer { posix_spawn_file_actions_destroy(&actions) }
        try check(posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT)))
        try check(posix_spawnattr_setpgroup(&attr, 0))
        try check(posix_spawn_file_actions_addchdir_np(&actions, directory))
        try check(posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0))
        for fd in [STDOUT_FILENO, STDERR_FILENO] {
            try check(posix_spawn_file_actions_adddup2(&actions, pipe.fileHandleForWriting.fileDescriptor, fd))
        }
        var argv = args.map { strdup($0) } + [nil]
        var envp = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        guard !argv.dropLast().contains(nil), !envp.dropLast().contains(nil) else { throw POSIXError(.ENOMEM) }
        var pid: pid_t = 0
        try check(posix_spawn(&pid, args[0], &actions, &attr, &argv, &envp))
        return pid
    }

    private func reap(pid: pid_t, sessionID: UUID) {
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
        stateLock.lock()
        guard let current = child, current.sessionID == sessionID else { stateLock.unlock(); return }
        stateLock.unlock()
        current.source.cancel()
        current.reader.finish()
        stateLock.lock()
        guard child?.sessionID == sessionID else { stateLock.unlock(); return }
        child?.exited = true
        let unexpected = child?.stopping == false
        stateLock.unlock()
        if unexpected {
            let signal = status & 0x7f
            let code = signal == 0 ? (status >> 8) & 0xff : signal
            DispatchQueue.main.async { [weak self] in self?.onUnexpectedExit?(sessionID, code) }
        }
    }

    /// Never signal the application's own group or a group not created by this manager.
    public func stopSync() throws {
        stateLock.lock()
        guard let current = child else { stateLock.unlock(); return }
        child?.stopping = true
        stateLock.unlock()
        defer {
            stateLock.lock()
            if child?.sessionID == current.sessionID { child?.stopping = false }
            stateLock.unlock()
        }
        let pid = current.pid
        guard pid > 1, pid != getpgrp() else { throw ExternalService.unverified }
        func finished() -> Bool {
            stateLock.lock()
            let reaped = child?.exited == true
            stateLock.unlock()
            return reaped && killpg(pid, 0) == -1 && errno == ESRCH
        }
        for (signal, seconds) in [(SIGTERM, 5), (SIGKILL, 1)] {
            if finished() { break }
            if killpg(pid, signal) != 0 && errno != ESRCH { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            let deadline = DispatchTime.now() + .seconds(seconds)
            while !finished() && DispatchTime.now() < deadline { Thread.sleep(forTimeInterval: 0.08) }
        }
        guard finished() else {
            throw SettingsFailure(L10n.t("进程组未完全退出，已中止操作。", "Process group is still active. Operation stopped."))
        }
        stateLock.lock()
        if child?.sessionID == current.sessionID { child = nil }
        stateLock.unlock()
        logBuffer.appendSystem("InvokeAI 进程组已退出。")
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
