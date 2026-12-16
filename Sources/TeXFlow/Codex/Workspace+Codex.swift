import AppKit
import TeXFlowCore

extension Workspace {
    struct CodexContext {
        var activeFile: String?
        var line: Int
        var selection: String?
        var errors: String?
    }

    /// 发给 Codex 的上下文：当前文件、光标、选中文字、编译错误
    func codexContext() -> CodexContext {
        var ctx = CodexContext(activeFile: activeFileURL.map { $0.path(relativeTo: rootURL) }, line: cursorLine)
        if let u = activeFileURL, let tv = editorHost?.textView(for: u) {
            let r = tv.selectedRange()
            if r.length > 0 {
                var s = (tv.string as NSString).substring(with: r)
                if s.count > 2000 { s = String(s.prefix(2000)) + "\n…（已截断）" }
                ctx.selection = s
            }
        }
        let errors = issues.filter { $0.severity == .error }.prefix(5)
        if !errors.isEmpty {
            ctx.errors = errors.map { i in
                var loc = ""
                if let f = i.fileURL { loc = f.path(relativeTo: rootURL) + (i.line.map { ":\($0)" } ?? "") + " " }
                return "- " + loc + i.message
            }.joined(separator: "\n")
        }
        return ctx
    }

    var compileErrorCount: Int { issues.filter { $0.severity == .error }.count }

    /// 编辑器里已打开文件的内容（包括还没保存的修改），用来同步到 Codex 的副本
    func codexOverrides() -> [String: String] {
        var out: [String: String] = [:]
        for (url, doc) in documents {
            out[url.path(relativeTo: rootURL)] = doc.text
        }
        return out
    }

    /// 文件现在的内容：打开的用编辑器里的，否则读磁盘（换行统一为 \n）
    func currentText(of url: URL) -> String? {
        let u = url.standardizedFileURL
        if let d = documents[u] { return d.text }
        guard let content = try? SourceDocument.read(url: u) else { return nil }
        return content.text.replacingOccurrences(of: "\r\n", with: "\n")
    }

    /// 把 Codex 的一处修改写进文件。打开的文件在编辑器里修改（可以 ⌘Z 撤销）；没打开的直接写回磁盘（保持原来的编码和换行）。
    @discardableResult
    func applyExternalEdit(to url: URL, range: NSRange, replacement: String, reveal: Bool) -> Bool {
        let u = url.standardizedFileURL
        if reveal { openFile(u) }
        if let doc = documents[u] {
            guard NSMaxRange(range) <= doc.textStorage.length else { return false }
            let wasDirty = doc.isDirty
            if let tv = editorHost?.textView(for: u) {
                guard tv.shouldChangeText(in: range, replacementString: replacement) else { return false }
                tv.textStorage?.replaceCharacters(in: range, with: replacement)
                tv.didChangeText()
                tv.undoManager?.setActionName("接受 Codex 的修改")
                if reveal {
                    // 键盘焦点交还给编辑器，这样 ⌘Z 撤销的是这次修改
                    tv.window?.makeFirstResponder(tv)
                    let shown = NSRange(location: range.location, length: (replacement as NSString).length)
                    tv.setSelectedRange(NSRange(location: shown.location, length: 0))
                    tv.scrollToCenter(shown)
                    if shown.length > 0 {
                        DispatchQueue.main.async { tv.showFindIndicator(for: shown) }
                    }
                }
            } else {
                doc.textStorage.replaceCharacters(in: range, with: replacement)
                documentDidChange(doc)
            }
            // 原本没有未保存修改的文件，接受后直接保存
            if !wasDirty { save(doc) }
            return true
        }
        // 没有打开：直接改磁盘上的文件
        guard let content = try? SourceDocument.read(url: u) else { return false }
        let crlf = content.text.contains("\r\n")
        let text = crlf ? content.text.replacingOccurrences(of: "\r\n", with: "\n") : content.text
        let ns = text as NSString
        guard NSMaxRange(range) <= ns.length else { return false }
        var result = ns.replacingCharacters(in: range, with: replacement)
        if crlf { result = result.replacingOccurrences(of: "\n", with: "\r\n") }
        guard let data = result.data(using: content.encoding) ?? result.data(using: .utf8) else { return false }
        do { try data.write(to: u, options: .atomic) } catch { return false }
        scheduleReindex()
        return true
    }

    /// 删除文件之前关掉它的标签页
    func closeDocumentForRemoval(_ url: URL) -> Bool {
        let u = url.standardizedFileURL
        if let doc = documents[u], doc.isDirty { return false }   // 有未保存的修改，不删
        if openTabs.contains(u) { closeTab(u) }
        return true
    }

    func fileSystemDidChange() {
        scheduleTreeRefresh()
        scheduleReindex()
    }

    /// 接受改动后编译一次（连续接受多处时只编译一次）
    func codexDidApplyChanges() {
        codexCompileWork?.cancel()
        guard autoCompileMode != .off else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.compile(auto: true, fromCodex: true) }
        }
        codexCompileWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }
}
