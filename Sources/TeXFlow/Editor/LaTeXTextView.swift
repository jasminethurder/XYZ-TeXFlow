import AppKit
import TeXFlowCore

/// 某一行上的编译问题（用于行内提示与行号栏标记）
struct LineIssueMark: Equatable {
    var severity: IssueSeverity
    var message: String
    var count: Int
}

/// LaTeX 源码编辑器：自动配对、智能换行、片段跳转、自动补全、当前行与括号高亮、行内问题提示。
final class LaTeXTextView: NSTextView {
    // MARK: - 配置

    weak var workspace: Workspace?
    var fileURL: URL?
    var highlighter: SyntaxHighlighter?
    var theme: EditorTheme = .standard { didSet { applyThemeColors() } }
    var indentUnit = "  "
    var autoPairEnabled = true
    var completionEnabled = true
    var highlightCurrentLine = true { didSet { updateCurrentLineHighlight(force: true) } }
    var showInlineIssues = true { didSet { needsDisplay = true } }
    /// 行号（0 起）→ 问题
    var issueMarks: [Int: LineIssueMark] = [:] {
        didSet {
            guard issueMarks != oldValue else { return }
            needsDisplay = true
            onIssueMarksChanged?()
        }
    }
    var onIssueMarksChanged: (() -> Void)?

    // MARK: - 内部状态

    private var snippetSession: SnippetSession?
    private var completionPanel: CompletionPanel?
    private var completionContext: CompletionContext?
    private var currentLineRect: NSRect = .zero
    private var bracketRanges: [NSRange] = []

    static let listEnvironments: Set<String> = ["itemize", "enumerate", "description", "compactitem", "compactenum",
                                                 "compactdesc", "inparaenum", "asparaenum", "asparaitem"]
    private static let openers: [unichar: unichar] = [40: 41, 91: 93, 123: 125]
    private static let closers: [unichar: unichar] = [41: 40, 93: 91, 125: 123]

    private var ns: NSString { (textStorage?.mutableString as NSString?) ?? NSString() }

    // MARK: - 基础工具

    private func isEscaped(_ s: NSString, _ i: Int) -> Bool {
        var n = 0
        var k = i - 1
        while k >= 0 && s.character(at: k) == 92 { n += 1; k -= 1 }
        return n % 2 == 1
    }

    /// 行的内容范围（不含换行符）
    private func lineContentRange(at loc: Int) -> NSRange {
        let s = ns
        var r = s.lineRange(for: NSRange(location: min(loc, s.length), length: 0))
        if r.length > 0 && s.character(at: NSMaxRange(r) - 1) == 10 { r.length -= 1 }
        return r
    }

    private func leadingWhitespace(_ str: String) -> String {
        String(str.prefix(while: { $0 == " " || $0 == "\t" }))
    }

    /// 光标所在位置是否在注释中
    private func isInComment(at loc: Int) -> Bool {
        let s = ns
        let line = lineContentRange(at: loc)
        var i = line.location
        while i < loc && i < s.length {
            if s.character(at: i) == 37 && !isEscaped(s, i) { return true }
            i += 1
        }
        return false
    }

    private func commentStart(_ s: NSString, lineStart: Int, lineEnd: Int) -> Int {
        var i = lineStart
        while i < lineEnd {
            if s.character(at: i) == 37 && !isEscaped(s, i) { return i }
            i += 1
        }
        return lineEnd
    }

    var currentLineNumber: Int {
        guard let h = highlighter else { return 1 }
        return h.lineIndex(of: selectedRange().location) + 1
    }

    /// 带撤销的程序化替换
    @discardableResult
    func replace(_ range: NSRange, with string: String, select: NSRange? = nil) -> Bool {
        guard let storage = textStorage, NSMaxRange(range) <= storage.length else { return false }
        guard shouldChangeText(inRanges: [NSValue(range: range)], replacementStrings: [string]) else { return false }
        storage.replaceCharacters(in: range, with: string)
        didChangeText()
        let len = (string as NSString).length
        setSelectedRange(select ?? NSRange(location: range.location + len, length: 0))
        return true
    }

    // MARK: - 外观

    func applyThemeColors() {
        backgroundColor = theme.background
        insertionPointColor = theme.insertionPoint
        selectedTextAttributes = [.backgroundColor: theme.selection]
        enclosingScrollView?.backgroundColor = theme.background
        if let lm = layoutManager {
            for r in bracketRanges where NSMaxRange(r) <= (textStorage?.length ?? 0) {
                lm.addTemporaryAttribute(.backgroundColor, value: theme.bracketMatch, forCharacterRange: r)
            }
        }
        needsDisplay = true
    }

    private func computeCurrentLineRect() -> NSRect {
        guard highlightCurrentLine, let lm = layoutManager, let storage = textStorage else { return .zero }
        let sel = selectedRange()
        guard sel.length == 0 else { return .zero }
        let len = storage.length
        var rect: NSRect
        if len == 0 || (sel.location >= len && storage.mutableString.character(at: len - 1) == 10) {
            rect = lm.extraLineFragmentRect
            if rect.isEmpty { return .zero }
        } else {
            let gi = lm.glyphIndexForCharacter(at: min(sel.location, len - 1))
            rect = lm.lineFragmentRect(forGlyphAt: gi, effectiveRange: nil)
        }
        rect.origin.x = 0
        rect.origin.y += textContainerOrigin.y
        rect.size.width = max(bounds.width, visibleRect.maxX)
        return rect
    }

    private func updateCurrentLineHighlight(force: Bool = false) {
        let new = computeCurrentLineRect()
        if force || new != currentLineRect {
            if !currentLineRect.isEmpty { setNeedsDisplay(currentLineRect) }
            currentLineRect = new
            if !new.isEmpty { setNeedsDisplay(new) }
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateCurrentLineHighlight(force: true)
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        if highlightCurrentLine, !currentLineRect.isEmpty, currentLineRect.intersects(rect) {
            theme.currentLine.setFill()
            currentLineRect.fill(using: .sourceOver)
        }
        // 错误行的底色画在当前行高亮之后，光标停在出错行时也看得见
        drawIssueTints(in: rect)
        drawSnippetPlaceholders()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawInlineIssues(in: dirtyRect)
    }

    private func visibleCharacterRange() -> NSRange? {
        guard let lm = layoutManager, let tc = textContainer else { return nil }
        var r = visibleRect
        r.origin.x -= textContainerOrigin.x
        r.origin.y -= textContainerOrigin.y
        let gr = lm.glyphRange(forBoundingRect: r, in: tc)
        return lm.characterRange(forGlyphRange: gr, actualGlyphRange: nil)
    }

    /// 某一逻辑行占据的区域（所有折行片段的并集）
    private func rectForLine(_ line: Int) -> NSRect? {
        guard let lm = layoutManager, let h = highlighter, let storage = textStorage, line < h.lineCount else { return nil }
        let length = storage.length
        let lr = h.lineRange(line, length: length)
        var rect: NSRect
        if lr.location >= length {
            rect = lm.extraLineFragmentRect
            if rect.isEmpty { return nil }
        } else if lr.length == 0 {
            rect = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: lr.location), effectiveRange: nil)
        } else {
            let gr = lm.glyphRange(forCharacterRange: lr, actualCharacterRange: nil)
            guard gr.length > 0 else { return nil }
            let first = lm.lineFragmentRect(forGlyphAt: gr.location, effectiveRange: nil)
            let last = lm.lineFragmentRect(forGlyphAt: NSMaxRange(gr) - 1, effectiveRange: nil)
            rect = first.union(last)
        }
        rect.origin.y += textContainerOrigin.y
        rect.origin.x = 0
        rect.size.width = max(bounds.width, visibleRect.maxX)
        return rect
    }

    private func visibleIssueLines() -> [(Int, LineIssueMark)] {
        guard showInlineIssues, !issueMarks.isEmpty, let h = highlighter, let vis = visibleCharacterRange() else { return [] }
        let first = h.lineIndex(of: vis.location)
        let last = h.lineIndex(of: NSMaxRange(vis))
        return issueMarks.filter { $0.key >= first && $0.key <= last }.sorted { $0.key < $1.key }
    }

    private func drawIssueTints(in rect: NSRect) {
        for (line, mark) in visibleIssueLines() where mark.severity == .error || mark.severity == .warning {
            guard let r = rectForLine(line), r.intersects(rect) else { continue }
            mark.severity.color.withAlphaComponent(mark.severity == .error ? 0.13 : 0.09).setFill()
            r.fill(using: .sourceOver)
        }
    }

    private func drawInlineIssues(in dirtyRect: NSRect) {
        guard let lm = layoutManager, let h = highlighter, let storage = textStorage else { return }
        let length = storage.length
        let fontSize = max(10, (highlighter?.font.pointSize ?? 13) - 1.5)
        let ps = NSMutableParagraphStyle()
        ps.lineBreakMode = .byTruncatingTail
        for (line, mark) in visibleIssueLines() {
            let lr = h.lineRange(line, length: length)
            var used: NSRect
            if lr.location >= length {
                used = lm.extraLineFragmentUsedRect
            } else {
                let endChar = lr.length > 0 ? NSMaxRange(lr) - 1 : lr.location
                let gi = lm.glyphIndexForCharacter(at: endChar)
                used = lm.lineFragmentUsedRect(forGlyphAt: gi, effectiveRange: nil)
                if lr.length == 0 { used.size.width = 0 }
            }
            used.origin.x += textContainerOrigin.x
            used.origin.y += textContainerOrigin.y
            let lineBand = NSRect(x: 0, y: used.minY, width: bounds.width, height: used.height)
            guard lineBand.intersects(dirtyRect) else { continue }
            let x = used.maxX + 28
            let available = visibleRect.maxX - x - 14
            guard available > 80 else { continue }
            var text = mark.message
            if mark.count > 1 { text += "（另有 \(mark.count - 1) 条）" }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: fontSize),
                .foregroundColor: mark.severity.color.withAlphaComponent(0.92),
                .paragraphStyle: ps,
            ]
            let s = NSAttributedString(string: "●  " + text, attributes: attrs)
            let size = s.size()
            let y = used.minY + (used.height - size.height) / 2
            s.draw(with: NSRect(x: x, y: y, width: available, height: size.height + 1),
                   options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    private func drawSnippetPlaceholders() {
        guard let s = snippetSession, let lm = layoutManager, let tc = textContainer, let storage = textStorage else { return }
        let color = theme.bracketMatch
        let origin = textContainerOrigin
        for (k, r) in s.stops.enumerated() where k != s.current && k < s.stops.count - 1 && r.length > 0 {
            guard NSMaxRange(r) <= storage.length else { continue }
            let gr = lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil)
            lm.enumerateEnclosingRects(forGlyphRange: gr, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: tc) { rect, _ in
                let rr = rect.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -1.5, dy: 1)
                color.setFill()
                NSBezierPath(roundedRect: rr, xRadius: 3, yRadius: 3).fill()
            }
        }
    }

    // MARK: - 选区变化

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting stillSelectingFlag: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
        updateCurrentLineHighlight()
        guard !stillSelectingFlag else { return }
        updateBracketMatch()
        if let s = snippetSession, let first = s.stops.first, let last = s.stops.last {
            let sel = selectedRange()
            let lo = s.stops.map(\.location).min() ?? first.location
            let hi = s.stops.map { NSMaxRange($0) }.max() ?? NSMaxRange(last)
            if sel.location < lo || NSMaxRange(sel) > hi { endSnippetSession() }
        }
    }

    private func updateBracketMatch() {
        guard let lm = layoutManager, let storage = textStorage else { return }
        let length = storage.length
        for r in bracketRanges where NSMaxRange(r) <= length {
            lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: r)
        }
        bracketRanges = []
        let sel = selectedRange()
        guard sel.length == 0, length > 0 else { return }
        let s = storage.mutableString as NSString
        var candidates: [Int] = []
        if sel.location > 0 { candidates.append(sel.location - 1) }
        if sel.location < length { candidates.append(sel.location) }
        for i in candidates {
            let c = s.character(at: i)
            guard Self.openers[c] != nil || Self.closers[c] != nil else { continue }
            guard let m = matchingBracket(s, at: i) else { continue }
            bracketRanges = [NSRange(location: i, length: 1), NSRange(location: m, length: 1)]
            for r in bracketRanges {
                lm.addTemporaryAttribute(.backgroundColor, value: theme.bracketMatch, forCharacterRange: r)
            }
            break
        }
    }

    private func matchingBracket(_ s: NSString, at i: Int) -> Int? {
        let c = s.character(at: i)
        guard !isEscaped(s, i) else { return nil }
        let limit = 30_000
        let line = s.lineRange(for: NSRange(location: i, length: 0))
        let cStart = commentStart(s, lineStart: line.location, lineEnd: NSMaxRange(line))
        guard i < cStart else { return nil }
        if let close = Self.openers[c] {
            var depth = 0
            var j = i
            while j < s.length && j - i < limit {
                let ch = s.character(at: j)
                if ch == 37 && !isEscaped(s, j) {
                    let r = s.range(of: "\n", options: [], range: NSRange(location: j, length: s.length - j))
                    if r.location == NSNotFound { return nil }
                    j = r.location + 1
                    continue
                }
                if ch == c && !isEscaped(s, j) {
                    depth += 1
                } else if ch == close && !isEscaped(s, j) {
                    depth -= 1
                    if depth == 0 { return j }
                }
                j += 1
            }
            return nil
        }
        if let open = Self.closers[c] {
            var depth = 0
            var j = i
            var lineRange = line
            while j >= 0 && i - j < limit {
                if j < lineRange.location {
                    if lineRange.location == 0 { return nil }
                    lineRange = s.lineRange(for: NSRange(location: lineRange.location - 1, length: 0))
                    let cs = commentStart(s, lineStart: lineRange.location, lineEnd: NSMaxRange(lineRange))
                    j = min(j, cs - 1)
                    continue
                }
                let ch = s.character(at: j)
                if ch == c && !isEscaped(s, j) {
                    depth += 1
                } else if ch == open && !isEscaped(s, j) {
                    depth -= 1
                    if depth == 0 { return j }
                }
                j -= 1
            }
        }
        return nil
    }

    // MARK: - 文本变化

    override func shouldChangeText(inRanges affectedRanges: [NSValue], replacementStrings: [String]?) -> Bool {
        let ok = super.shouldChangeText(inRanges: affectedRanges, replacementStrings: replacementStrings)
        guard ok, let strings = replacementStrings, strings.count == affectedRanges.count else { return ok }
        // 从后往前处理多个范围，避免位置互相影响
        for (value, str) in zip(affectedRanges, strings).sorted(by: { $0.0.rangeValue.location > $1.0.rangeValue.location }) {
            let range = value.rangeValue
            let newLength = (str as NSString).length
            if var s = snippetSession {
                if s.adjust(for: range, newLength: newLength) {
                    snippetSession = s
                } else {
                    endSnippetSession()
                }
            }
            shiftIssueMarks(for: range, replacement: str)
        }
        return ok
    }

    private func shiftIssueMarks(for range: NSRange, replacement: String) {
        guard !issueMarks.isEmpty, let h = highlighter, NSMaxRange(range) <= ns.length else { return }
        var removed = 0
        if range.length > 0 {
            let s = ns
            for k in range.location..<NSMaxRange(range) where s.character(at: k) == 10 { removed += 1 }
        }
        let added = replacement.utf16.reduce(0) { $1 == 10 ? $0 + 1 : $0 }
        let delta = added - removed
        guard delta != 0 else { return }
        let firstLine = h.lineIndex(of: range.location)
        var result: [Int: LineIssueMark] = [:]
        for (line, mark) in issueMarks {
            if line <= firstLine {
                result[line] = mark
            } else if removed > 0 && line <= firstLine + removed {
                continue
            } else {
                result[line + delta] = mark
            }
        }
        issueMarks = result
    }

    override func didChangeText() {
        super.didChangeText()
        updateCurrentLineHighlight(force: true)
    }

    // MARK: - 输入

    override func insertText(_ string: Any, replacementRange: NSRange) {
        let str = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
        let plainTyping = !hasMarkedText() && replacementRange.location == NSNotFound
        if plainTyping && autoPairEnabled && (str as NSString).length == 1 && handlePairInsert(str) {
            afterTyping(str)
            return
        }
        super.insertText(string, replacementRange: replacementRange)
        if plainTyping { afterTyping(str) } else { hideCompletion() }
    }

    private func shouldAutoClose(next: unichar?) -> Bool {
        guard let n = next else { return true }
        switch n {
        case 32, 9, 10, 41, 93, 125, 36, 44, 46, 59, 58, 0x3002, 0xFF0C: return true // 空白 ) ] } $ , . ; : 。，
        default: return false
        }
    }

    /// 同一行内开闭括号是否已平衡（用于判断是否「越过」已有的闭括号）
    private func lineIsBalanced(open: unichar, close: unichar, around loc: Int) -> Bool {
        let s = ns
        let line = lineContentRange(at: loc)
        var depth = 0
        var i = line.location
        let end = commentStart(s, lineStart: line.location, lineEnd: NSMaxRange(line))
        while i < end {
            let ch = s.character(at: i)
            if ch == open && !isEscaped(s, i) { depth += 1 }
            if ch == close && !isEscaped(s, i) { depth -= 1 }
            i += 1
        }
        return depth <= 0
    }

    private func handlePairInsert(_ str: String) -> Bool {
        let s = ns
        let sel = selectedRange()
        let c = (str as NSString).character(at: 0)
        let next: unichar? = NSMaxRange(sel) < s.length ? s.character(at: NSMaxRange(sel)) : nil
        let prev: unichar? = sel.location > 0 ? s.character(at: sel.location - 1) : nil
        let escaped = isEscaped(s, sel.location)

        if let close = Self.openers[c] {
            let closeStr = String(utf16CodeUnits: [close], count: 1)
            if sel.length > 0 {
                let inner = s.substring(with: sel)
                let closing = escaped ? "\\" + closeStr : closeStr
                return replace(sel, with: str + inner + closing,
                               select: NSRange(location: sel.location + 1, length: (inner as NSString).length))
            }
            guard shouldAutoClose(next: next) else { return false }
            if isInComment(at: sel.location) { return false }
            let insertion = escaped ? str + "\\" + closeStr : str + closeStr
            breakUndoCoalescing()
            return replace(sel, with: insertion, select: NSRange(location: sel.location + 1, length: 0))
        }

        if let open = Self.closers[c] {
            guard sel.length == 0, next == c else { return false }
            guard lineIsBalanced(open: open, close: c, around: sel.location) else { return false }
            setSelectedRange(NSRange(location: sel.location + 1, length: 0))
            return true
        }

        if c == 36 { // $
            if escaped || isInComment(at: sel.location) { return false }
            if sel.length > 0 {
                let inner = s.substring(with: sel)
                return replace(sel, with: "$" + inner + "$",
                               select: NSRange(location: sel.location + 1, length: (inner as NSString).length))
            }
            if next == 36 {
                if prev == 36 && !isEscaped(s, sel.location - 1) {
                    // $|$ → $$|$$
                    return replace(sel, with: "$$", select: NSRange(location: sel.location + 1, length: 0))
                }
                setSelectedRange(NSRange(location: sel.location + 1, length: 0))
                return true
            }
            if let h = highlighter, let storage = textStorage, h.state(at: sel.location, in: storage).isMath {
                return false // 正在公式里：这是收尾的 $
            }
            guard shouldAutoClose(next: next) else { return false }
            if let p = prev, CompletionEngine.isLetter(p) || (p >= 48 && p <= 57) { return false }
            breakUndoCoalescing()
            return replace(sel, with: "$$", select: NSRange(location: sel.location + 1, length: 0))
        }
        return false
    }

    override func deleteBackward(_ sender: Any?) {
        let sel = selectedRange()
        let s = ns
        if !hasMarkedText(), sel.length == 0, sel.location > 0 {
            // 成对删除：{|} [|] (|) $|$
            if autoPairEnabled, sel.location < s.length {
                let prev = s.character(at: sel.location - 1)
                let next = s.character(at: sel.location)
                let isPair = Self.openers[prev] == next || (prev == 36 && next == 36)
                if isPair && !isEscaped(s, sel.location - 1) {
                    replace(NSRange(location: sel.location - 1, length: 2), with: "")
                    refreshCompletionAfterDelete()
                    return
                }
            }
            // 在行首缩进中退格：一次删除一个缩进单位
            let line = lineContentRange(at: sel.location)
            let before = s.substring(with: NSRange(location: line.location, length: sel.location - line.location))
            let unit = max(1, indentUnit.count)
            if before.count >= 2, before.allSatisfy({ $0 == " " }) {
                let remove = before.count % unit == 0 ? unit : before.count % unit
                replace(NSRange(location: sel.location - remove, length: remove), with: "")
                return
            }
        }
        super.deleteBackward(sender)
        refreshCompletionAfterDelete()
    }

    private func refreshCompletionAfterDelete() {
        if isCompletionVisible { updateCompletion() }
    }

    override func insertNewline(_ sender: Any?) {
        if isCompletionVisible, let item = completionPanel?.selectedItem, let ctx = completionContext {
            // 已经完整输入了一个不带参数的命令时，回车直接换行
            let typed = ns.substring(with: ctx.replaceRange)
            if !(ctx.kind == .command && item.insertText == typed) {
                acceptCompletion(item)
                return
            }
        }
        hideCompletion()
        if hasMarkedText() {
            super.insertNewline(sender)
            return
        }
        smartNewline()
    }

    override func insertNewlineIgnoringFieldEditor(_ sender: Any?) {
        hideCompletion()
        let sel = selectedRange()
        let line = lineContentRange(at: sel.location)
        let indent = leadingWhitespace(ns.substring(with: line))
        replace(sel, with: "\n" + indent)
    }

    private func smartNewline() {
        let s = ns
        let sel = selectedRange()
        let line = lineContentRange(at: sel.location)
        let before = s.substring(with: NSRange(location: line.location, length: sel.location - line.location))
        let afterStart = min(NSMaxRange(sel), NSMaxRange(line))
        let after = s.substring(with: NSRange(location: afterStart, length: NSMaxRange(line) - afterStart))
        let indent = leadingWhitespace(before)
        let trimmedBefore = before.trimmingCharacters(in: .whitespaces)
        let afterTrimmed = after.trimmingCharacters(in: .whitespaces)
        breakUndoCoalescing()

        // 1) \begin{env} 后回车：自动补上 \end{env}
        if afterTrimmed.isEmpty, let env = trailingBeginEnvironment(before), needsEnd(for: env) {
            let body = Self.listEnvironments.contains(env) ? "\\item " : ""
            let first = "\n" + indent + indentUnit + body
            let text = first + "\n" + indent + "\\end{\(env)}"
            let range = NSRange(location: sel.location, length: NSMaxRange(line) - sel.location)
            replace(range, with: text, select: NSRange(location: sel.location + (first as NSString).length, length: 0))
            breakUndoCoalescing()
            return
        }

        // 2) 列表：\item 续行；空的 \item 回车则删除它
        if trimmedBefore.hasPrefix("\\item") && sel.length == 0 {
            if (trimmedBefore == "\\item" || trimmedBefore == "\\item[]") && afterTrimmed.isEmpty {
                replace(NSRange(location: line.location, length: line.length), with: "")
                return
            }
            replace(sel, with: "\n" + indent + "\\item ")
            return
        }

        // 3) 行末是开括号：增加缩进；若光标后紧跟对应闭括号，则把它放到下一行
        if let last = before.last, last == "{" || last == "[" || last == "(" {
            let closer: Character = last == "{" ? "}" : (last == "[" ? "]" : ")")
            if after.first == closer {
                let first = "\n" + indent + indentUnit
                replace(sel, with: first + "\n" + indent,
                        select: NSRange(location: sel.location + (first as NSString).length, length: 0))
            } else {
                replace(sel, with: "\n" + indent + indentUnit)
            }
            return
        }

        // 4) 普通换行：保持缩进（光标后的空白被吃掉）
        var range = sel
        if sel.length == 0 {
            var k = sel.location
            while k < NSMaxRange(line), s.character(at: k) == 32 || s.character(at: k) == 9 { k += 1 }
            if afterTrimmed.isEmpty { range.length = k - sel.location }
        }
        replace(range, with: "\n" + indent)
    }

    private func trailingBeginEnvironment(_ before: String) -> String? {
        let pattern = #"\\begin\s*\{([^{}]+)\}(\s*(\[[^\]]*\]|\{[^{}]*\}))*\s*$"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let b = before as NSString
        guard let m = re.firstMatch(in: before, range: NSRange(location: 0, length: b.length)) else { return nil }
        // \begin 前面不能是注释
        let head = b.substring(to: m.range.location)
        if head.contains("%") && !head.contains("\\%") { return nil }
        return b.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
    }

    /// 全文中该环境的 \begin 多于 \end 时才需要补全
    private func needsEnd(for env: String) -> Bool {
        let text = ns
        guard text.length < 4_000_000 else { return true }
        let escaped = NSRegularExpression.escapedPattern(for: env)
        guard let re = try? NSRegularExpression(pattern: #"\\(begin|end)\s*\{"# + escaped + #"\}"#) else { return true }
        var balance = 0
        re.enumerateMatches(in: text as String, range: NSRange(location: 0, length: text.length)) { m, _, _ in
            guard let m else { return }
            if text.substring(with: m.range(at: 1)) == "begin" { balance += 1 } else { balance -= 1 }
        }
        return balance > 0
    }

    override func insertTab(_ sender: Any?) {
        if isCompletionVisible, let item = completionPanel?.selectedItem {
            acceptCompletion(item)
            return
        }
        if advanceSnippet(backwards: false) { return }
        let sel = selectedRange()
        if sel.length > 0 && ns.substring(with: sel).contains("\n") {
            shiftRight(nil)
            return
        }
        let line = lineContentRange(at: sel.location)
        let col = sel.location - line.location
        let unit = max(1, indentUnit.count)
        let n = unit - (col % unit)
        super.insertText(String(repeating: " ", count: n), replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    override func insertBacktab(_ sender: Any?) {
        if snippetSession != nil {
            _ = advanceSnippet(backwards: true)
            return
        }
        shiftLeft(nil)
    }

    // MARK: - 片段

    func insertSnippet(_ snippet: String, replacing range: NSRange) {
        let line = lineContentRange(at: range.location)
        let indent = leadingWhitespace(ns.substring(with: NSRange(location: line.location, length: range.location - line.location)))
        let parsed = SnippetParser.parse(snippet, indent: indent, unit: indentUnit)
        endSnippetSession()
        breakUndoCoalescing()
        guard replace(range, with: parsed.text) else { return }
        breakUndoCoalescing()
        let base = range.location
        let stops = parsed.stops.map { NSRange(location: $0.location + base, length: $0.length) }
        if stops.count > 1 {
            snippetSession = SnippetSession(stops: stops, current: 0)
            setSelectedRange(stops[0])
            needsDisplay = true
        } else if let last = stops.last {
            setSelectedRange(last)
        }
        scrollRangeToVisible(selectedRange())
    }

    func insertSnippetAtSelection(_ snippet: String) {
        insertSnippet(snippet, replacing: selectedRange())
        window?.makeFirstResponder(self)
    }

    private func advanceSnippet(backwards: Bool) -> Bool {
        guard var s = snippetSession else { return false }
        let target = backwards ? s.current - 1 : s.current + 1
        if target < 0 { return true }
        guard target < s.stops.count else {
            endSnippetSession()
            return false
        }
        s.current = target
        snippetSession = s
        let r = s.stops[target]
        if target == s.stops.count - 1 { snippetSession = nil }
        setSelectedRange(r)
        scrollRangeToVisible(r)
        needsDisplay = true
        return true
    }

    private func endSnippetSession() {
        guard snippetSession != nil else { return }
        snippetSession = nil
        needsDisplay = true
    }

    // MARK: - 自动补全

    var isCompletionVisible: Bool { completionPanel?.isVisible == true }

    private func afterTyping(_ str: String) {
        guard completionEnabled, !hasMarkedText(), let u = str.utf16.first, str.utf16.count == 1 else {
            hideCompletion()
            return
        }
        // 空白与大部分标点直接关闭补全
        if u == 32 || u == 10 || u == 9 {
            if isCompletionVisible { updateCompletion() }
            return
        }
        updateCompletion()
    }

    func updateCompletion(explicit: Bool = false) {
        guard let storage = textStorage else { return }
        let sel = selectedRange()
        guard sel.length == 0, !hasMarkedText() else { hideCompletion(); return }
        let text = storage.mutableString as NSString
        guard let ctx = CompletionEngine.context(in: text, cursor: sel.location) else { hideCompletion(); return }
        if !explicit && isInComment(at: sel.location) { hideCompletion(); return }
        let inMath = highlighter?.state(at: sel.location, in: storage).isMath ?? false
        let items = CompletionEngine.items(for: ctx, workspace: workspace, inMath: inMath, text: text,
                                           cursor: sel.location, currentFile: fileURL)
        guard !items.isEmpty else { hideCompletion(); return }
        completionContext = ctx
        showCompletionPanel(items, anchor: ctx.replaceRange.location, isCommand: ctx.kind == .command)
    }

    private func showCompletionPanel(_ items: [CompletionItem], anchor: Int, isCommand: Bool) {
        guard let window else { return }
        let panel: CompletionPanel
        if let p = completionPanel {
            panel = p
        } else {
            panel = CompletionPanel()
            panel.onAccept = { [weak self] item in self?.acceptCompletion(item) }
            completionPanel = panel
        }
        panel.setItems(items)
        var actual = NSRange()
        let rect = firstRect(forCharacterRange: NSRange(location: anchor, length: 0), actualRange: &actual)
        guard rect.origin.x.isFinite, rect != .zero else { return }
        let size = panel.frame.size
        var origin = NSPoint(x: rect.minX - 35, y: rect.minY - size.height - 3)
        if let screen = window.screen?.visibleFrame {
            if origin.y < screen.minY { origin.y = rect.maxY + 3 }
            if origin.x + size.width > screen.maxX { origin.x = screen.maxX - size.width - 4 }
            if origin.x < screen.minX { origin.x = screen.minX + 4 }
        }
        panel.setFrameOrigin(origin)
        if panel.parent == nil { window.addChildWindow(panel, ordered: .above) }
        panel.orderFront(nil)
    }

    func hideCompletion() {
        guard let panel = completionPanel else { return }
        completionContext = nil
        if panel.isVisible || panel.parent != nil {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
    }

    func acceptCompletion(_ item: CompletionItem) {
        guard let storage = textStorage else { return }
        hideCompletion()
        let text = storage.mutableString as NSString
        let cursor = selectedRange().location
        guard let ctx = CompletionEngine.context(in: text, cursor: cursor) else { return }
        var range = ctx.replaceRange
        switch ctx.kind {
        case .command:
            var snippet = item.insertText
            // 后面已经有 { 时只插入命令名
            if NSMaxRange(range) < text.length, text.character(at: NSMaxRange(range)) == 123 {
                snippet = item.title.replacingOccurrences(of: "$", with: "")
            }
            insertSnippet(snippet, replacing: range)
            // 插入了 \begin{}、\ref{} 之类的命令后，紧接着弹出参数补全
            DispatchQueue.main.async { [weak self] in self?.triggerArgumentCompletionIfNeeded() }
        case .environment(let isEnd):
            if isEnd {
                var end = NSMaxRange(range)
                let hasClose = end < text.length && text.character(at: end) == 125
                replace(range, with: item.insertText + (hasClose ? "" : "}"))
                end = range.location + (item.insertText as NSString).length + 1
                setSelectedRange(NSRange(location: min(end, ns.length), length: 0))
            } else {
                var end = NSMaxRange(range)
                if end < text.length && text.character(at: end) == 125 { end += 1 }
                range = NSRange(location: ctx.commandStart, length: end - ctx.commandStart)
                insertSnippet(item.insertText, replacing: range)
            }
        default:
            let end = NSMaxRange(range)
            let hasClose = end < text.length && text.character(at: end) == 125
            replace(range, with: item.insertText + (hasClose ? "" : "}"))
            let after = range.location + (item.insertText as NSString).length + 1
            setSelectedRange(NSRange(location: min(after, ns.length), length: 0))
        }
    }

    private func triggerArgumentCompletionIfNeeded() {
        let sel = selectedRange()
        guard completionEnabled, sel.length == 0, sel.location > 0, ns.character(at: sel.location - 1) == 123 else { return }
        guard let ctx = CompletionEngine.context(in: ns, cursor: sel.location), ctx.kind != .command else { return }
        updateCompletion()
    }

    override func moveUp(_ sender: Any?) {
        if isCompletionVisible { completionPanel?.moveSelection(by: -1); return }
        super.moveUp(sender)
    }

    override func moveDown(_ sender: Any?) {
        if isCompletionVisible { completionPanel?.moveSelection(by: 1); return }
        super.moveDown(sender)
    }

    override func scrollPageUp(_ sender: Any?) {
        if isCompletionVisible { completionPanel?.moveSelection(by: -8); return }
        super.scrollPageUp(sender)
    }

    override func scrollPageDown(_ sender: Any?) {
        if isCompletionVisible { completionPanel?.moveSelection(by: 8); return }
        super.scrollPageDown(sender)
    }

    override func moveLeft(_ sender: Any?) {
        hideCompletion()
        super.moveLeft(sender)
    }

    override func moveRight(_ sender: Any?) {
        hideCompletion()
        super.moveRight(sender)
    }

    override func cancelOperation(_ sender: Any?) {
        if isCompletionVisible {
            hideCompletion()
            return
        }
        if snippetSession != nil {
            endSnippetSession()
            return
        }
        if enclosingScrollView?.isFindBarVisible == true {
            let item = NSMenuItem()
            item.tag = NSTextFinder.Action.hideFindInterface.rawValue
            performTextFinderAction(item)
            return
        }
        updateCompletion(explicit: true)
    }

    override func complete(_ sender: Any?) {
        updateCompletion(explicit: true)
    }

    @objc func showCompletions(_ sender: Any?) {
        updateCompletion(explicit: true)
    }

    override func resignFirstResponder() -> Bool {
        hideCompletion()
        return super.resignFirstResponder()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { hideCompletion() }
        super.viewWillMove(toWindow: newWindow)
    }

    // MARK: - 编辑命令

    /// 选区覆盖的完整行范围（包含末尾换行）
    private func selectedLinesRange() -> NSRange {
        let s = ns
        let sel = selectedRange()
        let first = s.lineRange(for: NSRange(location: sel.location, length: 0))
        let endLoc = sel.length > 0 ? NSMaxRange(sel) - 1 : sel.location
        let last = s.lineRange(for: NSRange(location: min(endLoc, max(0, s.length)), length: 0))
        return NSUnionRange(first, last)
    }

    private func transformSelectedLines(_ transform: ([String]) -> [String]) {
        let s = ns
        let sel = selectedRange()
        let block = selectedLinesRange()
        let text = s.substring(with: block)
        let trailingNewline = text.hasSuffix("\n")
        var lines = text.components(separatedBy: "\n")
        if trailingNewline { lines.removeLast() }
        let newLines = transform(lines)
        let newText = newLines.joined(separator: "\n") + (trailingNewline ? "\n" : "")
        guard newText != text else { return }
        breakUndoCoalescing()
        let newLen = (newText as NSString).length - (trailingNewline ? 1 : 0)
        if sel.length == 0 && lines.count == 1 {
            let delta = (newLines.first.map { ($0 as NSString).length } ?? 0) - (lines[0] as NSString).length
            let caret = max(block.location, sel.location + delta)
            replace(block, with: newText, select: NSRange(location: caret, length: 0))
        } else {
            replace(block, with: newText, select: NSRange(location: block.location, length: max(0, newLen)))
        }
        breakUndoCoalescing()
    }

    @objc func toggleComment(_ sender: Any?) {
        transformSelectedLines { lines in
            let nonEmpty = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            guard !nonEmpty.isEmpty else { return lines.map { $0 + "% " } }
            let allCommented = nonEmpty.allSatisfy { $0.trimmingCharacters(in: .whitespaces).hasPrefix("%") }
            if allCommented {
                return lines.map { line in
                    guard let idx = line.firstIndex(of: "%"), line[..<idx].allSatisfy({ $0 == " " || $0 == "\t" }) else { return line }
                    var l = line
                    let after = l.index(after: idx)
                    if after < l.endIndex && l[after] == " " {
                        l.removeSubrange(idx...after)
                    } else {
                        l.remove(at: idx)
                    }
                    return l
                }
            }
            let minIndent = nonEmpty.map { line in line.prefix(while: { $0 == " " || $0 == "\t" }).count }.min() ?? 0
            return lines.map { line in
                if line.trimmingCharacters(in: .whitespaces).isEmpty { return line }
                let idx = line.index(line.startIndex, offsetBy: minIndent)
                return String(line[..<idx]) + "% " + String(line[idx...])
            }
        }
    }

    @objc func shiftRight(_ sender: Any?) {
        let unit = indentUnit
        transformSelectedLines { lines in
            lines.map { $0.trimmingCharacters(in: .whitespaces).isEmpty ? $0 : unit + $0 }
        }
    }

    @objc func shiftLeft(_ sender: Any?) {
        let unitCount = max(1, indentUnit.count)
        transformSelectedLines { lines in
            lines.map { line in
                if line.hasPrefix("\t") { return String(line.dropFirst()) }
                let spaces = line.prefix(while: { $0 == " " }).count
                return String(line.dropFirst(min(spaces, unitCount)))
            }
        }
    }

    private func wrapSelection(command: String) {
        let s = ns
        let sel = selectedRange()
        let prefix = "\\\(command){"
        let pLen = (prefix as NSString).length
        // 已经被同一命令包裹：取消包裹
        if sel.length > 0, sel.location >= pLen, NSMaxRange(sel) < s.length,
           s.substring(with: NSRange(location: sel.location - pLen, length: pLen)) == prefix,
           s.character(at: NSMaxRange(sel)) == 125 {
            let inner = s.substring(with: sel)
            replace(NSRange(location: sel.location - pLen, length: sel.length + pLen + 1), with: inner,
                    select: NSRange(location: sel.location - pLen, length: sel.length))
            return
        }
        if sel.length > 0 {
            let inner = s.substring(with: sel)
            replace(sel, with: prefix + inner + "}", select: NSRange(location: sel.location + pLen, length: sel.length))
        } else {
            insertSnippet(prefix + "$1}$0", replacing: sel)
        }
    }

    @objc func texBold(_ sender: Any?) { wrapSelection(command: "textbf") }
    @objc func texItalic(_ sender: Any?) { wrapSelection(command: "textit") }
    @objc func texEmph(_ sender: Any?) { wrapSelection(command: "emph") }
    @objc func texUnderline(_ sender: Any?) { wrapSelection(command: "underline") }
    @objc func texTypewriter(_ sender: Any?) { wrapSelection(command: "texttt") }

    @objc func insertInlineMath(_ sender: Any?) {
        let sel = selectedRange()
        if sel.length > 0 {
            let inner = ns.substring(with: sel)
            replace(sel, with: "$" + inner + "$", select: NSRange(location: sel.location + 1, length: sel.length))
        } else {
            insertSnippet("$$1$$0", replacing: sel)
        }
    }

    @objc func insertDisplayMath(_ sender: Any?) {
        let sel = selectedRange()
        let inner = sel.length > 0 ? ns.substring(with: sel) : "$1"
        insertSnippet("\\[\n\t\(inner)\n\\]$0", replacing: sel)
    }

    @objc func syncToPDF(_ sender: Any?) {
        workspace?.forwardSync()
    }

    @objc func goToLinePrompt(_ sender: Any?) {
        guard let input = Workspace.askForName(title: "跳转到行", message: "输入行号，也可以写成「行:列」。",
                                               defaultValue: "\(currentLineNumber)") else { return }
        let parts = input.split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard let line = parts.first else { NSSound.beep(); return }
        reveal(line: line, column: parts.count > 1 ? parts[1] : nil, length: 0, flash: true)
    }

    // MARK: - 定位

    func range(ofLine line: Int) -> NSRange? {
        guard let storage = textStorage else { return nil }
        if let h = highlighter, h.lineCount > 0 {
            let idx = max(0, min(line - 1, h.lineCount - 1))
            guard line - 1 < h.lineCount else { return h.lineRange(h.lineCount - 1, length: storage.length) }
            return h.lineRange(idx, length: storage.length)
        }
        return Workspace.lineRange(in: storage.mutableString, line: max(1, line))
    }

    func reveal(line: Int, column: Int?, length: Int, flash: Bool) {
        guard let lr = range(ofLine: line) else { return }
        var target = NSRange(location: lr.location, length: 0)
        if let c = column, c >= 1 {
            target.location = min(lr.location + c - 1, NSMaxRange(lr))
            target.length = max(0, min(length, NSMaxRange(lr) - target.location))
        }
        setSelectedRange(target)
        scrollToCenter(target)
        if flash {
            let r = target.length > 0 ? target : lr
            if r.length > 0 {
                DispatchQueue.main.async { [weak self] in self?.showFindIndicator(for: r) }
            }
        }
    }

    func scrollToCenter(_ range: NSRange) {
        guard let lm = layoutManager, let tc = textContainer, let sv = enclosingScrollView, let storage = textStorage else { return }
        let r = NSRange(location: min(range.location, storage.length), length: min(range.length, storage.length - min(range.location, storage.length)))
        let gr = lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil)
        var rect: NSRect
        if r.location >= storage.length && storage.length > 0 {
            rect = lm.extraLineFragmentRect.isEmpty ? lm.lineFragmentRect(forGlyphAt: max(0, lm.numberOfGlyphs - 1), effectiveRange: nil) : lm.extraLineFragmentRect
        } else if gr.length == 0 && storage.length > 0 {
            rect = lm.lineFragmentRect(forGlyphAt: min(gr.location, max(0, lm.numberOfGlyphs - 1)), effectiveRange: nil)
        } else {
            rect = lm.boundingRect(forGlyphRange: gr, in: tc)
        }
        rect.origin.y += textContainerOrigin.y
        let visible = sv.contentView.bounds
        if rect.minY >= visible.minY + 30 && rect.maxY <= visible.maxY - 30 { return }
        let maxY = max(0, frame.height - visible.height)
        let y = min(max(0, rect.midY - visible.height / 2), maxY)
        sv.contentView.scroll(to: NSPoint(x: visible.minX, y: y))
        sv.reflectScrolledClipView(sv.contentView)
    }

    // MARK: - 鼠标

    override func mouseDown(with event: NSEvent) {
        hideCompletion()
        if event.modifierFlags.contains(.command) && !event.modifierFlags.contains(.shift) {
            let p = convert(event.locationInWindow, from: nil)
            let idx = characterIndexForInsertion(at: p)
            setSelectedRange(NSRange(location: idx, length: 0))
            if let def = definitionTarget(at: idx) {
                def.perform()
            } else {
                workspace?.forwardSync()
            }
            return
        }
        super.mouseDown(with: event)
    }

    struct DefinitionTarget {
        let title: String
        let perform: () -> Void
    }

    /// 光标处的 \ref{..}、\cite{..}、\input{..} 等可以跳转的目标
    func definitionTarget(at idx: Int) -> DefinitionTarget? {
        guard let ws = workspace else { return nil }
        let s = ns
        guard s.length > 0 else { return nil }
        let line = lineContentRange(at: min(idx, s.length))
        // 找到包围 idx 的 {...}
        var open = idx - 1
        while open >= line.location {
            let ch = s.character(at: open)
            if ch == 123 { break }
            if ch == 125 && open != idx - 1 { return nil }
            open -= 1
        }
        guard open >= line.location, s.character(at: open) == 123 else { return nil }
        var close = idx
        while close < NSMaxRange(line) {
            let ch = s.character(at: close)
            if ch == 125 { break }
            if ch == 123 { return nil }
            close += 1
        }
        guard close < NSMaxRange(line) else { return nil }
        // 命令名（跳过可选参数）
        var q = open
        while q > line.location && s.character(at: q - 1) == 93 {
            var r = q - 1
            while r > line.location && s.character(at: r) != 91 { r -= 1 }
            q = r
        }
        var nameStart = q
        while nameStart > line.location && (CompletionEngine.isLetter(s.character(at: nameStart - 1)) || s.character(at: nameStart - 1) == 42) {
            nameStart -= 1
        }
        guard nameStart > line.location, s.character(at: nameStart - 1) == 92, nameStart < q else { return nil }
        var name = s.substring(with: NSRange(location: nameStart, length: q - nameStart))
        if name.hasSuffix("*") { name.removeLast() }
        let arg = s.substring(with: NSRange(location: open + 1, length: close - open - 1))
        // 逗号分隔时取光标所在的那一项
        var offset = 0
        var key = arg
        let rel = max(0, idx - open - 1)
        for part in arg.components(separatedBy: ",") {
            let len = (part as NSString).length
            if rel <= offset + len { key = part; break }
            offset += len + 1
        }
        key = key.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return nil }

        let baseDir = (ws.compileTarget() ?? fileURL ?? ws.rootURL).deletingLastPathComponent()
        let localDir = fileURL?.deletingLastPathComponent() ?? baseDir
        func resolve(_ path: String, extensions: [String]) -> URL? {
            for dir in [baseDir, localDir] {
                let u = dir.appendingPathComponent(path).standardizedFileURL
                if FileManager.default.fileExists(atPath: u.path), !u.hasDirectoryPath, u.pathExtension != "" || extensions.isEmpty {
                    if FileManager.default.fileExists(atPath: u.path) { return u }
                }
                for ext in extensions {
                    let e = u.appendingPathExtension(ext)
                    if FileManager.default.fileExists(atPath: e.path) { return e }
                }
            }
            return nil
        }

        if CompletionEngine.refCommands.contains(name) {
            guard let label = ws.labels.first(where: { $0.name == key }) else { return nil }
            return DefinitionTarget(title: "跳转到标签「\(key)」") { [weak ws] in
                ws?.openFile(label.fileURL, line: label.line, flash: true)
            }
        }
        if CompletionEngine.citeCommands.contains(name) {
            guard let c = ws.citations.first(where: { $0.entry.key == key }) else { return nil }
            return DefinitionTarget(title: "打开文献条目「\(key)」") { [weak ws] in
                ws?.openFile(c.fileURL, line: c.entry.line, flash: true)
            }
        }
        switch name {
        case "input", "include", "subfile", "includeonly":
            guard let u = resolve(key, extensions: ["tex"]) else { return nil }
            return DefinitionTarget(title: "打开 \(u.lastPathComponent)") { [weak ws] in ws?.openFile(u) }
        case "includegraphics", "includesvg", "includepdf":
            guard let u = resolve(key, extensions: ["pdf", "png", "jpg", "jpeg", "eps", "svg"]) else { return nil }
            return DefinitionTarget(title: "打开图片 \(u.lastPathComponent)") { NSWorkspace.shared.open(u) }
        case "bibliography", "addbibresource", "addglobalbib":
            guard let u = resolve(key, extensions: ["bib"]) else { return nil }
            return DefinitionTarget(title: "打开 \(u.lastPathComponent)") { [weak ws] in ws?.openFile(u) }
        case "usepackage", "documentclass", "RequirePackage":
            guard let texdoc = TeXToolchain.executable("texdoc") else { return nil }
            return DefinitionTarget(title: "查看「\(key)」的文档") {
                let r = ProcessRunner(executable: texdoc, arguments: [key], cwd: nil, environment: TeXToolchain.environment())
                Task { _ = await r.run() }
            }
        default:
            return nil
        }
    }

    @objc private func performDefinitionItem(_ sender: NSMenuItem) {
        (sender.representedObject as? DefinitionBox)?.target.perform()
    }

    private final class DefinitionBox: NSObject {
        let target: DefinitionTarget
        init(_ t: DefinitionTarget) { target = t }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        hideCompletion()
        let p = convert(event.locationInWindow, from: nil)
        let idx = characterIndexForInsertion(at: p)
        if !NSLocationInRange(idx, selectedRange()) || selectedRange().length == 0 {
            setSelectedRange(NSRange(location: idx, length: 0))
        }
        let menu = NSMenu()
        menu.autoenablesItems = true

        // 拼写建议
        if isContinuousSpellCheckingEnabled, selectedRange().length == 0 {
            let wordRange = selectionRange(forProposedRange: NSRange(location: idx, length: 0), granularity: .selectByWord)
            if wordRange.length > 0 {
                let word = ns.substring(with: wordRange)
                let checker = NSSpellChecker.shared
                let miss = checker.checkSpelling(of: word, startingAt: 0)
                if miss.location != NSNotFound {
                    let guesses = checker.guesses(forWordRange: NSRange(location: 0, length: (word as NSString).length), in: word,
                                                  language: nil, inSpellDocumentWithTag: spellCheckerDocumentTag) ?? []
                    for g in guesses.prefix(5) {
                        let item = NSMenuItem(title: g, action: #selector(replaceWordFromMenu(_:)), keyEquivalent: "")
                        item.target = self
                        item.representedObject = [NSValue(range: wordRange), g] as [Any]
                        menu.addItem(item)
                    }
                    if guesses.isEmpty {
                        let none = NSMenuItem(title: "没有拼写建议", action: nil, keyEquivalent: "")
                        none.isEnabled = false
                        menu.addItem(none)
                    }
                    let ignore = NSMenuItem(title: "忽略拼写", action: #selector(ignoreWordFromMenu(_:)), keyEquivalent: "")
                    ignore.target = self
                    ignore.representedObject = word
                    menu.addItem(ignore)
                    let learn = NSMenuItem(title: "学习拼写", action: #selector(learnWordFromMenu(_:)), keyEquivalent: "")
                    learn.target = self
                    learn.representedObject = word
                    menu.addItem(learn)
                    menu.addItem(.separator())
                }
            }
        }

        if let def = definitionTarget(at: idx) {
            let item = NSMenuItem(title: def.title, action: #selector(performDefinitionItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = DefinitionBox(def)
            menu.addItem(item)
        }
        let sync = NSMenuItem(title: "在 PDF 中显示", action: #selector(syncToPDF(_:)), keyEquivalent: "j")
        sync.keyEquivalentModifierMask = [.command, .shift]
        sync.target = self
        menu.addItem(sync)
        menu.addItem(.separator())
        menu.addItem(withTitle: "剪切", action: #selector(cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: "拷贝", action: #selector(copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "粘贴", action: #selector(paste(_:)), keyEquivalent: "v")
        menu.addItem(.separator())
        let comment = menu.addItem(withTitle: "注释 / 取消注释", action: #selector(toggleComment(_:)), keyEquivalent: "/")
        comment.target = self
        let bold = menu.addItem(withTitle: "加粗", action: #selector(texBold(_:)), keyEquivalent: "b")
        bold.target = self
        let italic = menu.addItem(withTitle: "斜体", action: #selector(texItalic(_:)), keyEquivalent: "i")
        italic.target = self
        let math = menu.addItem(withTitle: "行内公式", action: #selector(insertInlineMath(_:)), keyEquivalent: "")
        math.target = self
        return menu
    }

    @objc private func replaceWordFromMenu(_ sender: NSMenuItem) {
        guard let arr = sender.representedObject as? [Any], let v = arr.first as? NSValue, let word = arr.last as? String else { return }
        replace(v.rangeValue, with: word)
    }

    @objc private func ignoreWordFromMenu(_ sender: NSMenuItem) {
        guard let w = sender.representedObject as? String else { return }
        NSSpellChecker.shared.ignoreWord(w, inSpellDocumentWithTag: spellCheckerDocumentTag)
        checkTextInDocument(nil)
    }

    @objc private func learnWordFromMenu(_ sender: NSMenuItem) {
        guard let w = sender.representedObject as? String else { return }
        NSSpellChecker.shared.learnWord(w)
        checkTextInDocument(nil)
    }

    // MARK: - 拖放与粘贴

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        var types = super.acceptableDragTypes
        if !types.contains(.fileURL) { types.append(.fileURL) }
        return types
    }

    override func dragOperation(for dragInfo: NSDraggingInfo, type: NSPasteboard.PasteboardType) -> NSDragOperation {
        if type == .fileURL { return .copy }
        return super.dragOperation(for: dragInfo, type: type)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            let p = convert(sender.draggingLocation, from: nil)
            let idx = characterIndexForInsertion(at: p)
            setSelectedRange(NSRange(location: idx, length: 0))
            insertFileReferences(urls)
            window?.makeFirstResponder(self)
            return true
        }
        return super.performDragOperation(sender)
    }

    /// 插入文件引用：图片 → figure 环境；.tex → \input；.bib → \bibliography
    func insertFileReferences(_ urls: [URL]) {
        guard let ws = workspace else { return }
        let base = (ws.compileTarget() ?? fileURL ?? ws.rootURL).deletingLastPathComponent()
        var parts: [String] = []
        var first = true
        for url in urls {
            let rel = ws.relativePath(from: base, to: url).replacingOccurrences(of: "$", with: "")
            let ext = url.pathExtension.lowercased()
            switch ext {
            case "png", "jpg", "jpeg", "pdf", "eps":
                let name = url.deletingPathExtension().lastPathComponent
                let label = name.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
                if first {
                    parts.append("\\begin{figure}[htbp]\n\t\\centering\n\t\\includegraphics[width=${1:0.8}\\linewidth]{\(rel)}\n\t\\caption{$2}\n\t\\label{fig:\(label)}\n\\end{figure}")
                } else {
                    parts.append("\\begin{figure}[htbp]\n\t\\centering\n\t\\includegraphics[width=0.8\\linewidth]{\(rel)}\n\t\\caption{}\n\t\\label{fig:\(label)}\n\\end{figure}")
                }
                first = false
            case "tex":
                parts.append("\\input{\((rel as NSString).deletingPathExtension)}")
            case "bib":
                parts.append("\\bibliography{\((rel as NSString).deletingPathExtension)}")
            default:
                parts.append(rel)
            }
        }
        guard !parts.isEmpty else { return }
        insertSnippet(parts.joined(separator: "\n") + "$0", replacing: selectedRange())
    }

    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty,
           workspace != nil {
            insertFileReferences(urls)
            return
        }
        let hasText = pb.availableType(from: [.string]) != nil
        if !hasText, pb.availableType(from: [.png, .tiff]) != nil, let url = savePastedImage(pb) {
            insertFileReferences([url])
            return
        }
        super.paste(sender)
    }

    /// 把剪贴板里的图片（例如截图）保存到项目的 figures 文件夹
    private func savePastedImage(_ pb: NSPasteboard) -> URL? {
        guard let ws = workspace else { return nil }
        var data = pb.data(forType: .png)
        if data == nil, let tiff = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff) {
            data = rep.representation(using: .png, properties: [:])
        }
        guard let png = data else { return nil }
        let base = (ws.compileTarget() ?? fileURL ?? ws.rootURL).deletingLastPathComponent()
        let dir = base.appendingPathComponent("figures")
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let url = dir.appendingPathComponent("pasted-\(fmt.string(from: Date())).png")
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try png.write(to: url)
            ws.flash("已保存图片到 \(ws.relativePath(from: base, to: url))")
            return url
        } catch {
            ws.presentError("无法保存粘贴的图片", detail: error.localizedDescription)
            return nil
        }
    }

    // MARK: - 菜单可用性

    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(toggleComment(_:)), #selector(shiftLeft(_:)), #selector(shiftRight(_:)),
             #selector(texBold(_:)), #selector(texItalic(_:)), #selector(texEmph(_:)), #selector(texUnderline(_:)),
             #selector(texTypewriter(_:)), #selector(insertInlineMath(_:)), #selector(insertDisplayMath(_:)),
             #selector(goToLinePrompt(_:)), #selector(showCompletions(_:)):
            return isEditable
        case #selector(syncToPDF(_:)):
            return workspace?.pdfURL != nil
        default:
            return super.validateMenuItem(menuItem)
        }
    }
}
