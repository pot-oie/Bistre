#if DEBUG
import BistreCore
import Cocoa

/// Preview the real views without constructing the production coordinator,
/// process manager, update scheduler, hotkey monitor or installation flows.
final class DevAppDelegate: NSObject, NSApplicationDelegate {
    private lazy var main = MainWebWindowController()
    private lazy var preferences = PreferencesWindowController()
    private lazy var console: ConsoleWindowController = {
        let logs = LogRingBuffer(logFilePath: nil)
        logs.appendSystem(L10n.t("Bistre Dev 离线预览 · 日志仅保存在内存中。",
                                 "Bistre Dev offline preview · Logs stay in memory."))
        let controller = ConsoleWindowController(logBuffer: logs)
        controller.onOpenMainWindow = { [weak self] in self?.showMain() }
        controller.onToggleService = { [weak self] in self?.starting() }
        return controller
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.dockTile.badgeLabel = "Dev"
        main.window?.title = L10n.t("Bistre Dev · 离线预览", "Bistre Dev · Offline Preview")
        main.bridge.onRequestOpenConsole = { [weak self] in self?.showConsole() }
        main.bridge.onRequestOpenPreferences = { [weak self] in self?.showSettings() }
        main.bridge.onRequestRestart = { [weak self] in self?.starting() }
        main.bridge.onRequestPickRootDir = { [weak self] in self?.home() }
        main.bridge.onRequestInstallInvokeAI = { [weak self] _, _ in self?.home() }
        main.bridge.onRequestSetLanguage = { [weak self] raw in
            guard let language = AppLanguage(rawValue: raw) else { return }
            ConfigStore.shared.appLanguage = language
            self?.installMenu()
            self?.onboarding()
        }
        installMenu()
        home()
    }

    private func installMenu() {
        // No system status item in Dev. Repeated local signatures should not
        // create extra menu bar records while the production copy is running.
        let bar = NSMenu()
        let appMenu = NSMenu(title: "Bistre Dev")
        let preview = NSMenu(title: L10n.t("预览", "Preview"))
        for menu in [appMenu, preview] {
            let item = NSMenuItem()
            item.submenu = menu
            bar.addItem(item)
        }
        func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: key).target = self
        }
        add(appMenu, L10n.t("偏好设置…", "Settings…"), #selector(showSettings), ",")
        add(appMenu, L10n.t("关闭窗口", "Close Window"), #selector(closeWindow), "w")
        appMenu.addItem(.separator())
        add(appMenu, L10n.t("退出 Bistre Dev", "Quit Bistre Dev"), #selector(quit), "q")
        add(preview, L10n.t("离线预览", "Offline Preview"), #selector(home), "1")
        add(preview, L10n.t("首次引导", "Onboarding"), #selector(onboarding), "2")
        add(preview, L10n.t("启动页面", "Startup"), #selector(starting), "3")
        add(preview, L10n.t("端口冲突", "Port Conflict"), #selector(conflict), "4")
        preview.addItem(.separator())
        add(preview, L10n.t("日志与控制台", "Logs & Console"), #selector(showConsole), "l")
        NSApp.mainMenu = bar
    }

    @objc private func home() {
        main.showServicePage(kind: .preview, title: "Bistre Dev", detail: L10n.t(
            "离线预览，不会连接或启动 InvokeAI。\n从「预览」菜单切换页面，设置修改不会保存。",
            "Offline preview. InvokeAI stays disconnected.\nSwitch pages in Preview. Settings edits are temporary."
        ), showPreferencesButton: true)
        showMain()
    }

    @objc private func onboarding() {
        main.showOnboardingPage(currentPath: "~/Bistre Dev")
        showMain()
    }

    @objc private func starting() {
        main.showStartingPage(status: L10n.t("启动页面预览 · ⌘1 返回", "Startup preview · ⌘1 to return"))
        showMain()
    }

    @objc private func conflict() {
        main.showServicePage(kind: .conflict, title: L10n.t("端口冲突预览", "Port Conflict Preview"),
                             detail: L10n.t("示例状态，未探测端口。", "Sample state. No port was probed."))
        showMain()
    }

    private func showMain() { main.showAndFocus() }
    @objc private func showConsole() { console.showAndFocus() }
    @objc private func showSettings() { preferences.showAndFocus() }
    @objc private func closeWindow() { NSApp.keyWindow?.performClose(nil) }
    @objc private func quit() { NSApp.terminate(nil) }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showMain()
        return false
    }
}
#endif
