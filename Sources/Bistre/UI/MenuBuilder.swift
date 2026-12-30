import BistreCore
import Cocoa

/// Builds the native macOS main menu bar and Dock menu for Bistre.
enum MenuBuilder {
    struct MainMenuResult {
        let menu: NSMenu
        let actualSizeItem: NSMenuItem
    }

    static func buildMainMenu(target: AnyObject, currentZoomPercent: Int) -> MainMenuResult {
        let mainMenu = NSMenu()

        // 1. App Menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Bistre")
        appMenu.addItem(makeItem(L10n.t("关于 Bistre", "About Bistre"), action: #selector(AppCoordinator.showAbout), target: target))
        appMenu.addItem(makeItem(L10n.t("检查 Bistre 更新…", "Check Bistre Updates…"), action: #selector(AppCoordinator.checkForUpdates), target: target))
        appMenu.addItem(.separator())
        appMenu.addItem(makeItem(L10n.t("偏好设置…", "Settings…"), action: #selector(AppCoordinator.showPreferences), target: target, key: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L10n.t("隐藏 Bistre", "Hide Bistre"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: L10n.t("隐藏其他", "Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(withTitle: L10n.t("全部显示", "Show All"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L10n.t("退出 Bistre", "Quit Bistre"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // 2. Edit Menu
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: L10n.t("编辑", "Edit"))
        editMenu.addItem(withTitle: L10n.t("撤销", "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: L10n.t("重做", "Redo"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L10n.t("剪切", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L10n.t("复制", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L10n.t("粘贴", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L10n.t("全选", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // 3. View Menu
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: L10n.t("视图", "View"))
        viewMenu.addItem(makeItem(L10n.t("重新加载页面", "Reload Page"), action: #selector(AppCoordinator.reloadWebView), target: target, key: "r"))
        let hardReload = makeItem(L10n.t("强制刷新页面", "Hard Reload Page"), action: #selector(AppCoordinator.hardReloadWebView), target: target, key: "r")
        hardReload.keyEquivalentModifierMask = [.command, .shift]
        viewMenu.addItem(hardReload)
        viewMenu.addItem(.separator())
        viewMenu.addItem(makeItem(L10n.t("放大", "Zoom In"), action: #selector(AppCoordinator.zoomIn), target: target, key: "+"))
        viewMenu.addItem(makeItem(L10n.t("缩小", "Zoom Out"), action: #selector(AppCoordinator.zoomOut), target: target, key: "-"))
        let actualSize = makeItem(actualSizeTitle(percent: currentZoomPercent), action: #selector(AppCoordinator.resetZoom), target: target, key: "0")
        viewMenu.addItem(actualSize)
        viewMenu.addItem(.separator())
        let fullScreen = NSMenuItem(title: L10n.t("进入全屏", "Toggle Full Screen"), action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(fullScreen)
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        // 4. Service Menu
        let serviceItem = NSMenuItem()
        let serviceMenu = NSMenu(title: L10n.t("服务", "Backend"))
        serviceMenu.addItem(makeItem(L10n.t("在默认浏览器中打开", "Open in Default Browser"), action: #selector(AppCoordinator.openInDefaultBrowser), target: target))
        serviceMenu.addItem(makeItem(L10n.t("实时日志与控制台", "Live Logs & Console"), action: #selector(AppCoordinator.showConsoleWindow), target: target, key: "l"))
        serviceMenu.addItem(makeItem(L10n.t("打开交互终端", "Open Interactive Terminal"), action: #selector(AppCoordinator.openTerminal), target: target, key: "t"))
        serviceMenu.addItem(.separator())
        serviceMenu.addItem(makeItem(L10n.t("重启后台服务", "Restart Backend"), action: #selector(AppCoordinator.restartService), target: target))
        serviceMenu.addItem(makeItem(L10n.t("启动 / 停止后台服务", "Start / Stop Backend"), action: #selector(AppCoordinator.toggleService), target: target))
        serviceMenu.addItem(makeItem(L10n.t("检查 InvokeAI 更新…", "Check InvokeAI Updates…"), action: #selector(AppCoordinator.checkInvokeAIUpdates), target: target))
        serviceMenu.addItem(.separator())
        serviceMenu.addItem(makeItem(L10n.t("复制最新出图", "Copy Latest Image"), action: #selector(AppCoordinator.copyLatestOutput), target: target))
        serviceMenu.addItem(makeItem(L10n.t("复制诊断报告", "Copy Diagnostics Report"), action: #selector(AppCoordinator.copyDiagnosticsReport), target: target))
        serviceMenu.addItem(.separator())
        serviceMenu.addItem(makeItem(L10n.t("打开 InvokeAI 目录", "Open InvokeAI Folder"), action: #selector(AppCoordinator.openRootDirectory), target: target))
        serviceMenu.addItem(makeItem(L10n.t("打开输出目录", "Open Outputs Folder"), action: #selector(AppCoordinator.openOutputsDirectory), target: target))
        serviceItem.submenu = serviceMenu
        mainMenu.addItem(serviceItem)

        // 5. Window Menu
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: L10n.t("窗口", "Window"))
        windowMenu.addItem(makeItem(L10n.t("显示主窗口", "Show Main Window"), action: #selector(AppCoordinator.showMainWindow), target: target, key: "1"))
        windowMenu.addItem(withTitle: L10n.t("最小化", "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: L10n.t("隐藏当前窗口", "Hide Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.windowsMenu = windowMenu
        return MainMenuResult(menu: mainMenu, actualSizeItem: actualSize)
    }

    static func buildDockMenu(state: ServiceState, target: AnyObject) -> NSMenu {
        let menu = NSMenu()
        let statusItem = NSMenuItem(title: state.statusDescription, action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        menu.addItem(statusItem)
        menu.addItem(.separator())

        menu.addItem(makeItem(L10n.t("显示主窗口", "Show Main Window"), action: #selector(AppCoordinator.showMainWindow), target: target))
        menu.addItem(makeItem(L10n.t("实时日志与控制台", "Live Logs & Console"), action: #selector(AppCoordinator.showConsoleWindow), target: target))
        menu.addItem(makeItem(L10n.t("打开交互终端", "Open Interactive Terminal"), action: #selector(AppCoordinator.openTerminal), target: target))
        menu.addItem(.separator())

        let toggleTitle = state.isActive
            ? L10n.t("停止后台服务", "Stop Backend")
            : L10n.t("启动后台服务", "Start Backend")
        menu.addItem(makeItem(toggleTitle, action: #selector(AppCoordinator.toggleService), target: target))
        menu.addItem(makeItem(L10n.t("重启后台服务", "Restart Backend"), action: #selector(AppCoordinator.restartService), target: target))
        return menu
    }

    static func actualSizeTitle(percent: Int) -> String {
        if percent == 100 {
            return L10n.t("实际大小", "Actual Size")
        }
        return L10n.t("实际大小 (\(percent)%)", "Actual Size (\(percent)%)")
    }

    private static func makeItem(_ title: String, action: Selector, target: AnyObject, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = target
        return item
    }
}
