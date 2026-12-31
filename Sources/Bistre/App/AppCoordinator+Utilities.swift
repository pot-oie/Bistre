import BistreCore
import Cocoa

extension AppCoordinator {
    @objc func openOutputsDirectory() {
        let root = active.root
        let ticket = runtime?.id
        DispatchQueue.global(qos: .userInitiated).async { [weak self, runningOutputs] in
            let path = runningOutputs ?? RuntimeSession.outputPath(root: root,
                values: (try? EngineSettings.load(root).values) ?? [:], environment: ProcessInfo.processInfo.environment)
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            DispatchQueue.main.async {
                guard let self, self.runtime?.id == ticket, self.active.root == root else { return }
                NSWorkspace.shared.open(folder)
            }
        }
    }

    @objc func copyLANURL() {
        guard let ip = NetworkDiagnostics.localLANIPAddress() else {
            NSSound.beep()
            return
        }
        let urlString = "http://\(ip):\(active.port)"
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(urlString, forType: .string)
        logBuffer.appendSystem("已复制局域网访问地址：\(urlString)")
    }

    @objc func copyDiagnosticsReport() {
        let session = active
        let pid = processManager.managedPID
        let held = powerAssertion.isActive
        DispatchQueue.global(qos: .userInitiated).async { [state, logBuffer] in
            let report = DiagnosticsReportBuilder.build(serviceState: state, managedPID: pid,
                                                        caffeinateActive: held, session: session)
            DispatchQueue.main.async {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(report, forType: .string)
                logBuffer.appendSystem("已复制诊断报告到剪贴板。")
            }
        }
    }
}
