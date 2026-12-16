import AppKit
import TeXFlowCore

/// 一个打开的文件对应的编辑器：滚动视图 + 文本视图 + 行号栏 + 语法高亮。
@MainActor
final class EditorStack: NSObject, NSTextViewDelegate {
    let document: SourceDocument
    let scrollView = NSScrollView()
    let textView: LaTeXTextView
    let ruler: LineNumberRuler
    let highlighter: SyntaxHighlighter
    private let layoutManager = NSLayoutManager()
    private let container: NSTextContainer
    private weak var workspace: Workspace?
    private var observers: [NSObjectProtocol] = []

    init(document: SourceDocument, workspace: Workspace) {
        self.document = document
        self.workspace = workspace
        let settings = AppSettings.shared
        let theme = EditorTheme.named(settings.themeName)
        let font = settings.editorFont()
        let typo = Self.typography(font: font, settings: settings)
        highlighter = SyntaxHighlighter(language: document.language, theme: theme, font: font, paragraphStyle: typo.style)
        highlighter.baselineOffset = typo.baseline

        container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 6
        layoutManager.allowsNonContiguousLayout = true
        layoutManager.addTextContainer(container)

        // 先着色再挂上排版器，避免整篇文档排版两次
        let storage = document.textStorage
        storage.delegate = highlighter
        highlighter.highlightAll(storage)
        storage.addLayoutManager(layoutManager)

        textView = LaTeXTextView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), textContainer: container)
        scrollView.documentView = textView
        ruler = LineNumberRuler(scrollView: scrollView, textView: textView, theme: theme, fontSize: font.pointSize)
        super.init()

        configureTextView()
        configureScrollView()
        applySettings(rehighlight: false)
        ruler.updateThickness()
    }

    /// 行高与基线：让文字在加高的行中垂直居中
    static func typography(font: NSFont, settings: AppSettings) -> (style: NSParagraphStyle, baseline: CGFloat) {
        let natural = NSLayoutManager().defaultLineHeight(for: font)
        let lineHeight = ceil(natural * settings.lineHeight)
        let ps = NSMutableParagraphStyle()
        ps.minimumLineHeight = lineHeight
        ps.maximumLineHeight = lineHeight
        let space = (" " as NSString).size(withAttributes: [.font: font]).width
        ps.defaultTabInterval = space * CGFloat(settings.tabWidth)
        ps.tabStops = []
        return (ps, (lineHeight - natural) / 2)
    }

    private func configureTextView() {
        let tv = textView
        tv.workspace = workspace
        tv.fileURL = document.url
        let path = document.url.path
        tv.isEditable = !FileManager.default.fileExists(atPath: path) || FileManager.default.isWritableFile(atPath: path)
        tv.highlighter = highlighter
        tv.delegate = self
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.isEditable = true
        tv.isSelectable = true
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.usesFontPanel = false
        tv.usesRuler = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.isAutomaticDataDetectionEnabled = false
        tv.isAutomaticTextCompletionEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.isGrammarCheckingEnabled = false
        tv.allowsDocumentBackgroundColorChange = false
        tv.displaysLinkToolTips = false
        tv.textContainerInset = NSSize(width: 6, height: 12)
        tv.onIssueMarksChanged = { [weak self] in self?.ruler.needsDisplay = true }
    }

    private func configureScrollView() {
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.findBarPosition = .aboveContent
        scrollView.autoresizingMask = [.width, .height]
        scrollView.contentView.postsBoundsChangedNotifications = true
        let token = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification,
                                                           object: scrollView.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.textView.hideCompletion()
                self?.ruler.needsDisplay = true
            }
        }
        observers.append(token)
    }

    func applySettings(rehighlight: Bool) {
        let settings = AppSettings.shared
        let theme = EditorTheme.named(settings.themeName)
        let font = settings.editorFont()
        let typo = Self.typography(font: font, settings: settings)
        highlighter.update(theme: theme, font: font, paragraphStyle: typo.style, baselineOffset: typo.baseline)
        if rehighlight { highlighter.highlightAll(document.textStorage) }
        textView.typingAttributes = highlighter.baseAttributes
        textView.defaultParagraphStyle = typo.style
        textView.theme = theme
        textView.indentUnit = settings.indentUnit
        textView.autoPairEnabled = settings.autoPair
        textView.completionEnabled = settings.autoCompletion && document.language == .latex
        textView.highlightCurrentLine = settings.highlightCurrentLine
        textView.showInlineIssues = settings.inlineIssues
        if textView.isContinuousSpellCheckingEnabled != settings.spellCheck {
            textView.isContinuousSpellCheckingEnabled = settings.spellCheck
        }
        scrollView.backgroundColor = theme.background
        scrollView.rulersVisible = settings.showLineNumbers
        ruler.theme = theme
        ruler.editorFontSize = font.pointSize
        applyWrap(settings.softWrap)
        textView.needsDisplay = true
        ruler.needsDisplay = true
    }

    private func applyWrap(_ wrap: Bool) {
        if wrap {
            guard !container.widthTracksTextView else { return }
            textView.isHorizontallyResizable = false
            scrollView.hasHorizontalScroller = false
            textView.setFrameSize(NSSize(width: scrollView.contentSize.width, height: textView.frame.height))
            container.widthTracksTextView = true
        } else {
            guard container.widthTracksTextView else { return }
            container.widthTracksTextView = false
            container.size = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.isHorizontallyResizable = true
            scrollView.hasHorizontalScroller = true
        }
    }

    func restoreCursor(_ loc: Int?) {
        let len = document.textStorage.length
        let l = min(max(0, loc ?? 0), len)
        textView.setSelectedRange(NSRange(location: l, length: 0))
        guard l > 0 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.scrollView.superview?.layoutSubtreeIfNeeded()
            self.textView.scrollToCenter(self.textView.selectedRange())
        }
    }

    func setIssues(_ issues: [WorkspaceIssue]) {
        var marks: [Int: LineIssueMark] = [:]
        for issue in issues where issue.severity == .error || issue.severity == .warning {
            guard let line = issue.line, line >= 1 else { continue }
            let key = line - 1
            if var m = marks[key] {
                m.count += 1
                if issue.severity < m.severity {
                    m.severity = issue.severity
                    m.message = issue.title
                }
                marks[key] = m
            } else {
                marks[key] = LineIssueMark(severity: issue.severity, message: issue.title, count: 1)
            }
        }
        textView.issueMarks = marks
    }

    func reportCursor() {
        guard let ws = workspace, ws.activeFileURL == document.url else { return }
        let sel = textView.selectedRange()
        let line = highlighter.lineIndex(of: sel.location)
        let start = line < highlighter.lineStarts.count ? highlighter.lineStarts[line] : 0
        let col = max(1, sel.location - start + 1)
        if ws.cursorLine != line + 1 { ws.cursorLine = line + 1 }
        if ws.cursorColumn != col { ws.cursorColumn = col }
        if ws.selectionLength != sel.length { ws.selectionLength = sel.length }
    }

    func tearDown() {
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers.removeAll()
        textView.hideCompletion()
        textView.delegate = nil
        document.textStorage.removeLayoutManager(layoutManager)
        if document.textStorage.delegate === highlighter { document.textStorage.delegate = nil }
        scrollView.removeFromSuperview()
    }

    // MARK: - NSTextViewDelegate

    func textDidChange(_ notification: Notification) {
        workspace?.documentDidChange(document)
        ruler.updateThickness()
        ruler.needsDisplay = true
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        ruler.needsDisplay = true
        reportCursor()
    }

    func undoManager(for view: NSTextView) -> UndoManager? {
        document.undoManager
    }

    /// 拼写检查：忽略命令、公式、引用、注释等非正文内容
    func textView(_ view: NSTextView, didCheckTextIn range: NSRange, types checkingTypes: NSTextCheckingTypes,
                  options: [NSSpellChecker.OptionKey: Any], results: [NSTextCheckingResult],
                  orthography: NSOrthography, wordCount: Int) -> [NSTextCheckingResult] {
        guard document.language != .plain else { return results }
        var cache: [Int: [(NSRange, TokenKind)]] = [:]
        let storage = document.textStorage
        return results.filter { r in
            guard r.resultType == .spelling || r.resultType == .grammar else { return true }
            let line = highlighter.lineIndex(of: r.range.location)
            let tokens: [(NSRange, TokenKind)]
            if let t = cache[line] {
                tokens = t
            } else {
                tokens = highlighter.tokens(inLine: line, storage: storage)
                cache[line] = tokens
            }
            return !tokens.contains { tr, kind in
                kind != .sectionTitle && NSIntersectionRange(tr, r.range).length > 0
            }
        }
    }
}

/// 编辑区：为每个打开的文件维护一个 EditorStack，只显示当前文件。
@MainActor
final class EditorContainerView: NSView, EditorHost {
    private weak var workspace: Workspace?
    private var stacks: [URL: EditorStack] = [:]
    private(set) var current: EditorStack?
    private var lastIssues: [WorkspaceIssue] = []
    private let placeholder = NSStackView()
    nonisolated(unsafe) private var settingsToken: NSObjectProtocol?

    init(workspace: Workspace) {
        self.workspace = workspace
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        setupPlaceholder()
        settingsToken = NotificationCenter.default.addObserver(forName: .editorSettingsChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                for s in self.stacks.values { s.applySettings(rehighlight: true) }
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if let t = settingsToken { NotificationCenter.default.removeObserver(t) }
    }

    private func setupPlaceholder() {
        let icon = NSImageView(image: NSImage(systemSymbolName: "doc.text", accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 40, weight: .light)
        icon.contentTintColor = .tertiaryLabelColor
        let title = NSTextField(labelWithString: "没有打开的文件")
        title.font = .systemFont(ofSize: 15, weight: .medium)
        title.textColor = .secondaryLabelColor
        let hint = NSTextField(labelWithString: "从左侧文件列表中选择一个文件，或按 ⌘N 新建文件")
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .tertiaryLabelColor
        placeholder.orientation = .vertical
        placeholder.alignment = .centerX
        placeholder.spacing = 10
        placeholder.addArrangedSubview(icon)
        placeholder.addArrangedSubview(title)
        placeholder.addArrangedSubview(hint)
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        addSubview(placeholder)
        NSLayoutConstraint.activate([
            placeholder.centerXAnchor.constraint(equalTo: centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -20),
        ])
    }

    private func updatePlaceholder() {
        placeholder.isHidden = current != nil
    }

    var activeTextView: LaTeXTextView? { current?.textView }

    // MARK: - EditorHost

    func show(document: SourceDocument) {
        let stack: EditorStack
        if let s = stacks[document.url] {
            stack = s
        } else {
            guard let ws = workspace else { return }
            stack = EditorStack(document: document, workspace: ws)
            stacks[document.url] = stack
            stack.scrollView.frame = bounds
            addSubview(stack.scrollView, positioned: .below, relativeTo: placeholder)
            stack.setIssues(lastIssues.filter { $0.fileURL == document.url })
            stack.restoreCursor(ws.savedCursor(for: document.url))
        }
        let hadFocus: Bool
        if let cur = current, let tv = window?.firstResponder as? NSTextView {
            hadFocus = tv === cur.textView
        } else {
            hadFocus = true
        }
        if current !== stack { current?.textView.hideCompletion() }
        for s in stacks.values { s.scrollView.isHidden = s !== stack }
        current = stack
        updatePlaceholder()
        if hadFocus { window?.makeFirstResponder(stack.textView) }
        stack.reportCursor()
    }

    func closeEditor(for url: URL) {
        guard let s = stacks.removeValue(forKey: url) else { return }
        s.tearDown()
        if current === s { current = nil }
        updatePlaceholder()
    }

    func textView(for url: URL) -> LaTeXTextView? {
        stacks[url]?.textView
    }

    func reveal(url: URL, line: Int, column: Int?, length: Int, flash: Bool) {
        guard let s = stacks[url] else { return }
        DispatchQueue.main.async { [weak self] in
            self?.layoutSubtreeIfNeeded()
            s.textView.reveal(line: line, column: column, length: length, flash: flash)
        }
    }

    func updateIssueMarkers(_ issues: [WorkspaceIssue]) {
        lastIssues = issues
        for (url, s) in stacks {
            s.setIssues(issues.filter { $0.fileURL == url })
        }
    }

    func focusEditor() {
        if let tv = current?.textView { window?.makeFirstResponder(tv) }
    }

    var isEditorFocused: Bool {
        guard let tv = current?.textView, let fr = window?.firstResponder else { return false }
        return fr === tv
    }
}
