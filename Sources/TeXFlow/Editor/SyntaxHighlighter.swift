import AppKit
import TeXFlowCore

/// 增量语法高亮：每次编辑后快速重新计算各行的行首状态，只给内容或状态改变了的行重新着色。
@MainActor
final class SyntaxHighlighter: NSObject, NSTextStorageDelegate {
    let language: SourceLanguage
    private(set) var lineStarts: [Int] = [0]
    private(set) var lineStates: [LexState] = [.normal]
    private var buffer: [UInt16] = []

    var theme: EditorTheme
    var font: NSFont
    var boldFont: NSFont
    var paragraphStyle: NSParagraphStyle
    /// 让文字在加高的行中垂直居中
    var baselineOffset: CGFloat = 0

    /// 文本改变后（行信息已更新）回调
    var onDidProcessEditing: ((NSRange, Int) -> Void)?

    init(language: SourceLanguage, theme: EditorTheme, font: NSFont, paragraphStyle: NSParagraphStyle) {
        self.language = language
        self.theme = theme
        self.font = font
        self.boldFont = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        self.paragraphStyle = paragraphStyle
        super.init()
    }

    func update(theme: EditorTheme, font: NSFont, paragraphStyle: NSParagraphStyle, baselineOffset: CGFloat) {
        self.theme = theme
        self.font = font
        self.boldFont = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        self.paragraphStyle = paragraphStyle
        self.baselineOffset = baselineOffset
    }

    var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: theme.foreground, .paragraphStyle: paragraphStyle, .baselineOffset: baselineOffset]
    }

    // MARK: - 行信息

    private func refillBuffer(_ storage: NSTextStorage) {
        let ns = storage.mutableString
        let length = ns.length
        if buffer.count != length {
            buffer = [UInt16](repeating: 0, count: length)
        }
        if length > 0 {
            buffer.withUnsafeMutableBufferPointer { p in
                ns.getCharacters(p.baseAddress!, range: NSRange(location: 0, length: length))
            }
        }
    }

    private func rescan() {
        let lang = language
        let result = buffer.withUnsafeBufferPointer { LaTeXLexer.scanDocument($0, language: lang) }
        lineStarts = result.lineStarts
        lineStates = result.states
    }

    /// 二分查找：位置 loc 所在的行（0 起）
    func lineIndex(of loc: Int) -> Int {
        var lo = 0
        var hi = lineStarts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lineStarts[mid] <= loc { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    var lineCount: Int { lineStarts.count }

    /// 行的字符范围（不含换行符）
    func lineRange(_ line: Int, length: Int) -> NSRange {
        let s = lineStarts[line]
        let e = line + 1 < lineStarts.count ? lineStarts[line + 1] - 1 : length
        return NSRange(location: s, length: max(0, e - s))
    }

    /// 任意位置的词法状态（例如判断光标是否在公式中）
    func state(at loc: Int, in storage: NSTextStorage) -> LexState {
        guard language == .latex else { return .normal }
        if buffer.count != storage.length { refillBuffer(storage) }
        let line = lineIndex(of: loc)
        guard line < lineStates.count else { return .normal }
        let start = lineStarts[line]
        let end = min(loc, buffer.count)
        return buffer.withUnsafeBufferPointer { b in
            LaTeXLexer.lexLine(b, start: start, end: end, state: lineStates[line], emit: nil)
        }
    }

    /// 某一行的记号（用于拼写检查过滤等）
    func tokens(inLine line: Int, storage: NSTextStorage) -> [(NSRange, TokenKind)] {
        if buffer.count != storage.length { refillBuffer(storage) }
        guard line < lineStarts.count else { return [] }
        let r = lineRange(line, length: buffer.count)
        var out: [(NSRange, TokenKind)] = []
        buffer.withUnsafeBufferPointer { b in
            if language == .latex {
                _ = LaTeXLexer.lexLine(b, start: r.location, end: NSMaxRange(r), state: lineStates[line]) { s, l, k in
                    out.append((NSRange(location: s, length: l), k))
                }
            } else if language == .bibtex {
                LaTeXLexer.lexBibLine(b, start: r.location, end: NSMaxRange(r)) { s, l, k in
                    out.append((NSRange(location: s, length: l), k))
                }
            }
        }
        return out
    }

    // MARK: - 着色

    func highlightAll(_ storage: NSTextStorage) {
        refillBuffer(storage)
        rescan()
        storage.beginEditing()
        let full = NSRange(location: 0, length: storage.length)
        storage.addAttributes(baseAttributes, range: full)
        if !lineStarts.isEmpty && storage.length > 0 {
            colorLines(0...(lineStarts.count - 1), in: storage, applyBase: false)
        }
        storage.endEditing()
    }

    nonisolated func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                                 range editedRange: NSRange, changeInLength delta: Int) {
        MainActor.assumeIsolated {
            guard editedMask.contains(.editedCharacters) else { return }
            processEdit(textStorage, editedRange: editedRange, delta: delta)
        }
    }

    private func processEdit(_ storage: NSTextStorage, editedRange: NSRange, delta: Int) {
        let oldStates = lineStates
        let oldCount = lineStarts.count
        refillBuffer(storage)
        rescan()
        let length = storage.length
        guard length > 0 else {
            onDidProcessEditing?(editedRange, delta)
            return
        }
        let first = lineIndex(of: editedRange.location)
        let last = lineIndex(of: min(NSMaxRange(editedRange), length))
        var ranges: [ClosedRange<Int>] = [first...last]
        let lineDelta = lineStarts.count - oldCount
        var runStart = -1
        var i = last + 1
        while i < lineStarts.count {
            let old = i - lineDelta
            let changed = old < 0 || old >= oldStates.count || oldStates[old] != lineStates[i]
            if changed {
                if runStart < 0 { runStart = i }
            } else if runStart >= 0 {
                ranges.append(runStart...(i - 1))
                runStart = -1
            }
            i += 1
        }
        if runStart >= 0 { ranges.append(runStart...(lineStarts.count - 1)) }
        for r in ranges {
            if let touched = colorLines(r, in: storage, applyBase: true) {
                // 重设等宽字体会覆盖系统为中文等字符挑选的回退字体，必须重新做字体替换，否则这些字符不显示
                storage.fixFontAttribute(in: touched)
            }
        }
        onDidProcessEditing?(editedRange, delta)
    }

    @discardableResult
    private func colorLines(_ lines: ClosedRange<Int>, in storage: NSTextStorage, applyBase: Bool) -> NSRange? {
        let length = storage.length
        guard length > 0, lines.lowerBound < lineStarts.count else { return nil }
        let upper = min(lines.upperBound, lineStarts.count - 1)
        let start = lineStarts[lines.lowerBound]
        let end = upper + 1 < lineStarts.count ? lineStarts[upper + 1] : length
        guard end > start else { return nil }
        let whole = NSRange(location: start, length: end - start)
        if applyBase {
            storage.addAttributes(baseAttributes, range: whole)
        }
        let theme = self.theme
        let bold = self.boldFont
        let lang = language
        buffer.withUnsafeBufferPointer { b in
            for line in lines.lowerBound...upper {
                let s = lineStarts[line]
                let e = line + 1 < lineStarts.count ? lineStarts[line + 1] - 1 : length
                guard e > s else { continue }
                let emit: LaTeXLexer.Emit = { ts, tl, kind in
                    guard tl > 0 else { return }
                    let r = NSRange(location: ts, length: tl)
                    storage.addAttribute(.foregroundColor, value: theme.color(for: kind), range: r)
                    if kind == .section || kind == .sectionTitle || kind == .bibEntryType {
                        storage.addAttribute(.font, value: bold, range: r)
                    }
                }
                switch lang {
                case .latex:
                    _ = LaTeXLexer.lexLine(b, start: s, end: e, state: lineStates[line], emit: emit)
                case .bibtex:
                    LaTeXLexer.lexBibLine(b, start: s, end: e, emit: emit)
                case .plain:
                    break
                }
            }
        }
        return whole
    }
}
