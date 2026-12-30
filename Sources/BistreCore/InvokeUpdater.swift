import Foundation

public struct InvokeVersionCheckResult {
    public let localVersion: String?
    public let latestVersion: String?
    public let sourceLabel: String
    public let errorMessage: String?

    public init(localVersion: String?, latestVersion: String?, sourceLabel: String, errorMessage: String?) {
        self.localVersion = localVersion
        self.latestVersion = latestVersion
        self.sourceLabel = sourceLabel
        self.errorMessage = errorMessage
    }

    public var hasUpdate: Bool {
        guard let latest = latestVersion else { return false }
        guard let local = localVersion else { return true }
        return SemVer.isVersion(latest, newerThan: local)
    }

    public var releaseNotesURL: URL {
        if let latest = latestVersion {
            return URL(string: "https://github.com/invoke-ai/InvokeAI/releases/tag/v\(latest)")
                ?? URL(string: "https://github.com/invoke-ai/InvokeAI/releases")!
        }
        return URL(string: "https://github.com/invoke-ai/InvokeAI/releases")!
    }
}

public enum InvokeTaskOutcome {
    case succeeded
    case cancelled
    case failed
}

/// Manages InvokeAI version detection (via PyPI / configured mirror, avoiding GitHub API rate limits),
/// pre-upgrade SQLite database backup, and live-logged installs/upgrades via `uv` or `pip`.
public final class InvokeUpdater {
    private let logBuffer: LogRingBuffer
    private let session: URLSession
    private let processLock = NSLock()
    private var activeProcess: Process?
    private var cancelledFlag = false
    private var _isUpdating = false

    public var isUpdating: Bool {
        processLock.lock()
        defer { processLock.unlock() }
        return _isUpdating
    }

    public init(logBuffer: LogRingBuffer) {
        self.logBuffer = logBuffer
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 12.0
        cfg.timeoutIntervalForResource = 20.0
        self.session = URLSession(configuration: cfg)
    }

    public func cancelCurrentTask() {
        processLock.lock()
        cancelledFlag = true
        let proc = activeProcess
        processLock.unlock()

        if let proc = proc, proc.isRunning {
            logBuffer.appendSystem("正在取消当前任务（已下载的依赖包缓存将保留，随时可续装）…")
            proc.terminate()
        }
    }

    private func beginTaskIfIdle() -> Bool {
        processLock.lock()
        defer { processLock.unlock() }
        guard !_isUpdating else { return false }
        _isUpdating = true
        cancelledFlag = false
        return true
    }

    private var isCancelled: Bool {
        processLock.lock()
        defer { processLock.unlock() }
        return cancelledFlag
    }

    // MARK: - Version Detection (PyPI JSON / Mirror Simple API — zero GitHub API dependency)
    public func checkLatestVersion(
        runningVersion: String?,
        completion: @escaping (InvokeVersionCheckResult) -> Void
    ) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let local = runningVersion ?? self.detectLocalInstalledVersion()
            let mirrorURL = ConfigStore.shared.effectivePyPIIndexURL

            if let mirror = mirrorURL {
                let sourceLabel = ConfigStore.shared.pypiMirrorPreset == .custom
                    ? mirror
                    : ConfigStore.shared.pypiMirrorPreset.displayName
                self.fetchLatestFromSimpleIndex(baseIndexURL: mirror) { [weak self] version in
                    if let version = version {
                        DispatchQueue.main.async {
                            completion(InvokeVersionCheckResult(
                                localVersion: local,
                                latestVersion: version,
                                sourceLabel: sourceLabel,
                                errorMessage: nil
                            ))
                        }
                    } else {
                        // Mirror simple index failed — fallback to official PyPI JSON API (Fastly CDN)
                        self?.fetchLatestFromPyPIJSON { pypiVersion, errMsg in
                            DispatchQueue.main.async {
                                completion(InvokeVersionCheckResult(
                                    localVersion: local,
                                    latestVersion: pypiVersion,
                                    sourceLabel: pypiVersion != nil ? "PyPI (pypi.org)" : sourceLabel,
                                    errorMessage: pypiVersion == nil ? errMsg : nil
                                ))
                            }
                        }
                    }
                }
            } else {
                self.fetchLatestFromPyPIJSON { [weak self] pypiVersion, errMsg in
                    if let pypiVersion = pypiVersion {
                        DispatchQueue.main.async {
                            completion(InvokeVersionCheckResult(
                                localVersion: local,
                                latestVersion: pypiVersion,
                                sourceLabel: "PyPI (pypi.org)",
                                errorMessage: nil
                            ))
                        }
                    } else {
                        // Fallback to GitHub web redirect (not api.github.com — avoids 60/h anonymous limit)
                        self?.fetchLatestFromGitHubRedirect { ghVersion in
                            DispatchQueue.main.async {
                                completion(InvokeVersionCheckResult(
                                    localVersion: local,
                                    latestVersion: ghVersion,
                                    sourceLabel: ghVersion != nil ? "GitHub Releases" : "PyPI (pypi.org)",
                                    errorMessage: ghVersion == nil ? errMsg : nil
                                ))
                            }
                        }
                    }
                }
            }
        }
    }

    private func detectLocalInstalledVersion() -> String? {
        let pythonPath = "\(ConfigStore.shared.venvPath)/bin/python"
        guard FileManager.default.isExecutableFile(atPath: pythonPath) else { return nil }

        let task = Process()
        task.executableURL = URL(fileURLWithPath: pythonPath)
        task.arguments = ["-c", "import importlib.metadata; print(importlib.metadata.version('invokeai'))"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()

        do {
            try task.run()
        } catch {
            return nil
        }
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { return nil }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let out = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (out?.isEmpty == false) ? out : nil
    }

    private func fetchLatestFromPyPIJSON(completion: @escaping (String?, String?) -> Void) {
        guard let url = URL(string: "https://pypi.org/pypi/invokeai/json") else {
            completion(nil, "Invalid PyPI URL")
            return
        }
        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("Bistre-macOS", forHTTPHeaderField: "User-Agent")
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        session.dataTask(with: req) { data, response, error in
            if let error = error {
                completion(nil, error.localizedDescription)
                return
            }
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let data = data,
                  let version = Self.parsePyPIJSONVersion(from: data) else {
                completion(nil, L10n.t("无法解析 PyPI 返回的版本信息。", "Failed to parse PyPI version metadata."))
                return
            }
            completion(version, nil)
        }.resume()
    }

    /// Queries a PEP 503 Simple index (`<mirror>/invokeai/`) and extracts the highest stable version.
    private func fetchLatestFromSimpleIndex(baseIndexURL: String, completion: @escaping (String?) -> Void) {
        let trimmed = baseIndexURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(trimmed)/invokeai/") else {
            completion(nil)
            return
        }
        var req = URLRequest(url: url)
        req.setValue("Bistre-macOS", forHTTPHeaderField: "User-Agent")
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData

        session.dataTask(with: req) { data, response, error in
            guard error == nil,
                  let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let data = data,
                  let html = String(data: data, encoding: .utf8) else {
                completion(nil)
                return
            }
            completion(Self.extractHighestStableVersion(fromSimpleHTML: html))
        }.resume()
    }

    /// Fallback via `github.com/.../releases/latest` redirect (web route, not subject to api.github.com 60/h limit).
    private func fetchLatestFromGitHubRedirect(completion: @escaping (String?) -> Void) {
        guard let url = URL(string: "https://github.com/invoke-ai/InvokeAI/releases/latest") else {
            completion(nil)
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.setValue("Bistre-macOS", forHTTPHeaderField: "User-Agent")

        session.dataTask(with: req) { _, response, error in
            guard error == nil, let finalURL = response?.url?.absoluteString else {
                completion(nil)
                return
            }
            completion(Self.extractTagVersion(fromGitHubRedirectURL: finalURL))
        }.resume()
    }

    // MARK: - Pure Parsers & Classifiers
    public static func parsePyPIJSONVersion(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let info = json["info"] as? [String: Any],
              let version = info["version"] as? String else {
            return nil
        }
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public static func extractTagVersion(fromGitHubRedirectURL finalURL: String) -> String? {
        guard let range = finalURL.range(of: "/releases/tag/") else { return nil }
        let rawTag = String(finalURL[range.upperBound...])
            .split(whereSeparator: { $0 == "?" || $0 == "#" }).first
            .map(String.init) ?? ""
        let cleaned = rawTag.trimmingCharacters(in: CharacterSet(charactersIn: "vV /"))
        guard !cleaned.isEmpty, cleaned.lowercased() != "latest" else { return nil }
        return cleaned
    }

    public static func extractHighestStableVersion(fromSimpleHTML html: String) -> String? {
        // Matches invokeai-5.12.0-py3-none-any.whl or invokeai-5.12.0.tar.gz (stable numeric X.Y.Z only)
        let pattern = #"invokeai-(\d+\.\d+(?:\.\d+)?)(?:-py\d|\.tar\.gz)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let nsRange = NSRange(html.startIndex..<html.endIndex, in: html)
        let matches = regex.matches(in: html, options: [], range: nsRange)

        var best: String?
        for match in matches {
            guard match.numberOfRanges >= 2,
                  let range = Range(match.range(at: 1), in: html) else { continue }
            let candidate = String(html[range])
            if let currentBest = best {
                if SemVer.isVersion(candidate, newerThan: currentBest) {
                    best = candidate
                }
            } else {
                best = candidate
            }
        }
        return best
    }

    public static func classifyProgress(for text: String) -> (Int, String?) {
        let lower = text.lowercased()
        if text.contains("安装成功") || text.contains("已成功更新") || lower.contains("successfully installed") || lower.contains("installed ") {
            return (94, L10n.t("安装完成，正在准备启动 InvokeAI…", "Install complete, starting InvokeAI…"))
        }
        if lower.contains("installing collected") || lower.contains("building wheel") || lower.contains("prepared ") {
            return (78, L10n.t("正在安装与配置依赖包…", "Installing & configuring packages…"))
        }
        if lower.contains("downloading") || lower.contains("fetching") || lower.contains("using cached") {
            return (56, L10n.t("正在下载 InvokeAI 与依赖包…", "Downloading InvokeAI & dependencies…"))
        }
        if lower.contains("resolved ") || lower.contains("collecting ") || lower.contains("resolving") {
            return (36, L10n.t("正在解析依赖关系…", "Resolving dependencies…"))
        }
        if text.contains("虚拟环境") || lower.contains("creating virtual environment") || lower.contains("using cpython") {
            return (22, L10n.t("正在准备 Python 3.12 虚拟环境…", "Preparing Python 3.12 virtual environment…"))
        }
        return (18, nil)
    }

    // MARK: - Pre-Upgrade DB Backup & Upgrade Execution
    public func upgradeInvokeAI(
        currentVersion: String?,
        targetVersion: String?,
        completion: @escaping (InvokeTaskOutcome, String?) -> Void
    ) {
        guard beginTaskIfIdle() else {
            completion(.failed, L10n.t("已有更新任务正在进行中。", "An update is already in progress."))
            return
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let cfg = ConfigStore.shared
            let pythonPath = "\(cfg.venvPath)/bin/python"

            guard FileManager.default.isExecutableFile(atPath: pythonPath) else {
                let msg = L10n.t("未找到虚拟环境 Python：\(pythonPath)", "Python executable not found: \(pythonPath)")
                self.finish(outcome: .failed, message: msg, completion: completion)
                return
            }

            // 1. Backup databases/invokeai.db before upgrading
            self.backupDatabaseIfPresent(invokeRoot: cfg.invokeRoot, oldVersion: currentVersion ?? "unknown")

            // 2. Choose `uv` if available, else fallback to `.venv/bin/python -m pip`
            let uvPath = self.findUVExecutable(venvPath: cfg.venvPath)
            let executable: String
            var args: [String] = []
            if let uv = uvPath {
                executable = uv
                args = ["pip", "install", "--python", pythonPath, "--upgrade", "invokeai"]
                if let mirror = cfg.effectivePyPIIndexURL {
                    args.append(contentsOf: ["--index-url", mirror])
                }
                self.logBuffer.appendSystem("使用 uv 升级 InvokeAI\(targetVersion.map { "至 v\($0)" } ?? "")…")
            } else {
                executable = pythonPath
                args = ["-m", "pip", "install", "--upgrade", "invokeai"]
                if let mirror = cfg.effectivePyPIIndexURL {
                    args.append(contentsOf: ["--index-url", mirror])
                }
                self.logBuffer.appendSystem("使用 pip 升级 InvokeAI\(targetVersion.map { "至 v\($0)" } ?? "")…")
            }
            if let mirror = cfg.effectivePyPIIndexURL {
                self.logBuffer.appendSystem("PyPI 镜像源：\(mirror)")
            }

            let env = self.buildPackageManagerEnv(venvDir: cfg.venvPath)
            let exitCode = self.runStreamingProcess(
                executable: executable,
                arguments: args,
                cwd: cfg.invokeRoot,
                env: env
            )

            if self.isCancelled {
                let msg = L10n.t(
                    "已取消 InvokeAI 更新。已下载的依赖包缓存已保留，下次点击更新将自动续传。",
                    "InvokeAI update cancelled. Downloaded package cache is preserved for instant resume."
                )
                self.logBuffer.appendSystem(msg)
                self.finish(outcome: .cancelled, message: msg, completion: completion)
                return
            }

            if exitCode == 0 {
                let newVersion = self.detectLocalInstalledVersion() ?? targetVersion ?? ""
                let msg = newVersion.isEmpty
                    ? L10n.t("InvokeAI 更新完成。", "InvokeAI upgrade completed.")
                    : L10n.t("InvokeAI 已成功更新至 v\(newVersion)。", "InvokeAI upgraded to v\(newVersion).")
                self.logBuffer.appendSystem(msg)
                self.finish(outcome: .succeeded, message: msg, completion: completion)
            } else {
                let msg = L10n.t(
                    "InvokeAI 更新失败 (exit code: \(exitCode))。已下载的依赖包已保留缓存，可切换镜像后重试。",
                    "InvokeAI upgrade failed (exit code: \(exitCode)). Cached packages are preserved; retry anytime."
                )
                self.logBuffer.appendSystem(msg)
                self.finish(outcome: .failed, message: msg, completion: completion)
            }
        }
    }

    private func finish(outcome: InvokeTaskOutcome, message: String?, completion: @escaping (InvokeTaskOutcome, String?) -> Void) {
        processLock.lock()
        _isUpdating = false
        processLock.unlock()

        DispatchQueue.main.async {
            completion(outcome, message)
        }
    }

    private func buildPackageManagerEnv(venvDir: String) -> [String: String] {
        let cfg = ConfigStore.shared
        var env = ProcessInfo.processInfo.environment
        env["PYTHONUNBUFFERED"] = "1"
        env["NO_COLOR"] = "1"
        env["FORCE_COLOR"] = "0"
        // Resilient network timeouts & retries for large PyTorch/diffusers wheels
        env["UV_HTTP_TIMEOUT"] = "120"
        env["PIP_DEFAULT_TIMEOUT"] = "120"
        env["PIP_RETRIES"] = "5"
        env["PATH"] = "\(venvDir)/bin:/opt/homebrew/bin:/usr/local/bin:\(NSHomeDirectory())/.local/bin:\(NSHomeDirectory())/.cargo/bin:/usr/bin:/bin"
        for (k, v) in cfg.mirrorEnvironmentVariables() {
            env[k] = v
        }
        return env
    }

    // MARK: - Fresh Installation from Onboarding (Supports Venv & Cache Resume)
    public func installInvokeAI(
        into targetRoot: String,
        completion: @escaping (InvokeTaskOutcome, String?) -> Void
    ) {
        guard beginTaskIfIdle() else {
            completion(.failed, L10n.t("已有安装或更新任务正在进行中。", "An install or update task is already running."))
            return
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let fm = FileManager.default
            let cfg = ConfigStore.shared
            let venvDir = "\(targetRoot)/.venv"
            let venvPython = "\(venvDir)/bin/python"
            let invokeBin = "\(venvDir)/bin/invokeai-web"

            do {
                if !fm.fileExists(atPath: targetRoot) {
                    try fm.createDirectory(atPath: targetRoot, withIntermediateDirectories: true)
                }
            } catch {
                let msg = L10n.t("无法创建安装目录：\(error.localizedDescription)", "Could not create directory: \(error.localizedDescription)")
                self.logBuffer.appendSystem(msg)
                self.finish(outcome: .failed, message: msg, completion: completion)
                return
            }

            let env = self.buildPackageManagerEnv(venvDir: venvDir)
            let mirrorURL = cfg.effectivePyPIIndexURL
            let hasExistingVenv = fm.isExecutableFile(atPath: venvPython)

            self.logBuffer.appendSystem("开始安装 InvokeAI 至：\(targetRoot)")
            if let mirror = mirrorURL {
                self.logBuffer.appendSystem("已启用 PyPI 镜像源：\(mirror)")
            }
            if let hf = cfg.effectiveHFEndpoint {
                self.logBuffer.appendSystem("已启用模型镜像 (HF_ENDPOINT)：\(hf)")
            }

            if let uvPath = self.findUVExecutable(venvPath: venvDir) {
                if hasExistingVenv {
                    self.logBuffer.appendSystem("[Resume] 检测到已有 .venv 虚拟环境，跳过创建并复用已下载缓存继续安装…")
                } else {
                    self.logBuffer.appendSystem("检测到 uv (\(uvPath))，正在创建 Python 3.12 虚拟环境…")
                    let venvCode = self.runStreamingProcess(
                        executable: uvPath,
                        arguments: ["venv", "--python", "3.12", venvDir],
                        cwd: targetRoot,
                        env: env
                    )
                    if self.isCancelled {
                        let msg = L10n.t("已取消安装，已下载内容已保留在本地缓存，可随时继续。", "Install cancelled. Downloaded files are cached for resume.")
                        self.logBuffer.appendSystem(msg)
                        self.finish(outcome: .cancelled, message: msg, completion: completion)
                        return
                    }
                    guard venvCode == 0 else {
                        let msg = L10n.t(
                            "创建 Python 3.12 虚拟环境失败 (exit code: \(venvCode))，请查看实时日志。",
                            "Failed to create Python 3.12 venv (exit code: \(venvCode)). Check Live Logs."
                        )
                        self.logBuffer.appendSystem(msg)
                        self.finish(outcome: .failed, message: msg, completion: completion)
                        return
                    }
                }

                self.logBuffer.appendSystem("虚拟环境就绪，正在通过 uv 安装 invokeai（自动复用本地 wheel 缓存）…")
                var installArgs = ["pip", "install", "--python", venvPython, "invokeai"]
                if let mirror = mirrorURL {
                    installArgs.append(contentsOf: ["--index-url", mirror])
                }
                let installCode = self.runStreamingProcess(
                    executable: uvPath,
                    arguments: installArgs,
                    cwd: targetRoot,
                    env: env
                )
                if self.isCancelled {
                    let msg = L10n.t("已取消安装。已创建的 .venv 与已下载的依赖包均已保留缓存，点击「继续安装」可自动跳过已完成部分。", "Install cancelled. Your .venv and downloaded packages are cached for resume.")
                    self.logBuffer.appendSystem(msg)
                    self.finish(outcome: .cancelled, message: msg, completion: completion)
                    return
                }
                guard installCode == 0 else {
                    let msg = L10n.t(
                        "通过 uv 安装 InvokeAI 失败 (exit code: \(installCode))。已下载的依赖包已保留缓存，可点击「继续安装」或切换 PyPI 镜像后重试。",
                        "Failed to install InvokeAI via uv (exit code: \(installCode)). Downloaded packages are cached—click Resume or switch PyPI mirror."
                    )
                    self.logBuffer.appendSystem(msg)
                    self.finish(outcome: .failed, message: msg, completion: completion)
                    return
                }
            } else if let sysPython = self.findSystemPython3() {
                if hasExistingVenv {
                    self.logBuffer.appendSystem("[Resume] 检测到已有 .venv 虚拟环境，跳过创建并复用 pip 缓存继续安装…")
                } else {
                    self.logBuffer.appendSystem("未检测到 uv，使用 \(sysPython) 创建虚拟环境（建议安装 uv 以获得更快体验）…")
                    let venvCode = self.runStreamingProcess(
                        executable: sysPython,
                        arguments: ["-m", "venv", venvDir],
                        cwd: targetRoot,
                        env: env
                    )
                    if self.isCancelled {
                        let msg = L10n.t("已取消安装，可随时重新继续。", "Install cancelled.")
                        self.logBuffer.appendSystem(msg)
                        self.finish(outcome: .cancelled, message: msg, completion: completion)
                        return
                    }
                    guard venvCode == 0 else {
                        let msg = L10n.t(
                            "创建虚拟环境失败 (exit code: \(venvCode))，建议先通过 Homebrew 安装 uv (brew install uv)。",
                            "Failed to create venv (exit code: \(venvCode)). Installing uv (brew install uv) is recommended."
                        )
                        self.logBuffer.appendSystem(msg)
                        self.finish(outcome: .failed, message: msg, completion: completion)
                        return
                    }
                }

                self.logBuffer.appendSystem("虚拟环境就绪，正在通过 pip 安装 invokeai（自动复用本地缓存）…")
                var installArgs = ["-m", "pip", "install", "invokeai"]
                if let mirror = mirrorURL {
                    installArgs.append(contentsOf: ["--index-url", mirror])
                }
                let installCode = self.runStreamingProcess(
                    executable: venvPython,
                    arguments: installArgs,
                    cwd: targetRoot,
                    env: env
                )
                if self.isCancelled {
                    let msg = L10n.t("已取消安装。已下载的依赖包已保留缓存，点击「继续安装」可自动续传。", "Install cancelled. Downloaded packages are cached for resume.")
                    self.logBuffer.appendSystem(msg)
                    self.finish(outcome: .cancelled, message: msg, completion: completion)
                    return
                }
                guard installCode == 0 else {
                    let msg = L10n.t(
                        "通过 pip 安装 InvokeAI 失败 (exit code: \(installCode))。已下载的依赖包已保留缓存，可点击「继续安装」或切换 PyPI 镜像后重试。",
                        "Failed to install InvokeAI via pip (exit code: \(installCode)). Downloaded packages are cached—click Resume or switch PyPI mirror."
                    )
                    self.logBuffer.appendSystem(msg)
                    self.finish(outcome: .failed, message: msg, completion: completion)
                    return
                }
            } else {
                let msg = L10n.t(
                    "未在本机找到 uv 或 Python 3。请先在终端运行 `brew install uv` 后重试一键安装。",
                    "Neither uv nor Python 3 was found. Please run `brew install uv` in Terminal and try again."
                )
                self.logBuffer.appendSystem(msg)
                self.finish(outcome: .failed, message: msg, completion: completion)
                return
            }

            guard fm.isExecutableFile(atPath: invokeBin) else {
                let msg = L10n.t(
                    "安装完成但未找到 \(invokeBin)，请查看实时日志确认安装详情。",
                    "Install finished but \(invokeBin) was not found. Check Live Logs."
                )
                self.logBuffer.appendSystem(msg)
                self.finish(outcome: .failed, message: msg, completion: completion)
                return
            }

            self.logBuffer.appendSystem("InvokeAI 安装成功，即将自动启动服务！")
            self.finish(
                outcome: .succeeded,
                message: L10n.t("InvokeAI 安装完成。", "InvokeAI installed successfully."),
                completion: completion
            )
        }
    }

    private func runStreamingProcess(
        executable: String,
        arguments: [String],
        cwd: String,
        env: [String: String]
    ) -> Int32 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        proc.currentDirectoryURL = URL(fileURLWithPath: cwd)
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let str = String(data: data, encoding: .utf8) else { return }
            self?.logBuffer.append(str)
        }

        processLock.lock()
        activeProcess = proc
        processLock.unlock()

        defer {
            pipe.fileHandleForReading.readabilityHandler = nil
            processLock.lock()
            if activeProcess === proc {
                activeProcess = nil
            }
            processLock.unlock()
        }

        do {
            try proc.run()
        } catch {
            logBuffer.appendSystem("进程启动失败：\(error.localizedDescription)")
            return -1
        }
        proc.waitUntilExit()
        return proc.terminationStatus
    }

    private func findSystemPython3() -> String? {
        let candidates = [
            "/opt/homebrew/bin/python3.12",
            "/usr/local/bin/python3.12",
            "/opt/homebrew/bin/python3.11",
            "/usr/local/bin/python3.11",
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func findUVExecutable(venvPath: String) -> String? {
        let candidates = [
            "\(venvPath)/bin/uv",
            "/opt/homebrew/bin/uv",
            "/usr/local/bin/uv",
            "\(NSHomeDirectory())/.local/bin/uv",
            "\(NSHomeDirectory())/.cargo/bin/uv"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private func backupDatabaseIfPresent(invokeRoot: String, oldVersion: String) {
        let fm = FileManager.default
        let dbPath = "\(invokeRoot)/databases/invokeai.db"
        guard fm.fileExists(atPath: dbPath) else { return }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let safeVer = oldVersion.replacingOccurrences(of: "/", with: "_")
        let backupPath = "\(invokeRoot)/databases/invokeai.db.bak-\(safeVer)-\(stamp)"

        do {
            try fm.copyItem(atPath: dbPath, toPath: backupPath)
            logBuffer.appendSystem("升级前已自动备份数据库：\(URL(fileURLWithPath: backupPath).lastPathComponent)")
        } catch {
            logBuffer.appendSystem("数据库备份跳过（\(error.localizedDescription)），继续执行升级…")
        }
    }
}
