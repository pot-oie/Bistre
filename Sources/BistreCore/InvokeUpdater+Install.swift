import Foundation

extension InvokeUpdater {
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

            if hasExistingVenv && !self.supportsPython312(venvPython) {
                self.finish(outcome: .failed, message: L10n.t("已有环境未使用 Python 3.12，请选择其他目录。", "Existing environment needs Python 3.12. Choose another directory."), completion: completion)
                return
            }
            self.logBuffer.appendSystem("开始安装 InvokeAI 至：\(targetRoot)")
            if let mirror = mirrorURL {
                self.logBuffer.appendSystem("已启用 PyPI 镜像源：\(URLComponents(string: mirror)?.host ?? "Custom")")
            }
            if let hf = cfg.effectiveHFEndpoint {
                self.logBuffer.appendSystem("已启用模型镜像 (HF_ENDPOINT)：\(URLComponents(string: hf)?.host ?? "Custom")")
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
            } else if let sysPython = hasExistingVenv ? venvPython : self.findSystemPython3() {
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
                    "未在本机找到 uv 或 Python 3.12。请先在终端运行 `brew install uv` 后重试一键安装。",
                    "Neither uv nor Python 3.12 was found. Please run `brew install uv` in Terminal and try again."
                )
                self.logBuffer.appendSystem(msg)
                self.finish(outcome: .failed, message: msg, completion: completion)
                return
            }

            guard fm.isExecutableFile(atPath: invokeBin), self.detectLocalInstalledVersion(root: targetRoot) != nil else {
                let msg = L10n.t(
                    "无法核实 InvokeAI 安装，请检查 \(invokeBin)，请查看实时日志确认安装详情。",
                    "Could not verify installation. Check \(invokeBin) and Live Logs."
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

    func runStreamingProcess(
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
        guard let reader = try? LogPipe(pipe, buffer: logBuffer) else {
            logBuffer.appendSystem("无法读取安装进程输出。")
            return -1
        }
        defer { reader.finish() }

        processLock.lock()
        guard !cancelledFlag else {
            processLock.unlock()
            return -1
        }
        activeProcess = proc
        processLock.unlock()

        defer {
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
        if isCancelled && proc.isRunning { proc.terminate() }
        proc.waitUntilExit()
        return proc.terminationStatus
    }

    private func findSystemPython3() -> String? {
        let candidates = [
            "/opt/homebrew/bin/python3.12",
            "/usr/local/bin/python3.12",
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3"
        ]
        return candidates.first(where: supportsPython312)
    }

    func supportsPython312(_ path: String) -> Bool {
        guard FileManager.default.isExecutableFile(atPath: path) else { return false }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = ["-I", "-S", "-c", "import sys; sys.exit(sys.version_info[:2] != (3, 12))"]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return false }
        task.waitUntilExit()
        return task.terminationStatus == 0
    }

    func findUVExecutable(venvPath: String) -> String? {
        let candidates = [
            "\(venvPath)/bin/uv",
            "/opt/homebrew/bin/uv",
            "/usr/local/bin/uv",
            "\(NSHomeDirectory())/.local/bin/uv",
            "\(NSHomeDirectory())/.cargo/bin/uv"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

}
