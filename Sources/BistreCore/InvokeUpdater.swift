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
    let logBuffer: LogRingBuffer
    private let session: URLSession
    let processLock = NSLock()
    var activeProcess: Process?
    var cancelledFlag = false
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
        guard _isUpdating, !cancelledFlag else { processLock.unlock(); return }
        cancelledFlag = true
        let proc = activeProcess
        processLock.unlock()

        DispatchQueue.global(qos: .userInitiated).async { [logBuffer] in
            guard let proc, proc.isRunning else { return }
            logBuffer.appendSystem("正在取消当前任务（已下载的依赖包缓存将保留，随时可续装）…")
            proc.terminate()
        }
    }

    func beginTaskIfIdle() -> Bool {
        processLock.lock()
        defer { processLock.unlock() }
        guard !_isUpdating else { return false }
        _isUpdating = true
        cancelledFlag = false
        return true
    }

    var isCancelled: Bool {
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
                    ? URLComponents(string: mirror)?.host ?? "Custom"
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

    func detectLocalInstalledVersion(root: String = ConfigStore.shared.invokeRoot) -> String? {
        let pythonPath = "\(root)/.venv/bin/python"
        guard FileManager.default.isExecutableFile(atPath: pythonPath) else { return nil }

        let task = Process()
        task.executableURL = URL(fileURLWithPath: pythonPath)
        task.arguments = ["-I", "-c", "import importlib.metadata; print(importlib.metadata.version('invokeai'))"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice

        do {
            try task.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { return nil }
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
            return (94, L10n.t("正在核验安装结果…", "Verifying installation…"))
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
    /// Run off the main thread before interrupting a service and again before mutating its environment.
    public func validateUpgrade(root: String, current: String?, target: String) throws -> String {
        guard root == ConfigStore.shared.invokeRoot, Self.isStableRelease(target),
              supportsPython312(root + "/.venv/bin/python"),
              let installed = detectLocalInstalledVersion(root: root),
              current == nil || current == installed,
              SemVer.isVersion(target, newerThan: installed) else {
            throw SettingsFailure(L10n.t("请确认安装目录、Python 3.12 环境和当前版本，然后重新检查更新。",
                                         "Verify the directory, Python 3.12 and installed version, then check again."))
        }
        return installed
    }

    public func upgradeInvokeAI(
        currentVersion: String?,
        targetVersion: String,
        root: String,
        completion: @escaping (InvokeTaskOutcome, String?) -> Void
    ) {
        guard beginTaskIfIdle() else {
            completion(.failed, L10n.t("已有更新任务正在进行中。", "An update is already in progress."))
            return
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let cfg = ConfigStore.shared
            let venv = root + "/.venv"
            let pythonPath = venv + "/bin/python"
            do {
                let installed = try self.validateUpgrade(root: root, current: currentVersion, target: targetVersion)
                if let backup = try DatabaseBackup.create(root: root, version: installed,
                                                          cancelled: { self.isCancelled }) {
                    self.logBuffer.appendSystem("数据库已备份并校验：\(backup.lastPathComponent)")
                } else {
                    self.logBuffer.appendSystem("未发现默认数据库，跳过首次启动前的备份。")
                }
            } catch {
                self.logBuffer.appendSystem(error.localizedDescription)
                self.finish(outcome: self.isCancelled ? .cancelled : .failed,
                            message: self.isCancelled ? nil : error.localizedDescription, completion: completion)
                return
            }

            // 2. Choose `uv` if available, else fallback to `.venv/bin/python -m pip`
            let uvPath = self.findUVExecutable(venvPath: venv)
            let executable: String
            var args: [String] = []
            if let uv = uvPath {
                executable = uv
                args = ["pip", "install", "--python", pythonPath, "--upgrade", "invokeai==\(targetVersion)"]
                if let mirror = cfg.effectivePyPIIndexURL {
                    args.append(contentsOf: ["--index-url", mirror])
                }
                self.logBuffer.appendSystem("使用 uv 升级 InvokeAI 至 v\(targetVersion)…")
            } else {
                executable = pythonPath
                args = ["-m", "pip", "install", "--upgrade", "invokeai==\(targetVersion)"]
                if let mirror = cfg.effectivePyPIIndexURL {
                    args.append(contentsOf: ["--index-url", mirror])
                }
                self.logBuffer.appendSystem("使用 pip 升级 InvokeAI 至 v\(targetVersion)…")
            }
            if let mirror = cfg.effectivePyPIIndexURL {
                self.logBuffer.appendSystem("PyPI 镜像源：\(URLComponents(string: mirror)?.host ?? "Custom")")
            }

            let env = self.buildPackageManagerEnv(venvDir: venv)
            let exitCode = self.runStreamingProcess(
                executable: executable,
                arguments: args,
                cwd: root,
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
                guard let newVersion = self.detectLocalInstalledVersion(root: root), newVersion == targetVersion else {
                    self.finish(outcome: .failed, message: L10n.t("无法核实已安装的目标版本，请查看日志。", "Unable to verify installed version. Check Live Logs."), completion: completion)
                    return
                }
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

    static func isStableRelease(_ version: String) -> Bool {
        version.range(of: #"^[0-9]+\.[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression) != nil
    }

    func finish(outcome: InvokeTaskOutcome, message: String?, completion: @escaping (InvokeTaskOutcome, String?) -> Void) {
        DispatchQueue.main.async {
            self.processLock.lock()
            self._isUpdating = false
            self.processLock.unlock()
            completion(outcome, message)
        }
    }

    func buildPackageManagerEnv(venvDir: String) -> [String: String] {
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

}
