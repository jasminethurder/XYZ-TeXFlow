import AppKit
import PDFKit
import SwiftUI
import TeXFlowCore

/// PDF 区域的界面状态（供 SwiftUI 浮层使用）
@Observable
@MainActor
final class PDFViewState {
    var hasDocument = false
    var pageIndex = 0
    var pageCount = 0
    var scalePercent = 100
    var autoScales = true
    var followCursor = AppSettings.shared.followCursor
    var nightMode = AppSettings.shared.pdfNightMode
}

/// PDF 预览：无闪烁刷新、保持阅读位置、正反向同步、夜间模式。
@MainActor
final class PDFPreviewController: NSViewController, PDFHost {
    let workspace: Workspace
    let state = PDFViewState()
    private(set) var pdfView: TeXPDFView!
    private let holder = NSView()
    private var loops: [ObservationLoop] = []
    private var pdfObservers: [NSObjectProtocol] = []
    private var defaultsToken: NSObjectProtocol?
    private var loadedVersion = -1
    private var loadedURL: URL?
    private var loadTask: Task<Void, Never>?
    private var highlights: [(PDFAnnotation, PDFPage)] = []
    private var highlightWork: DispatchWorkItem?

    static let background = NSColor.dynamic(0xE6E6E9, 0x1E1E20)

    init(workspace: Workspace) {
        self.workspace = workspace
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 600))
        root.wantsLayer = true
        root.layer?.backgroundColor = Self.background.cgColor

        holder.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(holder)
        NSLayoutConstraint.activate([
            holder.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            holder.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            holder.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            holder.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        let pv = makePDFView()
        pv.frame = holder.bounds
        holder.addSubview(pv)
        setPrimary(pv)

        // 空白状态
        let empty = NSHostingView(rootView: PDFEmptyStateView(workspace: workspace, state: state))
        empty.sizingOptions = [.intrinsicContentSize]
        empty.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(empty)
        // 底部控制条
        let controls = NSHostingView(rootView: PDFControlsView(state: state, actions: PDFControlActions(
            zoomIn: { [weak self] in self?.zoom(in: true) },
            zoomOut: { [weak self] in self?.zoom(in: false) },
            fitWidth: { [weak self] in self?.fitWidth() },
            fitPage: { [weak self] in self?.fitPage() },
            toggleFollow: { [weak self] in self?.toggleFollow() },
            toggleNight: { [weak self] in self?.toggleNightMode() },
            openExternal: { [weak self] in self?.openExternally() }
        )))
        controls.sizingOptions = [.intrinsicContentSize]
        controls.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(controls)
        // 顶部编译错误提示
        let banner = NSHostingView(rootView: CompileBannerView(workspace: workspace, state: state))
        banner.sizingOptions = [.intrinsicContentSize]
        banner.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(banner)

        NSLayoutConstraint.activate([
            empty.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: holder.centerYAnchor, constant: -20),
            empty.widthAnchor.constraint(lessThanOrEqualTo: holder.widthAnchor, constant: -20),
            controls.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            controls.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            banner.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
            banner.topAnchor.constraint(equalTo: holder.topAnchor, constant: 10),
            banner.widthAnchor.constraint(lessThanOrEqualTo: holder.widthAnchor, constant: -20),
        ])
        view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        workspace.pdfHost = self
        loops.append(observe({ [weak self] in
            guard let self else { return }
            _ = self.workspace.pdfVersion
            _ = self.workspace.pdfURL
        }, onChange: { [weak self] in self?.reloadIfNeeded() }))
        defaultsToken = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncSettings() }
        }
        reloadIfNeeded()
    }

    func shutdown() {
        loops.forEach { $0.cancel() }
        loops.removeAll()
        loadTask?.cancel()
        if let t = defaultsToken { NotificationCenter.default.removeObserver(t) }
        defaultsToken = nil
        pdfObservers.forEach { NotificationCenter.default.removeObserver($0) }
        pdfObservers.removeAll()
    }

    // MARK: - PDF 视图

    private func makePDFView() -> TeXPDFView {
        let pv = TeXPDFView(frame: holder.bounds)
        pv.autoresizingMask = [.width, .height]
        pv.displayMode = .singlePageContinuous
        pv.displayDirection = .vertical
        pv.displaysPageBreaks = true
        pv.pageShadowsEnabled = true
        pv.autoScales = true
        pv.acceptsDraggedFiles = false
        pv.onInverseSync = { [weak self] idx, point, height, word in
            self?.workspace.inverseSync(pageIndex: idx, point: point, pageHeight: height, word: word)
        }
        pv.menuProvider = { [weak self] event in self?.contextMenu(for: event) }
        applyNightMode(to: pv)
        return pv
    }

    private func setPrimary(_ pv: TeXPDFView) {
        pdfObservers.forEach { NotificationCenter.default.removeObserver($0) }
        pdfObservers.removeAll()
        pdfView = pv
        for name in [Notification.Name.PDFViewPageChanged, .PDFViewScaleChanged, .PDFViewDocumentChanged] {
            pdfObservers.append(NotificationCenter.default.addObserver(forName: name, object: pv, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateState() }
            })
        }
        // 页码按“看得见的那一页”算，滚动时随时刷新
        if let clip = Self.scrollView(in: pv)?.contentView {
            clip.postsBoundsChangedNotifications = true
            pdfObservers.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateState() }
            })
        }
        updateState()
    }

    private static func scrollView(in pv: PDFView) -> NSScrollView? {
        if let sv = pv.documentView?.enclosingScrollView { return sv }
        var stack = pv.subviews
        while let v = stack.popLast() {
            if let sv = v as? NSScrollView { return sv }
            stack += v.subviews
        }
        return nil
    }

    /// 视图中间的那一页。恢复滚动位置后 PDFView 的 currentPage 不会跟着变，不能直接用
    private func visiblePage(of pv: PDFView) -> PDFPage? {
        guard pv.document != nil else { return nil }
        return pv.page(for: NSPoint(x: pv.bounds.midX, y: pv.bounds.midY), nearest: true) ?? pv.currentPage
    }

    private func updateState() {
        guard let pv = pdfView else { return }
        let count = pv.document?.pageCount ?? 0
        if state.pageCount != count { state.pageCount = count }
        if let page = visiblePage(of: pv), let doc = pv.document {
            let idx = doc.index(for: page)
            if state.pageIndex != idx { state.pageIndex = idx }
        }
        let pct = Int((pv.scaleFactor * 100).rounded())
        if state.scalePercent != pct { state.scalePercent = pct }
        if state.autoScales != pv.autoScales { state.autoScales = pv.autoScales }
        let has = pv.document != nil
        if state.hasDocument != has { state.hasDocument = has }
    }

    private func applyNightMode(to pv: PDFView) {
        pv.wantsLayer = true
        if state.nightMode {
            pv.layerUsesCoreImageFilters = true
            var filters: [CIFilter] = []
            if let invert = CIFilter(name: "CIColorInvert") { filters.append(invert) }
            if let hue = CIFilter(name: "CIHueAdjust") {
                hue.setValue(Float.pi, forKey: kCIInputAngleKey)
                filters.append(hue)
            }
            pv.contentFilters = filters
            pv.backgroundColor = NSColor(white: 0.87, alpha: 1)
        } else {
            pv.contentFilters = []
            pv.backgroundColor = Self.background
        }
    }

    // MARK: - 载入与刷新

    private func reloadIfNeeded() {
        guard let url = workspace.pdfURL, FileManager.default.fileExists(atPath: url.path) else {
            if pdfView.document != nil { pdfView.document = nil }
            loadedVersion = -1
            loadedURL = nil
            updateState()
            return
        }
        let version = workspace.pdfVersion
        if version == loadedVersion && url == loadedURL && pdfView.document != nil { return }
        loadedVersion = version
        loadedURL = url
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
            guard let self, !Task.isCancelled, let data, let doc = PDFDocument(data: data) else { return }
            self.install(doc)
        }
    }

    private struct ViewSnapshot {
        var autoScales: Bool
        var scale: CGFloat
        var origin: NSPoint
        var displayMode: PDFDisplayMode
    }

    private func snapshot(of pv: PDFView) -> ViewSnapshot {
        let origin = pv.documentView?.enclosingScrollView?.contentView.bounds.origin ?? .zero
        return ViewSnapshot(autoScales: pv.autoScales, scale: pv.scaleFactor, origin: origin, displayMode: pv.displayMode)
    }

    private func apply(_ s: ViewSnapshot, to pv: PDFView) {
        pv.displayMode = s.displayMode
        pv.autoScales = s.autoScales
        if !s.autoScales { pv.scaleFactor = s.scale }
        pv.layoutDocumentView()
        if let sv = pv.documentView?.enclosingScrollView {
            sv.contentView.scroll(to: s.origin)
            sv.reflectScrolledClipView(sv.contentView)
        }
    }

    /// 双缓冲替换：新文档先在旧视图下方渲染好，再移除旧视图，避免闪烁
    private func install(_ doc: PDFDocument) {
        removeHighlights()
        let old = pdfView!
        if old.document == nil || old.window == nil {
            old.document = doc
            updateState()
            afterInstall()
            return
        }
        let snap = snapshot(of: old)
        let pv = makePDFView()
        pv.frame = holder.bounds
        holder.addSubview(pv, positioned: .below, relativeTo: old)
        pv.document = doc
        apply(snap, to: pv)
        setPrimary(pv)
        let oldHadFocus: Bool = {
            guard let fr = view.window?.firstResponder as? NSView else { return false }
            return fr === old || fr.isDescendant(of: old)
        }()
        // 恢复滚动位置不会发出“翻页”通知，页码要另外刷新
        DispatchQueue.main.async { [weak self] in self?.updateState() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            old.removeFromSuperview()
            old.document = nil
            if oldHadFocus, let pv = self?.pdfView { pv.window?.makeFirstResponder(pv) }
            self?.updateState()
        }
        afterInstall()
    }

    private func afterInstall() {
        // 默认停在编译前的阅读位置；只有正在编辑器里改正文时才跟到光标处
        if state.followCursor && workspace.showPDF && workspace.pdfShouldFollowCursor
            && workspace.editorHost?.isEditorFocused == true {
            workspace.forwardSync(auto: true)
        }
    }

    // MARK: - PDFHost

    func reveal(boxes: [SyncTeXBox], flash: Bool) {
        guard let pv = pdfView, let doc = pv.document, let first = boxes.first,
              first.page >= 1, first.page <= doc.pageCount, let page = doc.page(at: first.page - 1) else { return }
        let mb = page.bounds(for: .mediaBox)
        let rects: [NSRect] = boxes.filter { $0.page == first.page }.prefix(12).map { b in
            let height = b.height > 0.5 ? b.height : 9
            let width = b.width > 0.5 ? b.width : 30
            return NSRect(x: mb.minX + b.h - 1.5, y: mb.minY + mb.height - b.v - 2.5, width: width + 3, height: height + 4)
        }
        guard let firstRect = rects.first else { return }
        let union = rects.dropFirst().reduce(firstRect) { $0.union($1) }
        let inView = pv.convert(union, from: page)
        let visible = pv.bounds.insetBy(dx: 0, dy: min(60, pv.bounds.height * 0.1))
        if !visible.contains(inView) {
            let viewHeightInPage = pv.bounds.height / max(pv.scaleFactor, 0.01)
            let top = min(mb.maxY, union.midY + viewHeightInPage / 2)
            pv.go(to: PDFDestination(page: page, at: NSPoint(x: kPDFDestinationUnspecifiedValue, y: top)))
        }
        if flash { addHighlights(rects, on: page) }
    }

    func printDocument() {
        guard let doc = pdfView.document, let window = view.window else {
            workspace.flash("还没有 PDF，请先编译")
            return
        }
        guard let op = doc.printOperation(for: NSPrintInfo.shared, scalingMode: .pageScaleDownToFit, autoRotate: true) else { return }
        op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    private func addHighlights(_ rects: [NSRect], on page: PDFPage) {
        removeHighlights()
        for r in rects {
            let a = SyncHighlightAnnotation(bounds: r, forType: .square, withProperties: nil)
            page.addAnnotation(a)
            highlights.append((a, page))
        }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.removeHighlights() }
        }
        highlightWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    private func removeHighlights() {
        highlightWork?.cancel()
        highlightWork = nil
        for (a, page) in highlights { page.removeAnnotation(a) }
        highlights.removeAll()
    }

    // MARK: - 操作

    func zoom(in zoomIn: Bool) {
        if zoomIn { pdfView.zoomIn(nil) } else { pdfView.zoomOut(nil) }
    }

    func fitWidth() {
        pdfView.autoScales = true
    }

    func fitPage() {
        guard let page = visiblePage(of: pdfView) else { return }
        let b = page.bounds(for: pdfView.displayBox)
        let size = pdfView.bounds.size
        guard b.width > 0, b.height > 0 else { return }
        let scale = min((size.width - 40) / b.width, (size.height - 30) / b.height)
        pdfView.autoScales = false
        pdfView.scaleFactor = max(0.1, scale)
        pdfView.go(to: page)
    }

    func toggleFollow() {
        state.followCursor.toggle()
        AppSettings.shared.followCursor = state.followCursor
        if state.followCursor { workspace.forwardSync(auto: true) }
    }

    func toggleNightMode() {
        state.nightMode.toggle()
        AppSettings.shared.pdfNightMode = state.nightMode
        for case let pv as PDFView in holder.subviews { applyNightMode(to: pv) }
    }

    private func syncSettings() {
        let s = AppSettings.shared
        if s.followCursor != state.followCursor { state.followCursor = s.followCursor }
        if s.pdfNightMode != state.nightMode {
            state.nightMode = s.pdfNightMode
            for case let pv as PDFView in holder.subviews { applyNightMode(to: pv) }
        }
    }

    /// 项目目录中的 PDF（如果编译时复制了一份）
    var userFacingPDF: URL? {
        guard let pdf = workspace.pdfURL else { return nil }
        if let root = workspace.lastCompiledRoot {
            let copy = root.deletingPathExtension().appendingPathExtension("pdf")
            if FileManager.default.fileExists(atPath: copy.path) { return copy }
        }
        return pdf
    }

    func openExternally() {
        guard let url = userFacingPDF else {
            workspace.flash("还没有 PDF，请先编译")
            return
        }
        NSWorkspace.shared.open(url)
    }

    // MARK: - 右键菜单

    private func contextMenu(for event: NSEvent) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ represented: Any? = nil, state: Bool = false) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = represented
            item.state = state ? .on : .off
            menu.addItem(item)
        }
        if pdfView.document != nil {
            add("在源码中显示", #selector(menuInverseSync(_:)), event)
            menu.addItem(.separator())
            add("放大", #selector(menuZoomIn(_:)))
            add("缩小", #selector(menuZoomOut(_:)))
            add("适合宽度", #selector(menuFitWidth(_:)), state: pdfView.autoScales)
            add("适合整页", #selector(menuFitPage(_:)))
            menu.addItem(.separator())
            add("单页连续", #selector(menuSinglePage(_:)), state: pdfView.displayMode == .singlePageContinuous)
            add("双页连续", #selector(menuTwoPages(_:)), state: pdfView.displayMode == .twoUpContinuous)
            menu.addItem(.separator())
            add("夜间模式", #selector(menuNight(_:)), state: state.nightMode)
            add("编译后跟随光标", #selector(menuFollow(_:)), state: state.followCursor)
            menu.addItem(.separator())
            add("在“预览”中打开", #selector(menuOpenExternal(_:)))
            add("在访达中显示", #selector(menuReveal(_:)))
            add("打印…", #selector(menuPrint(_:)))
        } else {
            add("编译", #selector(menuCompile(_:)))
        }
        return menu
    }

    @objc private func menuInverseSync(_ sender: NSMenuItem) {
        if let e = sender.representedObject as? NSEvent { pdfView.inverseSync(at: e) }
    }
    @objc private func menuZoomIn(_ sender: Any?) { zoom(in: true) }
    @objc private func menuZoomOut(_ sender: Any?) { zoom(in: false) }
    @objc private func menuFitWidth(_ sender: Any?) { fitWidth() }
    @objc private func menuFitPage(_ sender: Any?) { fitPage() }
    @objc private func menuSinglePage(_ sender: Any?) { pdfView.displayMode = .singlePageContinuous }
    @objc private func menuTwoPages(_ sender: Any?) { pdfView.displayMode = .twoUpContinuous }
    @objc private func menuNight(_ sender: Any?) { toggleNightMode() }
    @objc private func menuFollow(_ sender: Any?) { toggleFollow() }
    @objc private func menuOpenExternal(_ sender: Any?) { openExternally() }
    @objc private func menuReveal(_ sender: Any?) {
        if let u = userFacingPDF { NSWorkspace.shared.activateFileViewerSelecting([u]) }
    }
    @objc private func menuPrint(_ sender: Any?) { printDocument() }
    @objc private func menuCompile(_ sender: Any?) { workspace.compile() }
}

// MARK: - SwiftUI 浮层

struct PDFControlActions {
    var zoomIn: () -> Void
    var zoomOut: () -> Void
    var fitWidth: () -> Void
    var fitPage: () -> Void
    var toggleFollow: () -> Void
    var toggleNight: () -> Void
    var openExternal: () -> Void
}

struct PDFControlsView: View {
    let state: PDFViewState
    let actions: PDFControlActions

    var body: some View {
        if state.hasDocument {
            HStack(spacing: 2) {
                IconButton(symbol: "minus.magnifyingglass", help: "缩小", action: actions.zoomOut)
                Button(action: actions.fitWidth) {
                    Text(state.autoScales ? "适合宽度" : "\(state.scalePercent)%")
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .frame(minWidth: 52)
                }
                .buttonStyle(.plain)
                .help("点击恢复为适合宽度")
                IconButton(symbol: "plus.magnifyingglass", help: "放大", action: actions.zoomIn)
                IconButton(symbol: "arrow.up.and.down.square", help: "适合整页", action: actions.fitPage)
                Divider().frame(height: 14).padding(.horizontal, 4)
                Text("\(state.pageIndex + 1) / \(state.pageCount)")
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                Divider().frame(height: 14).padding(.horizontal, 4)
                IconButton(symbol: state.followCursor ? "location.fill" : "location",
                           help: state.followCursor ? "编译后自动跳到光标处（已开启）" : "编译后自动跳到光标处（已关闭）",
                           active: state.followCursor, action: actions.toggleFollow)
                IconButton(symbol: state.nightMode ? "moon.fill" : "moon", help: "夜间模式",
                           active: state.nightMode, action: actions.toggleNight)
                IconButton(symbol: "arrow.up.forward.square", help: "在“预览”中打开", action: actions.openExternal)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .floatingCapsule()
            .fixedSize()
        }
    }
}

struct PDFEmptyStateView: View {
    let workspace: Workspace
    let state: PDFViewState

    var body: some View {
        if !state.hasDocument {
            VStack(spacing: 14) {
                switch workspace.compileStatus {
                case .running:
                    ProgressView().controlSize(.regular)
                    Text("正在编译…").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                case .failed(_, let errors, _, _):
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(.orange)
                    Text("编译失败（\(errors) 个错误）").font(.system(size: 14, weight: .medium))
                    Button("查看第一个错误") { workspace.goToNextIssue() }
                        .controlSize(.large)
                case .launchFailed(let message):
                    Image(systemName: "wrench.and.screwdriver")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("无法启动编译").font(.system(size: 14, weight: .medium))
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                default:
                    Image(systemName: "doc.richtext")
                        .font(.system(size: 44, weight: .ultraLight))
                        .foregroundStyle(.tertiary)
                    Text("还没有 PDF").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                    Button {
                        workspace.compile()
                    } label: {
                        Label("编译", systemImage: "play.fill")
                    }
                    .controlSize(.large)
                    Text("快捷键 ⌘R").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
            }
            .padding(24)
            .frame(maxWidth: 360)
        }
    }
}

struct CompileBannerView: View {
    let workspace: Workspace
    let state: PDFViewState

    var body: some View {
        if state.hasDocument, case .failed(_, let errors, _, _) = workspace.compileStatus {
            Button {
                workspace.goToNextIssue()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                    Text("编译出错（\(errors) 个错误），PDF 可能不是最新的")
                        .font(.system(size: 11.5))
                        .lineLimit(1)
                    Text("查看").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Color.accentColor)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .floatingCapsule()
            }
            .buttonStyle(.plain)
            .fixedSize()
        }
    }
}
