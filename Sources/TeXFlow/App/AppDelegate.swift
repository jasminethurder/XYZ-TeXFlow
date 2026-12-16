import AppKit
import TeXFlowCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    private var pendingURLs: [URL] = []
    private var didFinishLaunching = false
    private var recentMenu: NSMenu?

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppSettings.registerDefaults()
        AppAppearance.applyCurrent()
        let menu = MainMenu.build()
        NSApp.mainMenu = menu.main
        NSApp.windowsMenu = menu.window
        NSApp.servicesMenu = menu.services
        NSApp.helpMenu = menu.help
        recentMenu = menu.recent
        menu.recent.delegate = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        SettingsObserver.shared.start()
        didFinishLaunching = true
        let manager = WorkspaceManager.shared

        // 命令行参数（便于从终端打开："XYZ TeXFlow.app/Contents/MacOS/TeXFlow" path）
        let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
        for a in args {
            let u = URL(fileURLWithPath: (a as NSString).expandingTildeInPath)
            if FileManager.default.fileExists(atPath: u.path) { pendingURLs.append(u) }
        }

        if !pendingURLs.isEmpty {
            // 系统可能把命令行参数也当作“打开文件”事件再传一次：按规范路径去重
            var seen = Set<String>()
            for u in pendingURLs where seen.insert(u.standardizedFileURL.path).inserted {
                manager.open(url: u)
            }
            pendingURLs.removeAll()
        } else if AppSettings.shared.restoreProjects {
            _ = manager.restoreOpenProjects()
        }
        if manager.controllers.isEmpty {
            WelcomeWindowController.shared.show()
        }
        NSApp.activate()
        // 启动几秒后再检查更新，不拖慢打开速度
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            Updater.shared.checkOnLaunchIfNeeded()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if didFinishLaunching {
            urls.forEach { WorkspaceManager.shared.open(url: $0) }
        } else {
            pendingURLs.append(contentsOf: urls)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { WelcomeWindowController.shared.show() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let manager = WorkspaceManager.shared
        for c in manager.controllers {
            guard let w = c.window else { continue }
            if !c.windowShouldClose(w) {
                Updater.shared.terminationCancelled()
                return .terminateCancel
            }
        }
        // 已下载好的新版本在这里换上（失败时取消退出，并说明原因）
        if !Updater.shared.performPendingInstall() { return .terminateCancel }
        manager.saveOpenProjects()
        manager.isTerminating = true
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        for c in WorkspaceManager.shared.controllers {
            c.workspace.shutdown()
        }
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: - 应用级命令

    @objc func newProject(_ sender: Any?) { NewProjectWindowController.show() }
    @objc func openDocument(_ sender: Any?) { WorkspaceManager.shared.showOpenPanel() }
    @objc func showWelcome(_ sender: Any?) { WelcomeWindowController.shared.show() }
    @objc func showSettings(_ sender: Any?) { SettingsWindowController.shared.show() }

    @objc func checkForUpdates(_ sender: Any?) {
        Task { await Updater.shared.check(userInitiated: true) }
    }

    @objc func checkEnvironment(_ sender: Any?) {
        SettingsWindowController.shared.show(tab: "通用")
        EnvironmentChecker.shared.check()
    }

    @objc func openRecentProject(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        WorkspaceManager.shared.open(url: URL(fileURLWithPath: path))
    }

    @objc func clearRecentProjects(_ sender: Any?) { ProjectStore.clearRecents() }

    @objc func openTeXDocumentation(_ sender: Any?) {
        NSWorkspace.shared.open(URL(string: "https://www.overleaf.com/learn")!)
    }

    // MARK: - 主题与外观

    @objc func setEditorThemeFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        UserDefaults.standard.set(id, forKey: SettingsKey.theme)
    }

    @objc func setAppearanceFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, AppAppearance(rawValue: raw) != nil else { return }
        UserDefaults.standard.set(raw, forKey: SettingsKey.appearance)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(setEditorThemeFromMenu(_:)):
            item.state = (item.representedObject as? String) == AppSettings.shared.themeName ? .on : .off
        case #selector(setAppearanceFromMenu(_:)):
            item.state = (item.representedObject as? String) == AppSettings.shared.appearance.rawValue ? .on : .off
        default:
            break
        }
        return true
    }

    // MARK: - 「打开最近使用」菜单

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === recentMenu else { return }
        menu.removeAllItems()
        let recents = ProjectStore.recentProjects()
        if recents.isEmpty {
            let none = NSMenuItem(title: "没有最近的项目", action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        for r in recents {
            let url = URL(fileURLWithPath: r.path)
            let item = NSMenuItem(title: url.lastPathComponent, action: #selector(openRecentProject(_:)), keyEquivalent: "")
            item.representedObject = r.path
            item.toolTip = url.abbreviatedPath
            item.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "清除菜单", action: #selector(clearRecentProjects(_:)), keyEquivalent: "")
    }
}
