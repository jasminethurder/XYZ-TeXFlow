import AppKit
import SwiftUI
import TeXFlowCore

extension NSToolbarItem.Identifier {
    static let status = NSToolbarItem.Identifier("TeXFlow.status")
    static let compile = NSToolbarItem.Identifier("TeXFlow.compile")
    static let engine = NSToolbarItem.Identifier("TeXFlow.engine")
    static let togglePDF = NSToolbarItem.Identifier("TeXFlow.togglePDF")
    static let toggleLog = NSToolbarItem.Identifier("TeXFlow.toggleLog")
    static let codex = NSToolbarItem.Identifier("TeXFlow.codex")
}

/// 布局：侧边栏 | 编辑区 | PDF | Codex
@MainActor
final class MainSplitViewController: NSSplitViewController {
    let workspace: Workspace
    let sidebarItem: NSSplitViewItem
    let editorItem: NSSplitViewItem
    let pdfItem: NSSplitViewItem
    let codexItem: NSSplitViewItem
    let editorArea: EditorAreaController
    let pdfController: PDFPreviewController
    private var loops: [ObservationLoop] = []
    private var didInitialLayout = false
    private var recordsLayout = false

    init(workspace: Workspace) {
        self.workspace = workspace
        let sidebar = NSHostingController(rootView: SidebarView(workspace: workspace))
        sidebar.sizingOptions = []
        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 200
        sidebarItem.maximumThickness = 420
        sidebarItem.canCollapse = true
        sidebarItem.allowsFullHeightLayout = true
        editorArea = EditorAreaController(workspace: workspace)
        editorItem = NSSplitViewItem(viewController: editorArea)
        editorItem.minimumThickness = 320
        editorItem.holdingPriority = NSLayoutConstraint.Priority(250)
        pdfController = PDFPreviewController(workspace: workspace)
        pdfItem = NSSplitViewItem(viewController: pdfController)
        pdfItem.minimumThickness = 260
        pdfItem.canCollapse = true
        pdfItem.holdingPriority = NSLayoutConstraint.Priority(250)
        // Codex 面板：第一次显示时才创建对话（读取记录）
        let codex = CodexPaneController(workspace: workspace)
        codexItem = NSSplitViewItem(viewController: codex)
        codexItem.minimumThickness = 300
        codexItem.maximumThickness = 720
        codexItem.canCollapse = true
        codexItem.holdingPriority = NSLayoutConstraint.Priority(260)
        super.init(nibName: nil, bundle: nil)
        addSplitViewItem(sidebarItem)
        addSplitViewItem(editorItem)
        addSplitViewItem(pdfItem)
        addSplitViewItem(codexItem)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 记住比例而不是像素：不同大小的窗口都保持相同的布局比例
    private static let sidebarWidthKey = "layout.sidebarWidth"
    private static let editorFractionKey = "layout.editorFraction"
    private static let codexWidthKey = "layout.codexWidth"

    override func viewDidLoad() {
        super.viewDidLoad()
        pdfItem.isCollapsed = !workspace.showPDF
        codexItem.isCollapsed = !workspace.showCodex
        if workspace.showCodex { (codexItem.viewController as? CodexPaneController)?.load() }
        workspace.revealSidebar = { [weak self] in
            guard let self, self.sidebarItem.isCollapsed else { return }
            self.sidebarItem.animator().isCollapsed = false
        }
        loops.append(observe({ [weak self] in _ = self?.workspace.showPDF }, onChange: { [weak self] in
            guard let self else { return }
            let collapse = !self.workspace.showPDF
            if self.pdfItem.isCollapsed != collapse {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.2
                    self.pdfItem.animator().isCollapsed = collapse
                }
            }
        }))
        loops.append(observe({ [weak self] in _ = self?.workspace.showCodex }, onChange: { [weak self] in
            self?.applyCodexVisibility()
        }))
    }

    private func applyCodexVisibility() {
        let show = workspace.showCodex
        guard codexItem.isCollapsed == show else { return }
        let pane = codexItem.viewController as? CodexPaneController
        if show {
            pane?.load()
            // 窗口太窄时先收起侧边栏，给 Codex 腾出位置
            let needed: CGFloat = (sidebarItem.isCollapsed ? 0 : 200) + 320 + (pdfItem.isCollapsed ? 0 : 260) + 320
            if splitView.bounds.width < needed, !sidebarItem.isCollapsed {
                sidebarItem.isCollapsed = true
            }
            codexItem.isCollapsed = false
            layoutPanes()
            pane?.focusInput()
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                self.codexItem.animator().isCollapsed = true
            }
            workspace.editorHost?.focusEditor()
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        guard !didInitialLayout else { return }
        didInitialLayout = true
        layoutPanes()
        DispatchQueue.main.async { [weak self] in self?.recordsLayout = true }
    }

    /// 按记住的尺寸摆放各栏：侧边栏宽度、Codex 宽度，剩下的按比例分给编辑器和 PDF。
    /// 默认侧边栏 240、Codex 380，编辑器与 PDF 各占一半。
    private func layoutPanes() {
        let d = UserDefaults.standard
        let total = splitView.bounds.width
        let gap = splitView.dividerThickness
        let wasRecording = recordsLayout
        recordsLayout = false
        defer { recordsLayout = wasRecording }
        var start: CGFloat = 0
        if !sidebarItem.isCollapsed {
            let sidebar = min(max(CGFloat(d.object(forKey: Self.sidebarWidthKey) as? Double ?? 240), 200), 420)
            splitView.setPosition(sidebar, ofDividerAt: 0)
            start = sidebar + gap
        }
        var end = total
        if !codexItem.isCollapsed && !pdfItem.isCollapsed {
            var codex = min(max(CGFloat(d.object(forKey: Self.codexWidthKey) as? Double ?? 380), 300), 720)
            // 保证编辑器和 PDF 至少有最小宽度
            codex = min(codex, max(300, total - start - 320 - 260 - 2 * gap))
            end = total - codex - gap
            splitView.setPosition(end, ofDividerAt: 2)
        }
        if !pdfItem.isCollapsed {
            let fraction = min(max(CGFloat(d.object(forKey: Self.editorFractionKey) as? Double ?? 0.5), 0.25), 0.75)
            splitView.setPosition(start + (end - start - gap) * fraction, ofDividerAt: 1)
        }
    }

    override func splitViewDidResizeSubviews(_ notification: Notification) {
        super.splitViewDidResizeSubviews(notification)
        guard recordsLayout else { return }
        let shown = !pdfItem.isCollapsed
        if workspace.showPDF != shown {
            workspace.showPDF = shown
            workspace.persistState()
        }
        // 记住布局比例（折叠动画过程中不记）
        let d = UserDefaults.standard
        let codexShown = !codexItem.isCollapsed
        if workspace.showCodex != codexShown {
            workspace.showCodex = codexShown
            workspace.persistState()
        }
        let codexWidth = codexItem.viewController.view.frame.width
        if codexShown, codexWidth >= 300 { d.set(Double(codexWidth), forKey: Self.codexWidthKey) }
        let sidebarWidth = sidebarItem.viewController.view.frame.width
        if !sidebarItem.isCollapsed, sidebarWidth >= 200 { d.set(Double(sidebarWidth), forKey: Self.sidebarWidthKey) }
        if shown {
            let e = editorItem.viewController.view.frame.width
            let p = pdfItem.viewController.view.frame.width
            if e >= 300, p >= 250 { d.set(Double(e / (e + p)), forKey: Self.editorFractionKey) }
        }
    }

    func shutdown() {
        loops.forEach { $0.cancel() }
        loops.removeAll()
        editorArea.shutdown()
        pdfController.shutdown()
    }
}

/// 承载 Codex 面板；第一次显示时才创建 SwiftUI 视图和对话
@MainActor
final class CodexPaneController: NSViewController {
    let workspace: Workspace
    private var host: NSHostingView<CodexPanelView>?

    init(workspace: Workspace) {
        self.workspace = workspace
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 600))
    }

    func load() {
        guard host == nil else { return }
        let h = NSHostingView(rootView: CodexPanelView(workspace: workspace, chat: workspace.codexChat))
        h.sizingOptions = []
        h.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(h)
        NSLayoutConstraint.activate([
            h.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            h.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            h.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            h.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host = h
    }

    func focusInput() {
        workspace.codexChat.focusToken += 1
    }
}

/// 一个项目窗口
@MainActor
final class WorkspaceWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation {
    let workspace: Workspace
    let split: MainSplitViewController
    private var loops: [ObservationLoop] = []
    private weak var compileItem: NSToolbarItem?
    private weak var engineItem: NSMenuToolbarItem?
    var onClose: ((WorkspaceWindowController) -> Void)?

    init(workspace: Workspace) {
        self.workspace = workspace
        self.split = MainSplitViewController(workspace: workspace)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.minSize = NSSize(width: 860, height: 500)
        window.title = workspace.displayName
        window.subtitle = workspace.rootURL.deletingLastPathComponent().abbreviatedPath
        window.representedURL = workspace.rootURL
        window.toolbarStyle = .unified
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.collectionBehavior.insert(.fullScreenPrimary)
        super.init(window: window)
        window.delegate = self
        workspace.window = window

        let toolbar = NSToolbar(identifier: "TeXFlow.Toolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.centeredItemIdentifiers = [.status]
        window.toolbar = toolbar

        window.contentViewController = split
        let frameKey = "TeXFlow.Window." + Self.stableKey(workspace.rootURL.path)
        if !window.setFrameUsingName(frameKey) {
            if let screen = NSScreen.main?.visibleFrame {
                let w = min(1500, screen.width * 0.9)
                let h = min(940, screen.height * 0.9)
                window.setFrame(NSRect(x: screen.midX - w / 2, y: screen.midY - h / 2, width: w, height: h), display: false)
            } else {
                window.center()
            }
        }
        window.setFrameAutosaveName(frameKey)

        loops.append(observe({ [weak self] in _ = self?.workspace.compileStatus }, onChange: { [weak self] in
            self?.updateCompileItem()
        }))
        loops.append(observe({ [weak self] in
            _ = self?.workspace.engineChoice
            _ = self?.workspace.lastEngine
        }, onChange: { [weak self] in self?.updateEngineItem() }))
        loops.append(observe({ [weak self] in _ = self?.workspace.dirtyFiles }, onChange: { [weak self] in
            guard let self else { return }
            self.window?.isDocumentEdited = !self.workspace.dirtyFiles.isEmpty && self.workspace.autoCompileMode != .live
        }))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private static func stableKey(_ s: String) -> String {
        var h: UInt64 = 1469598103934665603
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(h, radix: 36)
    }

    func present() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak self] in
            self?.workspace.didAppear()
            self?.workspace.editorHost?.focusEditor()
        }
    }

    // MARK: - 工具栏

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.toggleSidebar, .sidebarTrackingSeparator, .flexibleSpace, .status, .flexibleSpace, .engine, .compile, .toggleLog, .togglePDF, .codex]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [.space]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case .status:
            let item = NSToolbarItem(itemIdentifier: id)
            let host = NSHostingView(rootView: StatusPillView(workspace: workspace))
            host.sizingOptions = [.intrinsicContentSize]
            item.view = host
            item.label = "编译状态"
            item.visibilityPriority = .high
            return item
        case .compile:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "编译"
            item.isBordered = true
            item.target = self
            item.action = #selector(toggleCompile(_:))
            item.visibilityPriority = .high
            compileItem = item
            updateCompileItem()
            return item
        case .engine:
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.label = "编译引擎"
            item.showsIndicator = true
            item.menu = engineMenu()
            engineItem = item
            updateEngineItem()
            return item
        case .toggleLog:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "日志"
            item.toolTip = "显示/隐藏编译日志（⇧⌘Y）"
            item.image = NSImage(systemSymbolName: "terminal", accessibilityDescription: "日志")
            item.isBordered = true
            item.target = self
            item.action = #selector(toggleLogPanel(_:))
            return item
        case .togglePDF:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "PDF"
            item.toolTip = "显示/隐藏 PDF 预览（⌥⌘P）"
            item.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: "PDF")
            item.isBordered = true
            item.target = self
            item.action = #selector(togglePDFPane(_:))
            return item
        case .codex:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Codex"
            item.toolTip = "显示/隐藏 Codex 对话（⌥⌘I）"
            item.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Codex")
            item.isBordered = true
            item.target = self
            item.action = #selector(toggleCodexPane(_:))
            return item
        default:
            return nil
        }
    }

    private func engineMenu() -> NSMenu {
        let menu = NSMenu()
        let header = NSMenuItem(title: "编译引擎", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for c in EngineChoice.allCases {
            let item = NSMenuItem(title: c.title, action: #selector(setEngineFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = c.rawValue
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let header2 = NSMenuItem(title: "编译时机", action: nil, keyEquivalent: "")
        header2.isEnabled = false
        menu.addItem(header2)
        for m in AutoCompileMode.allCases {
            let item = NSMenuItem(title: m.title, action: #selector(setCompileModeFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = m.rawValue
            menu.addItem(item)
        }
        return menu
    }

    private func updateCompileItem() {
        guard let item = compileItem else { return }
        if workspace.compileStatus.isRunning {
            item.image = NSImage(systemSymbolName: "stop.fill", accessibilityDescription: "停止")
            item.toolTip = "停止编译（⌘.）"
            item.label = "停止"
        } else {
            item.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "编译")
            item.toolTip = "编译（⌘R）"
            item.label = "编译"
        }
    }

    private func updateEngineItem() {
        guard let item = engineItem else { return }
        if workspace.engineChoice == .auto {
            item.title = workspace.lastEngine?.displayName ?? "自动"
        } else {
            item.title = workspace.engineChoice.title
        }
        item.toolTip = "编译引擎：\(workspace.engineChoice.title)"
    }

    // MARK: - 窗口

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard workspace.hasUnsavedChanges else { return true }
        if workspace.autoCompileMode == .live { return workspace.saveAll() }
        let count = workspace.dirtyFiles.count
        let alert = NSAlert()
        alert.messageText = "要保存对「\(workspace.displayName)」的修改吗？"
        alert.informativeText = "有 \(max(count, 1)) 个文件尚未保存。如果不保存，修改将会丢失。"
        alert.addButton(withTitle: "全部保存")
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "不保存")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return workspace.saveAll()
        case .alertSecondButtonReturn: return false
        default: return true
        }
    }

    func windowWillClose(_ notification: Notification) {
        loops.forEach { $0.cancel() }
        loops.removeAll()
        split.shutdown()
        workspace.shutdown()
        onClose?(self)
    }

    // MARK: - 菜单命令（经由响应链）

    @objc func compileDocument(_ sender: Any?) { workspace.compile() }
    @objc func toggleCompile(_ sender: Any?) { workspace.toggleCompile() }
    @objc func stopCompile(_ sender: Any?) { workspace.stopCompile() }
    @objc func syncToPDF(_ sender: Any?) { workspace.forwardSync() }
    @objc func nextIssue(_ sender: Any?) { workspace.goToNextIssue() }
    @objc func previousIssue(_ sender: Any?) { workspace.goToNextIssue(backwards: true) }
    @objc func cleanAuxFiles(_ sender: Any?) { workspace.cleanAuxFiles() }
    @objc func newFile(_ sender: Any?) { workspace.createFile(in: nil) }
    @objc func newFolder(_ sender: Any?) { workspace.createFolder(in: nil) }
    @objc func saveDocument(_ sender: Any?) { workspace.saveCommand() }
    @objc func saveAllDocuments(_ sender: Any?) { workspace.saveAll() }
    @objc func exportPDF(_ sender: Any?) { workspace.exportPDF() }
    @objc func printPDF(_ sender: Any?) { workspace.pdfHost?.printDocument() }
    @objc func togglePDFPane(_ sender: Any?) { workspace.showPDF.toggle(); workspace.persistState() }
    @objc func toggleLogPanel(_ sender: Any?) { workspace.showLog.toggle() }
    @objc func toggleCodexPane(_ sender: Any?) { workspace.showCodex.toggle(); workspace.persistState() }
    @objc func selectNextTab(_ sender: Any?) { workspace.selectTab(offset: 1) }
    @objc func selectPreviousTab(_ sender: Any?) { workspace.selectTab(offset: -1) }
    @objc func revealProjectInFinder(_ sender: Any?) { NSWorkspace.shared.activateFileViewerSelecting([workspace.rootURL]) }

    @objc func closeTabOrWindow(_ sender: Any?) {
        if let active = workspace.activeFileURL {
            workspace.closeTab(active)
        } else {
            window?.performClose(sender)
        }
    }

    @objc func setActiveAsMainFile(_ sender: Any?) {
        guard let a = workspace.activeFileURL, a.pathExtension.lowercased() == "tex" else { return }
        workspace.setMainFile(a)
    }

    private func showSidebar(_ tab: SidebarTab) {
        workspace.sidebarTab = tab
        workspace.revealSidebar?()
    }

    @objc func showFilesTab(_ sender: Any?) { showSidebar(.files) }
    @objc func showOutlineTab(_ sender: Any?) { showSidebar(.outline) }
    @objc func showIssuesTab(_ sender: Any?) { showSidebar(.issues) }
    @objc func showSearchTab(_ sender: Any?) {
        showSidebar(.search)
        workspace.focusSearchToken += 1
    }

    @objc func findInProject(_ sender: Any?) {
        if let tv = window?.firstResponder as? NSTextView, tv.selectedRange().length > 0 {
            let sel = (tv.string as NSString).substring(with: tv.selectedRange())
            if !sel.contains("\n") { workspace.searchQuery = sel }
        }
        showSearchTab(sender)
    }

    @objc func setEngineFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let c = EngineChoice(rawValue: raw) else { return }
        workspace.setEngine(c)
    }

    @objc func setCompileModeFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let m = AutoCompileMode(rawValue: raw) else { return }
        workspace.setAutoCompileMode(m)
    }

    @objc func quickOpen(_ sender: Any?) {
        QuickOpenController.show(for: workspace)
    }

    // 编辑器字号（PDF 视图获得焦点时，放大/缩小由 PDFView 自己处理）
    @objc func zoomIn(_ sender: Any?) { AppSettings.shared.adjustFontSize(by: 1) }
    @objc func zoomOut(_ sender: Any?) { AppSettings.shared.adjustFontSize(by: -1) }
    @objc func resetZoom(_ sender: Any?) { AppSettings.shared.resetFontSize() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(stopCompile(_:)):
            return workspace.compileStatus.isRunning
        case #selector(setEngineFromMenu(_:)):
            item.state = (item.representedObject as? String) == workspace.engineChoice.rawValue ? .on : .off
            return true
        case #selector(setCompileModeFromMenu(_:)):
            item.state = (item.representedObject as? String) == workspace.autoCompileMode.rawValue ? .on : .off
            return true
        case #selector(togglePDFPane(_:)):
            item.title = workspace.showPDF ? "隐藏 PDF 预览" : "显示 PDF 预览"
            return true
        case #selector(toggleLogPanel(_:)):
            item.title = workspace.showLog ? "隐藏编译日志" : "显示编译日志"
            return true
        case #selector(toggleCodexPane(_:)):
            item.title = workspace.showCodex ? "隐藏 Codex" : "显示 Codex"
            return true
        case #selector(exportPDF(_:)), #selector(printPDF(_:)), #selector(syncToPDF(_:)):
            return workspace.pdfURL != nil
        case #selector(selectNextTab(_:)), #selector(selectPreviousTab(_:)):
            return workspace.openTabs.count > 1
        case #selector(setActiveAsMainFile(_:)):
            guard let a = workspace.activeFileURL else { return false }
            return a.pathExtension.lowercased() == "tex" && a != workspace.mainFileURL
        case #selector(showFilesTab(_:)):
            item.state = workspace.sidebarTab == .files ? .on : .off
            return true
        case #selector(showOutlineTab(_:)):
            item.state = workspace.sidebarTab == .outline ? .on : .off
            return true
        case #selector(showIssuesTab(_:)):
            item.state = workspace.sidebarTab == .issues ? .on : .off
            return true
        case #selector(showSearchTab(_:)):
            item.state = workspace.sidebarTab == .search ? .on : .off
            return true
        default:
            return true
        }
    }
}
