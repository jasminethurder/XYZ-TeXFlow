import AppKit
import TeXFlowCore

/// 中文主菜单（代码构建）
@MainActor
enum MainMenu {
    struct Built {
        let main: NSMenu
        let window: NSMenu
        let services: NSMenu
        let help: NSMenu
        let recent: NSMenu
    }

    private static func item(_ title: String, _ action: Selector?, _ key: String = "",
                             _ mods: NSEvent.ModifierFlags = [.command], tag: Int = 0) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = key.isEmpty ? [] : mods
        i.tag = tag
        return i
    }

    private static func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let menu = NSMenu(title: title)
        items.forEach { menu.addItem($0) }
        let top = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        top.submenu = menu
        return top
    }

    private static func hidden(_ title: String, _ action: Selector, _ key: String, _ mods: NSEvent.ModifierFlags) -> NSMenuItem {
        let i = item(title, action, key, mods)
        i.isHidden = true
        i.allowsKeyEquivalentWhenHidden = true
        return i
    }

    static func build() -> Built {
        let main = NSMenu(title: "主菜单")
        let sep = { NSMenuItem.separator() }

        // TeXFlow
        let services = NSMenu(title: "服务")
        let servicesItem = NSMenuItem(title: "服务", action: nil, keyEquivalent: "")
        servicesItem.submenu = services
        let app = submenu("XYZ TeXFlow", [
            item("关于 XYZ TeXFlow", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            item("检查更新…", #selector(AppDelegate.checkForUpdates(_:))),
            sep(),
            item("设置…", #selector(AppDelegate.showSettings(_:)), ","),
            item("欢迎窗口", #selector(AppDelegate.showWelcome(_:)), "1", [.command, .shift]),
            sep(),
            servicesItem,
            sep(),
            item("隐藏 XYZ TeXFlow", #selector(NSApplication.hide(_:)), "h"),
            item("隐藏其他", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("全部显示", #selector(NSApplication.unhideAllApplications(_:))),
            sep(),
            item("退出 XYZ TeXFlow", #selector(NSApplication.terminate(_:)), "q"),
        ])
        main.addItem(app)

        // 文件
        let recent = NSMenu(title: "打开最近使用")
        let recentItem = NSMenuItem(title: "打开最近使用", action: nil, keyEquivalent: "")
        recentItem.submenu = recent
        main.addItem(submenu("文件", [
            item("新建项目…", #selector(AppDelegate.newProject(_:)), "n", [.command, .shift]),
            item("新建文件…", #selector(WorkspaceWindowController.newFile(_:)), "n"),
            item("新建文件夹…", #selector(WorkspaceWindowController.newFolder(_:))),
            sep(),
            item("打开…", #selector(AppDelegate.openDocument(_:)), "o"),
            recentItem,
            item("快速打开…", #selector(WorkspaceWindowController.quickOpen(_:)), "o", [.command, .shift]),
            sep(),
            item("关闭标签页", #selector(WorkspaceWindowController.closeTabOrWindow(_:)), "w"),
            item("关闭窗口", #selector(NSWindow.performClose(_:)), "w", [.command, .shift]),
            item("保存", #selector(WorkspaceWindowController.saveDocument(_:)), "s"),
            item("全部保存", #selector(WorkspaceWindowController.saveAllDocuments(_:)), "s", [.command, .option]),
            sep(),
            item("导出 PDF…", #selector(WorkspaceWindowController.exportPDF(_:)), "e", [.command, .shift]),
            item("打印 PDF…", #selector(WorkspaceWindowController.printPDF(_:)), "p"),
            sep(),
            item("在访达中显示项目", #selector(WorkspaceWindowController.revealProjectInFinder(_:))),
        ]))

        // 编辑
        let findItems = [
            item("查找…", #selector(NSTextView.performFindPanelAction(_:)), "f", tag: Int(NSTextFinder.Action.showFindInterface.rawValue)),
            item("查找并替换…", #selector(NSTextView.performFindPanelAction(_:)), "f", [.command, .option], tag: Int(NSTextFinder.Action.showReplaceInterface.rawValue)),
            item("查找下一个", #selector(NSTextView.performFindPanelAction(_:)), "g", tag: Int(NSTextFinder.Action.nextMatch.rawValue)),
            item("查找上一个", #selector(NSTextView.performFindPanelAction(_:)), "g", [.command, .shift], tag: Int(NSTextFinder.Action.previousMatch.rawValue)),
            item("用所选内容查找", #selector(NSTextView.performFindPanelAction(_:)), "e", tag: Int(NSTextFinder.Action.setSearchString.rawValue)),
            item("跳到所选内容", #selector(NSTextView.centerSelectionInVisibleArea(_:)), "j"),
        ]
        main.addItem(submenu("编辑", [
            item("撤销", Selector(("undo:")), "z"),
            item("重做", Selector(("redo:")), "z", [.command, .shift]),
            sep(),
            item("剪切", #selector(NSText.cut(_:)), "x"),
            item("拷贝", #selector(NSText.copy(_:)), "c"),
            item("粘贴", #selector(NSText.paste(_:)), "v"),
            item("全选", #selector(NSText.selectAll(_:)), "a"),
            sep(),
            submenu("查找", findItems),
            item("在项目中搜索…", #selector(WorkspaceWindowController.findInProject(_:)), "f", [.command, .shift]),
            sep(),
            item("注释 / 取消注释", #selector(LaTeXTextView.toggleComment(_:)), "/"),
            item("增加缩进", #selector(LaTeXTextView.shiftRight(_:)), "]"),
            item("减少缩进", #selector(LaTeXTextView.shiftLeft(_:)), "["),
            item("显示补全", #selector(LaTeXTextView.showCompletions(_:)), " ", [.option]),
            sep(),
            item("跳转到行…", #selector(LaTeXTextView.goToLinePrompt(_:)), "l"),
            sep(),
            item("开始听写", Selector(("startDictation:"))),
            item("表情与符号", #selector(NSApplication.orderFrontCharacterPalette(_:)), " ", [.command, .control]),
        ]))

        // 格式
        main.addItem(submenu("格式", [
            item("粗体", #selector(LaTeXTextView.texBold(_:)), "b"),
            item("斜体", #selector(LaTeXTextView.texItalic(_:)), "i"),
            item("下划线", #selector(LaTeXTextView.texUnderline(_:)), "u"),
            item("强调", #selector(LaTeXTextView.texEmph(_:)), "e", [.command, .control]),
            item("等宽", #selector(LaTeXTextView.texTypewriter(_:)), "t", [.command, .control]),
            sep(),
            item("行内公式", #selector(LaTeXTextView.insertInlineMath(_:)), "m", [.command, .control]),
            item("行间公式", #selector(LaTeXTextView.insertDisplayMath(_:)), "m", [.command, .control, .shift]),
        ]))

        // 编译
        let engineItems: [NSMenuItem] = EngineChoice.allCases.map { c in
            let i = item(c.title, #selector(WorkspaceWindowController.setEngineFromMenu(_:)))
            i.representedObject = c.rawValue
            return i
        }
        let modeItems: [NSMenuItem] = AutoCompileMode.allCases.map { m in
            let i = item(m.title, #selector(WorkspaceWindowController.setCompileModeFromMenu(_:)))
            i.representedObject = m.rawValue
            return i
        }
        main.addItem(submenu("编译", [
            item("编译", #selector(WorkspaceWindowController.compileDocument(_:)), "r"),
            item("停止编译", #selector(WorkspaceWindowController.stopCompile(_:)), "."),
            sep(),
            submenu("编译引擎", engineItems),
            submenu("编译时机", modeItems),
            item("将当前文件设为主文件", #selector(WorkspaceWindowController.setActiveAsMainFile(_:))),
            sep(),
            item("在 PDF 中定位", #selector(WorkspaceWindowController.syncToPDF(_:)), "j", [.command, .shift]),
            item("下一个问题", #selector(WorkspaceWindowController.nextIssue(_:)), "'"),
            item("上一个问题", #selector(WorkspaceWindowController.previousIssue(_:)), "'", [.command, .shift]),
            sep(),
            item("清理辅助文件", #selector(WorkspaceWindowController.cleanAuxFiles(_:)), "k", [.command, .shift]),
        ]))

        // 显示
        let themeItems: [NSMenuItem] = ThemePalette.all.map { p in
            let i = item(p.title, #selector(AppDelegate.setEditorThemeFromMenu(_:)))
            i.representedObject = p.id
            i.toolTip = p.detail
            return i
        }
        let appearanceItems: [NSMenuItem] = AppAppearance.allCases.map { a in
            let i = item(a.title, #selector(AppDelegate.setAppearanceFromMenu(_:)))
            i.representedObject = a.rawValue
            return i
        }
        main.addItem(submenu("显示", [
            item("文件", #selector(WorkspaceWindowController.showFilesTab(_:)), "1"),
            item("大纲", #selector(WorkspaceWindowController.showOutlineTab(_:)), "2"),
            item("问题", #selector(WorkspaceWindowController.showIssuesTab(_:)), "3"),
            item("搜索", #selector(WorkspaceWindowController.showSearchTab(_:)), "4"),
            sep(),
            item("显示 / 隐藏侧边栏", #selector(NSSplitViewController.toggleSidebar(_:)), "s", [.command, .control]),
            item("显示 / 隐藏 PDF 预览", #selector(WorkspaceWindowController.togglePDFPane(_:)), "p", [.command, .option]),
            item("显示 / 隐藏编译日志", #selector(WorkspaceWindowController.toggleLogPanel(_:)), "y", [.command, .shift]),
            item("显示 / 隐藏 Codex", #selector(WorkspaceWindowController.toggleCodexPane(_:)), "i", [.command, .option]),
            sep(),
            item("下一个标签页", #selector(WorkspaceWindowController.selectNextTab(_:)), "]", [.command, .shift]),
            item("上一个标签页", #selector(WorkspaceWindowController.selectPreviousTab(_:)), "[", [.command, .shift]),
            sep(),
            item("放大", #selector(WorkspaceWindowController.zoomIn(_:)), "+"),
            hidden("放大", #selector(WorkspaceWindowController.zoomIn(_:)), "=", [.command]),
            item("缩小", #selector(WorkspaceWindowController.zoomOut(_:)), "-"),
            item("实际大小", #selector(WorkspaceWindowController.resetZoom(_:)), "0"),
            sep(),
            submenu("编辑器主题", themeItems),
            submenu("外观", appearanceItems),
            sep(),
            item("进入全屏幕", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ]))

        // 窗口
        let window = NSMenu(title: "窗口")
        window.addItem(item("最小化", #selector(NSWindow.performMiniaturize(_:)), "m"))
        window.addItem(item("缩放", #selector(NSWindow.performZoom(_:))))
        window.addItem(sep())
        window.addItem(item("前置全部窗口", #selector(NSApplication.arrangeInFront(_:))))
        let windowItem = NSMenuItem(title: "窗口", action: nil, keyEquivalent: "")
        windowItem.submenu = window
        main.addItem(windowItem)

        // 帮助
        let help = NSMenu(title: "帮助")
        help.addItem(item("检测 TeX 和 Codex…", #selector(AppDelegate.checkEnvironment(_:))))
        help.addItem(sep())
        help.addItem(item("LaTeX 学习资料（Overleaf）", #selector(AppDelegate.openTeXDocumentation(_:))))
        let helpItem = NSMenuItem(title: "帮助", action: nil, keyEquivalent: "")
        helpItem.submenu = help
        main.addItem(helpItem)

        return Built(main: main, window: window, services: services, help: help, recent: recent)
    }
}
