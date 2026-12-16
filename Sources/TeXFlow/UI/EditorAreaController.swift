import AppKit
import SwiftUI
import TeXFlowCore

/// 编辑区：标签栏 + 编辑器 + 可折叠的编译日志 + 状态栏
@MainActor
final class EditorAreaController: NSViewController, NSSplitViewDelegate {
    let workspace: Workspace
    let editorContainer: EditorContainerView
    let logPanel = LogPanelView()
    private let innerSplit = NSSplitView()
    private var loops: [ObservationLoop] = []
    private var logHeight: CGFloat = 200

    init(workspace: Workspace) {
        self.workspace = workspace
        self.editorContainer = EditorContainerView(workspace: workspace)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 600))

        let tabBar = NSHostingView(rootView: TabBarView(workspace: workspace))
        tabBar.translatesAutoresizingMaskIntoConstraints = false
        let status = NSHostingView(rootView: StatusBarView(workspace: workspace))
        status.translatesAutoresizingMaskIntoConstraints = false
        let toast = NSHostingView(rootView: ToastView(workspace: workspace).animation(.easeOut(duration: 0.2), value: workspace.flashMessage))
        toast.sizingOptions = [.intrinsicContentSize]
        toast.translatesAutoresizingMaskIntoConstraints = false

        let topLine = Self.separator()
        let bottomLine = Self.separator()

        innerSplit.isVertical = false
        innerSplit.dividerStyle = .thin
        innerSplit.delegate = self
        innerSplit.translatesAutoresizingMaskIntoConstraints = false
        innerSplit.addArrangedSubview(editorContainer)
        innerSplit.addArrangedSubview(logPanel)
        innerSplit.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        innerSplit.setHoldingPriority(.defaultHigh, forSubviewAt: 1)
        logPanel.isHidden = true
        logPanel.onClose = { [weak self] in self?.workspace.showLog = false }

        for v in [tabBar, topLine, innerSplit, bottomLine, status, toast] { root.addSubview(v) }
        NSLayoutConstraint.activate([
            tabBar.topAnchor.constraint(equalTo: root.safeAreaLayoutGuide.topAnchor),
            tabBar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            tabBar.heightAnchor.constraint(equalToConstant: 34),
            topLine.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            topLine.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            topLine.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            innerSplit.topAnchor.constraint(equalTo: topLine.bottomAnchor),
            innerSplit.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            innerSplit.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            bottomLine.topAnchor.constraint(equalTo: innerSplit.bottomAnchor),
            bottomLine.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            bottomLine.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            status.topAnchor.constraint(equalTo: bottomLine.bottomAnchor),
            status.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            status.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            status.heightAnchor.constraint(equalToConstant: 26),
            toast.centerXAnchor.constraint(equalTo: innerSplit.centerXAnchor),
            toast.bottomAnchor.constraint(equalTo: innerSplit.bottomAnchor, constant: -16),
        ])
        view = root
    }

    private static func separator() -> NSBox {
        let b = NSBox()
        b.boxType = .separator
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        workspace.editorHost = editorContainer
        logPanel.setText(workspace.logText)
        workspace.logHandler = { [weak self] event in
            guard let self else { return }
            switch event {
            case .reset: self.logPanel.setText("")
            case .append(let s):
                self.logPanel.append(s)
                // 不在编译中（例如载入上次的日志）时立即上色；编译中则等结束后统一上色
                if !self.workspace.compileStatus.isRunning { self.logPanel.colorize() }
            }
        }
        logPanel.logFileURL = { [weak self] in
            guard let self, let root = self.workspace.lastCompiledRoot ?? self.workspace.compileTarget() else { return nil }
            return CompileService.buildDirectory(for: root, hideAux: AppSettings.shared.hideAux)
                .appendingPathComponent(root.deletingPathExtension().lastPathComponent + ".log")
        }
        logPanel.onOpenFile = { [weak self] url in self?.workspace.openFile(url) }
        loops.append(observe({ [weak self] in _ = self?.workspace.showLog }, onChange: { [weak self] in
            self?.applyLogVisibility(animated: true)
        }))
        loops.append(observe({ [weak self] in _ = self?.workspace.compileStatus }, onChange: { [weak self] in
            guard let self, !self.workspace.compileStatus.isRunning else { return }
            self.logPanel.colorize()
        }))
        if let active = workspace.activeFileURL {
            workspace.openFile(active)
        }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        applyLogVisibility(animated: false)
    }

    func shutdown() {
        loops.forEach { $0.cancel() }
        loops.removeAll()
        workspace.logHandler = nil
    }

    private func applyLogVisibility(animated: Bool) {
        let show = workspace.showLog
        guard logPanel.isHidden == show else { return }
        if show {
            logPanel.isHidden = false
            innerSplit.adjustSubviews()
            let total = innerSplit.bounds.height
            let h = min(max(120, logHeight), max(120, total - 160))
            innerSplit.setPosition(total - h - innerSplit.dividerThickness, ofDividerAt: 0)
            // 先让面板完成布局（拿到真实高度）再滚到底，否则会停在内容之后的空白处
            logPanel.layoutSubtreeIfNeeded()
            logPanel.scrollToEnd()
            DispatchQueue.main.async { [weak self] in self?.logPanel.scrollToEnd() }
        } else {
            if logPanel.frame.height > 60 { logHeight = logPanel.frame.height }
            logPanel.isHidden = true
            innerSplit.adjustSubviews()
        }
    }

    // MARK: - NSSplitViewDelegate

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        max(proposedMinimumPosition, 120)
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        min(proposedMaximumPosition, splitView.bounds.height - 80)
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        if !logPanel.isHidden && logPanel.frame.height > 60 { logHeight = logPanel.frame.height }
    }
}

/// 编译日志面板
final class LogPanelView: NSView {
    private let scroll = NSScrollView()
    private let textView = NSTextView()
    var onClose: (() -> Void)?
    var logFileURL: (() -> URL?)?
    var onOpenFile: ((URL) -> Void)?
    private let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setup() {
        let header = NSStackView()
        header.orientation = .horizontal
        header.spacing = 6
        header.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 8)
        header.translatesAutoresizingMaskIntoConstraints = false
        let title = NSTextField(labelWithString: "编译日志")
        title.font = .systemFont(ofSize: 11, weight: .semibold)
        title.textColor = .secondaryLabelColor
        header.addArrangedSubview(title)
        header.addArrangedSubview(NSView())
        header.addArrangedSubview(Self.button("doc.on.doc", "拷贝全部日志", self, #selector(copyAll)))
        header.addArrangedSubview(Self.button("doc.text.magnifyingglass", "打开完整的 .log 文件", self, #selector(openLogFile)))
        header.addArrangedSubview(Self.button("xmark", "关闭日志（⇧⌘Y）", self, #selector(close)))

        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.font = font
        textView.textColor = .secondaryLabelColor
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 8, height: 6)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.usesFindBar = true
        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        addSubview(header)
        addSubview(scroll)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 26),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    private static func button(_ symbol: String, _ tip: String, _ target: AnyObject, _ action: Selector) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip) ?? NSImage(), target: target, action: action)
        b.isBordered = false
        b.bezelStyle = .accessoryBarAction
        b.toolTip = tip
        b.contentTintColor = .secondaryLabelColor
        b.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        b.widthAnchor.constraint(equalToConstant: 22).isActive = true
        return b
    }

    private var isNearBottom: Bool {
        let visible = scroll.contentView.bounds
        return visible.maxY >= textView.frame.height - 40
    }

    func setText(_ s: String) {
        textView.string = s
        textView.font = font
        textView.textColor = .secondaryLabelColor
        colorize()
        scrollToEnd()
    }

    func append(_ s: String) {
        guard let storage = textView.textStorage else { return }
        let follow = isNearBottom
        storage.append(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]))
        if follow { scrollToEnd() }
    }

    func scrollToEnd() {
        let clip = scroll.contentView
        // 面板折叠时高度为 0，此时滚动会把位置设在内容之后；等展开时再滚
        guard !isHiddenOrHasHiddenAncestor, clip.bounds.height > 1,
              let lm = textView.layoutManager, let tc = textView.textContainer else { return }
        lm.ensureLayout(for: tc)
        textView.sizeToFit()
        let y = max(0, textView.frame.height - clip.bounds.height)
        clip.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(clip)
    }

    /// 给错误、警告行上色
    func colorize() {
        guard let storage = textView.textStorage, storage.length > 0 else { return }
        let ns = storage.string as NSString
        storage.beginEditing()
        storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: NSRange(location: 0, length: ns.length))
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines, .substringNotRequired]) { _, range, _, _ in
            let line = ns.substring(with: range)
            if line.hasPrefix("!") || line.contains(":error:") || line.range(of: #"^\S+\.(tex|sty|cls|bib):\d+:"#, options: .regularExpression) != nil
                || line.hasPrefix("ERROR") || line.contains("Fatal error") || line.hasPrefix("Latexmk: Errors") {
                storage.addAttribute(.foregroundColor, value: NSColor.systemRed, range: range)
            } else if line.contains("Warning") || line.hasPrefix("WARN") {
                storage.addAttribute(.foregroundColor, value: NSColor.systemOrange, range: range)
            } else if line.hasPrefix("$ ") || line.hasPrefix("Latexmk:") {
                storage.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
            }
        }
        storage.endEditing()
    }

    @objc private func copyAll() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(textView.string, forType: .string)
    }

    @objc private func openLogFile() {
        guard let url = logFileURL?(), FileManager.default.fileExists(atPath: url.path) else {
            NSSound.beep()
            return
        }
        if let open = onOpenFile { open(url) } else { NSWorkspace.shared.open(url) }
    }

    @objc private func close() { onClose?() }
}
