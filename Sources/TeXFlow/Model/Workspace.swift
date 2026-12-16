import AppKit
import Observation
import TeXFlowCore

enum SidebarTab: String, CaseIterable, Identifiable {
    case files, outline, issues, search
    var id: String { rawValue }
    var title: String {
        switch self {
        case .files: return "文件"
        case .outline: return "大纲"
        case .issues: return "问题"
        case .search: return "搜索"
        }
    }
    var symbol: String {
        switch self {
        case .files: return "folder"
        case .outline: return "list.bullet.indent"
        case .issues: return "exclamationmark.triangle"
        case .search: return "magnifyingglass"
        }
    }
}

enum CompileStatus: Equatable {
    case idle
    case running(start: Date, file: String)
    case succeeded(duration: TimeInterval, warnings: Int, file: String)
    case failed(duration: TimeInterval, errors: Int, warnings: Int, file: String)
    case launchFailed(message: String)

    var isRunning: Bool {
        if case .running = self { return true }
        return false
    }
}

struct WorkspaceIssue: Identifiable, Hashable {
    let id = UUID()
    var severity: IssueSeverity
    var message: String
    var fileURL: URL?
    var line: Int?
    var detail: String?
    /// 中文解释（常见报错才有）
    var explanation: String?

    /// 界面上显示的标题：优先中文解释
    var title: String { explanation ?? message }
}

struct OutlineItem: Identifiable, Hashable {
    let id: String
    var kind: OutlineKind
    var title: String
    var fileURL: URL
    var line: Int
    var depth: Int
}

struct LabelItem: Hashable {
    var name: String
    var fileURL: URL
    var line: Int
    var environment: String?
    var context: String
}

struct CitationItem: Hashable {
    var entry: BibEntry
    var fileURL: URL
}

struct SearchResult: Identifiable, Hashable {
    let id = UUID()
    var fileURL: URL
    var line: Int
    var lineText: String
    var matchLocation: Int // 行内 UTF-16 偏移
    var matchLength: Int
}

enum LogEvent {
    case reset
    case append(String)
}

/// 编辑器一侧需要实现的接口
@MainActor
protocol EditorHost: AnyObject {
    func show(document: SourceDocument)
    func closeEditor(for url: URL)
    func textView(for url: URL) -> LaTeXTextView?
    func reveal(url: URL, line: Int, column: Int?, length: Int, flash: Bool)
    func updateIssueMarkers(_ issues: [WorkspaceIssue])
    func focusEditor()
    /// 键盘焦点是否在编辑器里（用户正在改源码）
    var isEditorFocused: Bool { get }
}

/// PDF 预览一侧需要实现的接口
@MainActor
protocol PDFHost: AnyObject {
    func reveal(boxes: [SyncTeXBox], flash: Bool)
    func printDocument()
}

/// 一个项目窗口的全部状态。
@Observable
@MainActor
final class Workspace {
    let rootURL: URL
    var displayName: String { rootURL.lastPathComponent }

    // 文件
    var fileTree: [FileNode] = []
    var mainFileURL: URL?
    var openTabs: [URL] = []
    var activeFileURL: URL?
    var dirtyFiles: Set<URL> = []
    @ObservationIgnored private(set) var documents: [URL: SourceDocument] = [:]

    // 编译
    var compileStatus: CompileStatus = .idle
    var issues: [WorkspaceIssue] = []
    var lastCompiledRoot: URL?
    /// 问题列表来自上次会话的日志（尚未在本次会话中编译）
    var loadedPreviousLog = false
    var pdfURL: URL?
    var pdfVersion = 0
    var engineChoice: EngineChoice = .auto
    var lastEngine: TeXEngine?
    var autoCompileMode: AutoCompileMode = AppSettings.shared.compileMode
    @ObservationIgnored var logText = ""

    // 索引
    var outline: [OutlineItem] = []
    @ObservationIgnored var labels: [LabelItem] = []
    @ObservationIgnored var citations: [CitationItem] = []
    @ObservationIgnored var userCommands: [CommandDef] = []
    @ObservationIgnored var userEnvironments: [String] = []

    // 界面
    var sidebarTab: SidebarTab = .files
    var showPDF = true
    var showLog = false
    var showCodex = false
    var cursorLine = 1
    var cursorColumn = 1
    var selectionLength = 0
    var wordCount = WordCountResult()
    var searchQuery = ""
    var searchCaseSensitive = false
    var searchResults: [SearchResult] = []
    var isSearching = false
    /// 每次需要把焦点移到搜索框时加一
    var focusSearchToken = 0
    var flashMessage: String?

    // 与 AppKit 视图的桥接
    @ObservationIgnored weak var editorHost: EditorHost?
    @ObservationIgnored weak var pdfHost: PDFHost?
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored var logHandler: ((LogEvent) -> Void)?
    @ObservationIgnored var revealSidebar: (() -> Void)?

    @ObservationIgnored let compiler = CompileService()
    @ObservationIgnored private var watcher: DirectoryWatcher?
    @ObservationIgnored private var idleWork: DispatchWorkItem?
    @ObservationIgnored private var reindexWork: DispatchWorkItem?
    @ObservationIgnored private var wordCountWork: DispatchWorkItem?
    @ObservationIgnored private var treeWork: DispatchWorkItem?
    @ObservationIgnored private var flashWork: DispatchWorkItem?
    @ObservationIgnored private var pendingCompile = false
    /// 正在进行 / 排队的编译是不是接受 Codex 的修改后触发的
    @ObservationIgnored private var compileFromCodex = false
    @ObservationIgnored private var pendingFromCodex = false
    /// 刚完成的这次编译之后，PDF 是否要跟到光标处：
    /// 只有在编辑器里改正文时才跟；Codex 的修改、导言区的修改都保持当前的阅读位置
    @ObservationIgnored private(set) var pdfShouldFollowCursor = false
    @ObservationIgnored var codexCompileWork: DispatchWorkItem?
    @ObservationIgnored private var _codexChat: CodexChat?
    /// 用到时才创建（读取对话记录）
    var codexChat: CodexChat {
        if let c = _codexChat { return c }
        let c = CodexChat(workspace: self)
        _codexChat = c
        return c
    }
    @ObservationIgnored private var state: ProjectState
    @ObservationIgnored private var issueCursor = -1
    @ObservationIgnored private var indexGeneration = 0

    init(root: URL) {
        rootURL = root.standardizedFileURL
        state = ProjectStore.state(for: rootURL)
        engineChoice = state.engine
        showPDF = state.showPDF
        showCodex = state.showCodex ?? false
        fileTree = ProjectScanner.scan(root: rootURL)

        if let m = state.mainFile {
            let u = rootURL.appendingPathComponent(m).standardizedFileURL
            if FileManager.default.fileExists(atPath: u.path) { mainFileURL = u }
        }
        if mainFileURL == nil { mainFileURL = ProjectScanner.guessMainFile(root: rootURL, nodes: fileTree) }

        // 恢复标签页
        for rel in state.openTabs {
            let u = rootURL.appendingPathComponent(rel).standardizedFileURL
            if FileManager.default.fileExists(atPath: u.path), !openTabs.contains(u) { openTabs.append(u) }
        }
        if let a = state.activeFile {
            let u = rootURL.appendingPathComponent(a).standardizedFileURL
            if openTabs.contains(u) { activeFileURL = u }
        }
        if openTabs.isEmpty, let m = mainFileURL {
            openTabs = [m]
        } else if openTabs.isEmpty, let firstTex = ProjectScanner.flatten(fileTree).first(where: { $0.kind == .tex }) {
            openTabs = [firstTex.url]
        }
        if activeFileURL == nil { activeFileURL = openTabs.first }

        // 上次编译的 PDF
        if let target = mainFileURL ?? activeFileURL {
            let pdf = CompileService.buildDirectory(for: target, hideAux: AppSettings.shared.hideAux)
                .appendingPathComponent(target.deletingPathExtension().lastPathComponent + ".pdf")
            if FileManager.default.fileExists(atPath: pdf.path) {
                pdfURL = pdf
                lastCompiledRoot = target
            }
        }

        watcher = DirectoryWatcher(url: rootURL) { [weak self] paths in
            MainActor.assumeIsolated { self?.handleFileEvents(paths) }
        }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let m = AppSettings.shared.compileMode
                if m != self.autoCompileMode { self.autoCompileMode = m }
            }
        }
        scheduleReindex(delay: 0.05)
    }

    /// 窗口打开后调用：如果还没有 PDF，就自动编译一次
    func didAppear() {
        // “自动”引擎：打开时就根据 % !TEX program / 宏包推断出实际引擎并显示出来
        if engineChoice == .auto, lastEngine == nil, let target = compileTarget() {
            lastEngine = resolveEngine(for: target)
        }
        // 还没有 PDF（新项目或第一次打开）：只要不是“手动编译”，就先编译一次
        if pdfURL == nil && autoCompileMode != .off && compileTarget() != nil {
            compile(auto: true)
        } else if pdfURL != nil {
            loadPreviousIssues()
        }
        scheduleWordCount()
    }

    /// 打开项目时已有上次编译的 PDF：读取上次的日志填充问题列表，而不是显示“还没有编译”
    private func loadPreviousIssues() {
        guard let target = lastCompiledRoot ?? mainFileURL else { return }
        let dir = CompileService.buildDirectory(for: target, hideAux: AppSettings.shared.hideAux)
        let job = target.deletingPathExtension().lastPathComponent
        let logURL = dir.appendingPathComponent(job + ".log")
        let blgURL = dir.appendingPathComponent(job + ".blg")
        let cwd = target.deletingLastPathComponent()
        Task { @MainActor [weak self] in
            let loaded: (issues: [LogIssue], text: String)? = await Task.detached(priority: .utility) {
                guard let d = try? Data(contentsOf: logURL) else { return nil }
                let text = String(decoding: d, as: UTF8.self)
                var list = LaTeXLogParser.parse(text)
                if let b = try? Data(contentsOf: blgURL) { list += BibLogParser.parse(String(decoding: b, as: UTF8.self)) }
                return (list, text)
            }.value
            guard let self, let loaded, self.issues.isEmpty, !self.compileStatus.isRunning else { return }
            if case .idle = self.compileStatus {} else { return }
            let parsed = loaded.issues
            // 日志面板先显示上次的完整 .log，方便查看
            if self.logText.isEmpty {
                let header = "（上次编译的日志：\(logURL.lastPathComponent)）\n\n"
                self.logText = header + loaded.text
                self.logHandler?(.reset)
                self.logHandler?(.append(self.logText))
            }
            var list = parsed.map { self.makeIssue($0, cwd: cwd, target: target) }
            list.sort { $0.severity < $1.severity }
            self.loadedPreviousLog = true
            self.issues = list
            self.editorHost?.updateIssueMarkers(list)
        }
    }

    func shutdown() {
        _codexChat?.shutdown()
        persistState()
        watcher?.stop()
        watcher = nil
        compiler.cancel()
    }

    // MARK: - 文档

    func document(for url: URL) -> SourceDocument? {
        let u = url.standardizedFileURL
        if let d = documents[u] { return d }
        do {
            let d = try SourceDocument(url: u)
            documents[u] = d
            return d
        } catch {
            presentError("无法打开 \(u.lastPathComponent)", detail: error.localizedDescription)
            return nil
        }
    }

    var activeDocument: SourceDocument? { activeFileURL.flatMap { documents[$0] } }

    func openFile(_ url: URL, line: Int? = nil, column: Int? = nil, length: Int = 0, flash: Bool = false) {
        let u = url.standardizedFileURL
        let kind = FileKind(url: u, isDirectory: false)
        if !kind.isEditable && kind != .other {
            NSWorkspace.shared.open(u)
            return
        }
        guard let doc = document(for: u) else { return }
        if !openTabs.contains(u) {
            if let a = activeFileURL, let idx = openTabs.firstIndex(of: a) {
                openTabs.insert(u, at: idx + 1)
            } else {
                openTabs.append(u)
            }
        }
        if activeFileURL != u {
            rememberCursor()
            activeFileURL = u
        }
        editorHost?.show(document: doc)
        if let line {
            editorHost?.reveal(url: u, line: line, column: column, length: length, flash: flash)
        }
        persistState()
        scheduleWordCount()
    }

    func closeTab(_ url: URL) {
        if let doc = documents[url], doc.isDirty {
            if autoCompileMode == .live {
                save(doc)
            } else {
                let alert = NSAlert()
                alert.messageText = "是否保存对「\(url.lastPathComponent)」的修改？"
                alert.informativeText = "如果不保存，修改将会丢失。"
                alert.addButton(withTitle: "保存")
                alert.addButton(withTitle: "取消")
                alert.addButton(withTitle: "不保存")
                switch alert.runModal() {
                case .alertFirstButtonReturn: save(doc)
                case .alertSecondButtonReturn: return
                default: break
                }
            }
        }
        rememberCursor(for: url)
        let idx = openTabs.firstIndex(of: url)
        openTabs.removeAll { $0 == url }
        documents.removeValue(forKey: url)
        dirtyFiles.remove(url)
        editorHost?.closeEditor(for: url)
        if activeFileURL == url {
            if let idx, !openTabs.isEmpty {
                let next = openTabs[min(idx, openTabs.count - 1)]
                activeFileURL = nil
                openFile(next)
            } else {
                activeFileURL = nil
            }
        }
        persistState()
    }

    func closeActiveTab() -> Bool {
        guard let a = activeFileURL, openTabs.count > 1 else { return false }
        closeTab(a)
        return true
    }

    func selectTab(offset: Int) {
        guard let a = activeFileURL, let idx = openTabs.firstIndex(of: a), !openTabs.isEmpty else { return }
        let n = (idx + offset + openTabs.count) % openTabs.count
        openFile(openTabs[n])
    }

    /// 编辑器每次修改文本时调用
    func documentDidChange(_ doc: SourceDocument) {
        guard !doc.isLoading else { return }
        if !doc.isDirty { doc.isDirty = true }
        if !dirtyFiles.contains(doc.url) { dirtyFiles.insert(doc.url) }
        scheduleIdleWork()
        scheduleReindex()
        if doc.url == activeFileURL { scheduleWordCount() }
    }

    private func scheduleIdleWork() {
        idleWork?.cancel()
        guard autoCompileMode == .live else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.saveAll()
                self.compile(auto: true)
            }
        }
        idleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + AppSettings.shared.compileDelay, execute: work)
    }

    @discardableResult
    func save(_ doc: SourceDocument) -> Bool {
        do {
            try doc.save()
            dirtyFiles.remove(doc.url)
            return true
        } catch {
            presentError("保存 \(doc.name) 失败", detail: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    func saveAll() -> Bool {
        var ok = true
        for doc in documents.values where doc.isDirty {
            ok = save(doc) && ok
        }
        return ok
    }

    /// ⌘S
    func saveCommand() {
        idleWork?.cancel()
        saveAll()
        if autoCompileMode != .off { compile(auto: true) }
    }

    var hasUnsavedChanges: Bool { documents.values.contains { $0.isDirty } }

    // MARK: - 编译

    /// 当前应该编译的根文件：魔法注释 root > 当前文件（若含 \documentclass）> 项目主文件
    func compileTarget() -> URL? {
        if let active = activeFileURL, FileKind(url: active, isDirectory: false) == .tex {
            let text = documents[active]?.text ?? (try? SourceDocument.read(url: active).text) ?? ""
            if let root = MagicComments.parse(text).root {
                let u = URL(fileURLWithPath: root, relativeTo: active.deletingLastPathComponent()).standardizedFileURL
                if FileManager.default.fileExists(atPath: u.path) { return u }
            }
            if Self.hasDocumentClass(text) { return active }
        }
        if let m = mainFileURL { return m }
        if let active = activeFileURL, active.pathExtension.lowercased() == "tex" { return active }
        return nil
    }

    static func hasDocumentClass(_ text: String) -> Bool {
        var count = 0
        var found = false
        text.enumerateLines { line, stop in
            count += 1
            if count > 400 { stop = true; return }
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("%") { return }
            if t.contains("\\documentclass") { found = true; stop = true }
            if t.contains("\\begin{document}") { stop = true }
        }
        return found
    }

    func resolveEngine(for target: URL) -> TeXEngine {
        if let e = engineChoice.engine { return e }
        let text = documents[target]?.text ?? (try? SourceDocument.read(url: target).text) ?? ""
        if let e = MagicComments.parse(text).engine { return e }
        if let e = EngineDetector.detect(in: text) { return e }
        return AppSettings.shared.defaultEngine.engine ?? .pdflatex
    }

    func compile(auto: Bool = false, fromCodex: Bool = false) {
        idleWork?.cancel()
        guard let target = compileTarget() else {
            if !auto { flash("没有找到可编译的 .tex 文件") }
            return
        }
        saveAll()
        if compiler.isRunning {
            // 排队的编译里只要有一次是用户自己触发的，就按用户的来
            pendingFromCodex = pendingCompile ? (pendingFromCodex && fromCodex) : fromCodex
            pendingCompile = true
            return
        }
        compileFromCodex = fromCodex
        startCompile(target)
    }

    /// 光标是否在正文里（主文件的 \begin{document} 和 \end{document} 之间；子文件都算正文）
    func cursorIsInDocumentBody() -> Bool {
        guard let url = activeFileURL, let text = currentText(of: url) else { return false }
        var line = 0
        var beginLine: Int?
        var endLine: Int?
        text.enumerateLines { l, stop in
            line += 1
            let t = l.drop { $0 == " " || $0 == "\t" }
            if t.hasPrefix("%") { return }
            if beginLine == nil, t.contains("\\begin{document}") { beginLine = line }
            if t.contains("\\end{document}") {
                endLine = line
                stop = true
            }
        }
        if let b = beginLine, cursorLine <= b { return false }
        if let e = endLine, cursorLine >= e { return false }
        return true
    }

    private func startCompile(_ target: URL) {
        let engine = resolveEngine(for: target)
        lastEngine = engine
        let settings = AppSettings.shared
        compileStatus = .running(start: Date(), file: target.lastPathComponent)
        logText = ""
        logHandler?(.reset)
        let request = CompileRequest(root: target, engine: engine, hideAux: settings.hideAux, copyPDF: settings.copyPDF,
                                     shellEscape: settings.shellEscape, extraArgs: settings.extraArgs)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await self.compiler.run(request) { [weak self] chunk in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.appendLog(chunk) }
                }
            }
            self.finishCompile(result, target: target)
        }
    }

    private func appendLog(_ chunk: String) {
        logText += chunk
        logHandler?(.append(chunk))
    }

    private func finishCompile(_ result: CompileResult, target: URL) {
        lastCompiledRoot = target
        loadedPreviousLog = false
        var list: [WorkspaceIssue] = result.issues.map { makeIssue($0, cwd: result.workingDirectory, target: target) }
        if let err = result.launchError {
            list.insert(WorkspaceIssue(severity: .error, message: err.trimmingCharacters(in: .whitespacesAndNewlines), fileURL: nil, line: nil), at: 0)
        }
        list.sort { $0.severity < $1.severity }
        issues = list
        issueCursor = -1
        let errors = list.filter { $0.severity == .error }.count
        let warnings = list.filter { $0.severity == .warning }.count
        if let err = result.launchError {
            compileStatus = .launchFailed(message: err)
        } else if result.cancelled {
            compileStatus = .idle
        } else if errors > 0 || (!result.pdfExists && result.exitCode != 0) {
            compileStatus = .failed(duration: result.duration, errors: max(errors, 1), warnings: warnings, file: target.lastPathComponent)
        } else {
            compileStatus = .succeeded(duration: result.duration, warnings: warnings, file: target.lastPathComponent)
        }
        if result.pdfExists {
            pdfShouldFollowCursor = !compileFromCodex && cursorIsInDocumentBody()
            if pdfURL != result.pdfURL { pdfURL = result.pdfURL; pdfVersion += 1 }
            else if result.pdfUpdated { pdfVersion += 1 }
        }
        editorHost?.updateIssueMarkers(issues)
        if pendingCompile {
            pendingCompile = false
            compile(auto: true, fromCodex: pendingFromCodex)
        }
    }

    private func makeIssue(_ issue: LogIssue, cwd: URL, target: URL) -> WorkspaceIssue {
        WorkspaceIssue(severity: issue.severity, message: issue.message,
                       fileURL: resolveLogPath(issue.file, cwd: cwd) ?? (issue.line != nil ? target : nil),
                       line: issue.line, detail: issue.detail,
                       explanation: LaTeXErrorExplainer.explain(message: issue.message, detail: issue.detail,
                                                                knownCommands: LaTeXCatalog.commandNames))
    }

    func resolveLogPath(_ path: String?, cwd: URL) -> URL? {
        guard var p = path, !p.isEmpty else { return nil }
        if p.hasPrefix("\"") && p.hasSuffix("\"") && p.count >= 2 { p = String(p.dropFirst().dropLast()) }
        let url: URL
        if p.hasPrefix("/") { url = URL(fileURLWithPath: p) }
        else { url = cwd.appendingPathComponent(p) }
        let s = url.standardizedFileURL
        return FileManager.default.fileExists(atPath: s.path) ? s : nil
    }

    func stopCompile() {
        pendingCompile = false
        compiler.cancel()
    }

    func toggleCompile() {
        if compileStatus.isRunning { stopCompile() } else { compile() }
    }

    func setEngine(_ choice: EngineChoice) {
        engineChoice = choice
        persistState()
    }

    func setAutoCompileMode(_ mode: AutoCompileMode) {
        AppSettings.shared.compileMode = mode
        autoCompileMode = mode
    }

    func cleanAuxFiles() {
        guard let target = compileTarget() ?? mainFileURL else { return }
        let dir = CompileService.buildDirectory(for: target, hideAux: true)
        try? FileManager.default.removeItem(at: dir)
        if !AppSettings.shared.hideAux, let latexmk = TeXToolchain.executable("latexmk") {
            let r = ProcessRunner(executable: latexmk, arguments: ["-c", target.lastPathComponent],
                                  cwd: target.deletingLastPathComponent(), environment: TeXToolchain.environment())
            Task { _ = await r.run() }
        }
        flash("已清理辅助文件")
    }

    var buildDirectory: URL? {
        guard let t = lastCompiledRoot ?? compileTarget() else { return nil }
        return CompileService.buildDirectory(for: t, hideAux: AppSettings.shared.hideAux)
    }

    // MARK: - SyncTeX

    func forwardSync(auto: Bool = false) {
        guard let pdf = pdfURL, let source = activeFileURL else { return }
        let line = cursorLine
        let col = cursorColumn
        Task { @MainActor [weak self] in
            let boxes = await SyncTeXService.forward(pdf: pdf, source: source, line: line, column: col)
            guard let self else { return }
            if boxes.isEmpty {
                if !auto { self.flash("无法在 PDF 中定位（请先编译当前文档）") }
                return
            }
            self.pdfHost?.reveal(boxes: boxes, flash: !auto)
        }
    }

    /// point：PDF 页面坐标（左下角为原点）
    func inverseSync(pageIndex: Int, point: CGPoint, pageHeight: CGFloat, word: String?) {
        guard let pdf = pdfURL else { return }
        let root = rootURL
        Task { @MainActor [weak self] in
            // SyncTeX 偶尔会把位置映射到宏包文件（例如 ctex 的字体定义）：在附近再试几次，优先项目里的文件
            var found: SyncTeXSourceLocation?
            var fallback: SyncTeXSourceLocation?
            for dx in [0.0, -6, 6, -14, 14, -26, 26] as [CGFloat] {
                guard let loc = await SyncTeXService.inverse(pdf: pdf, page: pageIndex + 1, x: Double(point.x + dx),
                                                             y: Double(pageHeight - point.y)) else { continue }
                let u = URL(fileURLWithPath: loc.file).standardizedFileURL
                if u.isDescendant(of: root) || FileManager.default.isWritableFile(atPath: u.path) {
                    found = loc
                    break
                }
                if fallback == nil { fallback = loc }
            }
            guard let self else { return }
            guard let loc = found ?? fallback else {
                self.flash("无法定位到源码")
                return
            }
            let url = URL(fileURLWithPath: loc.file).standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            if found == nil { self.flash("此处由宏包「\(url.lastPathComponent)」生成（只读）") }
            var column: Int?
            var length = 0
            if let w = word?.trimmingCharacters(in: .whitespacesAndNewlines), w.count >= 2,
               let doc = self.document(for: url) {
                let ns = doc.textStorage.string as NSString
                if let range = Self.lineRange(in: ns, line: loc.line) {
                    let lineStr = ns.substring(with: range) as NSString
                    let r = lineStr.range(of: w)
                    if r.location != NSNotFound { column = r.location + 1; length = r.length }
                }
            }
            self.openFile(url, line: loc.line, column: column, length: length, flash: true)
            self.editorHost?.focusEditor()
        }
    }

    static func lineRange(in ns: NSString, line: Int) -> NSRange? {
        var current = 1
        var loc = 0
        while current < line && loc < ns.length {
            let r = ns.range(of: "\n", options: [], range: NSRange(location: loc, length: ns.length - loc))
            if r.location == NSNotFound { return nil }
            loc = r.location + 1
            current += 1
        }
        guard current == line else { return nil }
        let r = ns.range(of: "\n", options: [], range: NSRange(location: loc, length: ns.length - loc))
        let end = r.location == NSNotFound ? ns.length : r.location
        return NSRange(location: loc, length: end - loc)
    }

    // MARK: - 问题导航

    func goToIssue(_ issue: WorkspaceIssue) {
        guard let url = issue.fileURL else {
            showLog = true
            return
        }
        openFile(url, line: issue.line ?? 1, flash: true)
        editorHost?.focusEditor()
    }

    func goToNextIssue(backwards: Bool = false) {
        let navigable = issues.filter { $0.fileURL != nil && $0.severity != .badBox }
        guard !navigable.isEmpty else { NSSound.beep(); return }
        issueCursor = backwards ? (issueCursor - 1 + navigable.count) % navigable.count : (issueCursor + 1) % navigable.count
        goToIssue(navigable[issueCursor])
    }

    // MARK: - 索引（大纲、标签、文献、自定义命令）

    func scheduleReindex(delay: TimeInterval = 0.7) {
        reindexWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.reindex() }
        }
        reindexWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func reindex() {
        indexGeneration += 1
        let gen = indexGeneration
        let files = ProjectScanner.flatten(fileTree)
        let texFiles = files.filter { $0.kind == .tex || $0.kind == .style }.map(\.url).prefix(400)
        let bibFiles = files.filter { $0.kind == .bib }.map(\.url).prefix(50)
        var openTexts: [URL: String] = [:]
        for (u, d) in documents { openTexts[u] = d.text }
        let root = compileTarget() ?? mainFileURL
        let rootDir = (root ?? rootURL).deletingLastPathComponent()
        let texList = Array(texFiles)
        let bibList = Array(bibFiles)

        Task.detached(priority: .utility) {
            var indexes: [URL: FileIndex] = [:]
            for u in texList {
                let text = openTexts[u] ?? (try? SourceDocument.read(url: u).text) ?? ""
                indexes[u] = DocumentIndexer.index(text)
            }
            // 也索引根文件（可能不在文件树里）
            if let r = root, indexes[r] == nil {
                let text = openTexts[r] ?? (try? SourceDocument.read(url: r).text) ?? ""
                indexes[r] = DocumentIndexer.index(text)
            }
            var labels: [LabelItem] = []
            var commands: [CommandDef] = []
            var envs: [String] = []
            for (u, idx) in indexes {
                for l in idx.labels {
                    labels.append(LabelItem(name: l.name, fileURL: u, line: l.line, environment: l.environment, context: l.context))
                }
                commands += idx.commands
                envs += idx.environments
            }
            labels.sort { $0.name < $1.name }

            // 大纲：从根文件开始，沿 \input/\include 展开
            var outline: [OutlineItem] = []
            var visited = Set<URL>()
            func walk(_ url: URL, depthLimit: Int) {
                guard depthLimit > 0, !visited.contains(url), let idx = indexes[url] ?? {
                    let t = openTexts[url] ?? (try? SourceDocument.read(url: url).text)
                    return t.map { DocumentIndexer.index($0) }
                }() else { return }
                visited.insert(url)
                // 把大纲条目与 include 按行号合并
                var events: [(line: Int, order: Int, entry: OutlineEntry?, include: IncludeRef?)] = []
                for (i, e) in idx.outline.enumerated() { events.append((e.line, i, e, nil)) }
                for (i, inc) in idx.includes.enumerated() { events.append((inc.line, 10_000 + i, nil, inc)) }
                events.sort { ($0.line, $0.order) < ($1.line, $1.order) }
                for ev in events {
                    if let e = ev.entry {
                        outline.append(OutlineItem(id: "\(url.path)#\(e.line)#\(outline.count)", kind: e.kind, title: e.title,
                                                   fileURL: url, line: e.line, depth: e.kind.level))
                    } else if let inc = ev.include {
                        var p = inc.path
                        if (p as NSString).pathExtension.isEmpty { p += ".tex" }
                        let candidates = [rootDir.appendingPathComponent(p), url.deletingLastPathComponent().appendingPathComponent(p)]
                        if let target = candidates.map({ $0.standardizedFileURL }).first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
                            walk(target, depthLimit: depthLimit - 1)
                        }
                    }
                }
            }
            if let r = root { walk(r, depthLimit: 12) }

            // 文献
            var citations: [CitationItem] = []
            var bibSet = Set(bibList)
            for idx in indexes.values {
                for b in idx.bibResources {
                    let u = rootDir.appendingPathComponent(b).standardizedFileURL
                    if FileManager.default.fileExists(atPath: u.path) { bibSet.insert(u) }
                }
            }
            for b in bibSet {
                let text = openTexts[b] ?? (try? SourceDocument.read(url: b).text) ?? ""
                for e in BibParser.parse(text) { citations.append(CitationItem(entry: e, fileURL: b)) }
            }
            citations.sort { $0.entry.key < $1.entry.key }

            // 规范化大纲缩进
            if let minLevel = outline.filter({ !$0.kind.isFloat }).map(\.depth).min() {
                var lastHeading: Int?
                for i in outline.indices {
                    if outline[i].kind.isFloat {
                        // 图表挂在上一个标题下面
                        outline[i].depth = (lastHeading ?? -1) + 1
                    } else {
                        outline[i].depth -= minLevel
                        lastHeading = outline[i].depth
                    }
                }
            } else {
                for i in outline.indices { outline[i].depth = 0 }
            }

            let finalOutline = outline
            let finalLabels = labels
            let finalCitations = citations
            let finalCommands = commands
            let finalEnvs = Array(Set(envs)).sorted()
            await MainActor.run { [weak self] in
                guard let self, gen == self.indexGeneration else { return }
                if self.outline != finalOutline { self.outline = finalOutline }
                self.labels = finalLabels
                self.citations = finalCitations
                self.userCommands = finalCommands
                self.userEnvironments = finalEnvs
            }
        }
    }

    func scheduleWordCount() {
        wordCountWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let doc = self.activeDocument, doc.language == .latex else {
                    self?.wordCount = WordCountResult()
                    return
                }
                let text = doc.text
                Task.detached(priority: .utility) {
                    let wc = WordCounter.count(text)
                    await MainActor.run { [weak self] in self?.wordCount = wc }
                }
            }
        }
        wordCountWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    /// 当前光标所在的大纲条目
    var currentOutlineItemID: String? {
        guard let active = activeFileURL else { return nil }
        var best: OutlineItem?
        for item in outline where item.fileURL == active && item.line <= cursorLine && !item.kind.isFloat {
            if best == nil || item.line >= best!.line { best = item }
        }
        return best?.id
    }

    // MARK: - 搜索

    func runSearch() {
        let q = searchQuery
        guard !q.isEmpty else { searchResults = []; return }
        let caseSensitive = searchCaseSensitive
        let files = ProjectScanner.flatten(fileTree).filter { $0.kind.isEditable }.map(\.url)
        var openTexts: [URL: String] = [:]
        for (u, d) in documents { openTexts[u] = d.text }
        isSearching = true
        Task.detached(priority: .userInitiated) {
            var results: [SearchResult] = []
            let opts: NSString.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
            outer: for u in files {
                guard let text = openTexts[u] ?? (try? SourceDocument.read(url: u).text) else { continue }
                var lineNo = 0
                for line in text.components(separatedBy: "\n") {
                    lineNo += 1
                    let ns = line as NSString
                    var searchRange = NSRange(location: 0, length: ns.length)
                    while true {
                        let r = ns.range(of: q, options: opts, range: searchRange)
                        if r.location == NSNotFound { break }
                        results.append(SearchResult(fileURL: u, line: lineNo, lineText: line, matchLocation: r.location, matchLength: r.length))
                        if results.count >= 2000 { break outer }
                        let next = r.location + max(r.length, 1)
                        if next >= ns.length { break }
                        searchRange = NSRange(location: next, length: ns.length - next)
                    }
                }
            }
            let final = results
            await MainActor.run { [weak self] in
                guard let self, self.searchQuery == q else { return }
                self.searchResults = final
                self.isSearching = false
            }
        }
    }

    // MARK: - 文件系统

    private func handleFileEvents(_ paths: [String]) {
        let relevant = paths.filter { p in
            !p.contains("/.texflow/") && !p.contains("/.git/") && !ProjectScanner.isAuxFile(URL(fileURLWithPath: p))
                && !p.hasSuffix(".texflow-tmp")
        }
        guard !relevant.isEmpty else { return }
        // 外部修改了打开的文件
        for p in relevant {
            let u = URL(fileURLWithPath: p).standardizedFileURL
            if let doc = documents[u], doc.changedOnDisk {
                if !doc.isDirty {
                    try? doc.reloadFromDisk()
                    dirtyFiles.remove(u)
                    scheduleReindex()
                }
            }
        }
        scheduleTreeRefresh()
    }

    func scheduleTreeRefresh() {
        treeWork?.cancel()
        let root = rootURL
        let work = DispatchWorkItem { [weak self] in
            Task.detached(priority: .utility) {
                let tree = ProjectScanner.scan(root: root)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    if self.fileTree != tree {
                        self.fileTree = tree
                        if let m = self.mainFileURL, !FileManager.default.fileExists(atPath: m.path) {
                            self.mainFileURL = ProjectScanner.guessMainFile(root: root, nodes: tree)
                        } else if self.mainFileURL == nil {
                            self.mainFileURL = ProjectScanner.guessMainFile(root: root, nodes: tree)
                        }
                        self.scheduleReindex()
                    }
                }
            }
        }
        treeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    func setMainFile(_ url: URL) {
        mainFileURL = url.standardizedFileURL
        persistState()
        scheduleReindex(delay: 0.05)
        flash("主文件：\(url.lastPathComponent)")
    }

    func createFile(in folder: URL?, suggested: String = "untitled.tex") {
        let dir = folder ?? rootURL
        guard let name = Self.askForName(title: "新建文件", message: "在「\(dir.lastPathComponent)」中创建文件：", defaultValue: suggested) else { return }
        let url = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) {
            presentError("文件已存在", detail: url.lastPathComponent)
            return
        }
        var content = ""
        if url.pathExtension.lowercased() == "tex" {
            let title = url.deletingPathExtension().lastPathComponent
            content = "% !TEX root = \(mainFileURL.map { relativePath(from: dir, to: $0) } ?? "main.tex")\n\\section{\(title)}\n\n"
        }
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            fileTree = ProjectScanner.scan(root: rootURL)
            openFile(url)
        } catch {
            presentError("无法创建文件", detail: error.localizedDescription)
        }
    }

    func createFolder(in folder: URL?) {
        let dir = folder ?? rootURL
        guard let name = Self.askForName(title: "新建文件夹", message: "文件夹名称：", defaultValue: "figures") else { return }
        do {
            try FileManager.default.createDirectory(at: dir.appendingPathComponent(name), withIntermediateDirectories: true)
            fileTree = ProjectScanner.scan(root: rootURL)
        } catch {
            presentError("无法创建文件夹", detail: error.localizedDescription)
        }
    }

    func rename(_ url: URL) {
        guard let name = Self.askForName(title: "重命名", message: "新的名称：", defaultValue: url.lastPathComponent),
              name != url.lastPathComponent else { return }
        let dest = url.deletingLastPathComponent().appendingPathComponent(name)
        let wasOpen = openTabs.contains(url)
        if wasOpen { closeTab(url) }
        do {
            try FileManager.default.moveItem(at: url, to: dest)
            if mainFileURL == url { mainFileURL = dest }
            fileTree = ProjectScanner.scan(root: rootURL)
            if wasOpen { openFile(dest) }
            persistState()
        } catch {
            presentError("重命名失败", detail: error.localizedDescription)
        }
    }

    func moveToTrash(_ url: URL) {
        let alert = NSAlert()
        alert.messageText = "将「\(url.lastPathComponent)」移到废纸篓？"
        alert.informativeText = "可以在废纸篓中恢复。"
        alert.addButton(withTitle: "移到废纸篓")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if openTabs.contains(url) {
            documents[url]?.isDirty = false
            closeTab(url)
        }
        NSWorkspace.shared.recycle([url]) { [weak self] _, _ in
            Task { @MainActor in self?.scheduleTreeRefresh() }
        }
    }

    func relativePath(from dir: URL, to file: URL) -> String {
        let a = dir.standardizedFileURL.pathComponents
        let b = file.standardizedFileURL.pathComponents
        var i = 0
        while i < a.count && i < b.count && a[i] == b[i] { i += 1 }
        let ups = Array(repeating: "..", count: a.count - i)
        return (ups + b[i...]).joined(separator: "/")
    }

    static func askForName(title: String, message: String, defaultValue: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = defaultValue
        alert.accessoryView = field
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        DispatchQueue.main.async {
            let base = (defaultValue as NSString).deletingPathExtension
            field.currentEditor()?.selectedRange = NSRange(location: 0, length: (base as NSString).length)
        }
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let v = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty || v.contains("/") ? nil : v
    }

    // MARK: - 导出与杂项

    func exportPDF() {
        guard let pdf = pdfURL, FileManager.default.fileExists(atPath: pdf.path) else {
            flash("还没有 PDF，请先编译")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = pdf.lastPathComponent
        panel.directoryURL = rootURL
        guard let window else { return }
        panel.beginSheetModal(for: window) { resp in
            guard resp == .OK, let dest = panel.url else { return }
            do {
                if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
                try FileManager.default.copyItem(at: pdf, to: dest)
            } catch {
                Task { @MainActor in self.presentError("导出失败", detail: error.localizedDescription) }
            }
        }
    }

    func flash(_ message: String) {
        flashMessage = message
        flashWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.flashMessage = nil }
        }
        flashWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    func presentError(_ title: String, detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        if let window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    // MARK: - 状态持久化

    func rememberCursor(for url: URL? = nil) {
        guard let u = url ?? activeFileURL, let tv = editorHost?.textView(for: u) else { return }
        state.cursor[u.path(relativeTo: rootURL)] = tv.selectedRange().location
    }

    func savedCursor(for url: URL) -> Int? { state.cursor[url.path(relativeTo: rootURL)] }

    func persistState() {
        state.mainFile = mainFileURL.map { $0.path(relativeTo: rootURL) }
        state.openTabs = openTabs.map { $0.path(relativeTo: rootURL) }
        state.activeFile = activeFileURL.map { $0.path(relativeTo: rootURL) }
        state.engine = engineChoice
        state.showPDF = showPDF
        state.showCodex = showCodex
        if state.cursor.count > 100 { state.cursor = [:] }
        ProjectStore.save(state, for: rootURL)
    }
}
