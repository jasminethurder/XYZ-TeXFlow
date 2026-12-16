import Foundation

/// 语法高亮的记号类型。
public enum TokenKind: UInt8, CaseIterable, Sendable {
    case command        // \foo
    case keyword        // \begin \end \usepackage 等结构性命令
    case section        // \section \chapter ...
    case sectionTitle   // 节标题文字
    case environment    // \begin{name} 里的 name
    case comment        // % 注释
    case mathDelimiter  // $ $$ \( \) \[ \]
    case math           // 公式内容
    case mathCommand    // 公式里的命令
    case brace          // { } [ ]
    case special        // & ~ ^ _ #
    case reference      // \ref{..} \cite{..} \label{..} 等的参数
    case verbatim       // verbatim / lstlisting / \verb 内容
    case bibEntryType   // @article
    case bibKey         // 引用键
    case bibField       // title =
}

/// 每行开头的词法状态（用于跨行的公式、verbatim 环境）。
public enum LexState: Hashable, Sendable {
    case normal
    case inlineDollar
    case inlineParen
    case displayDollar
    case displayBracket
    case mathEnv(UInt8)
    case verbatimEnv(UInt8)

    @inlinable public var isMath: Bool {
        switch self {
        case .normal, .verbatimEnv: return false
        default: return true
        }
    }
}

public enum SourceLanguage: Sendable {
    case latex, bibtex, plain

    public init(pathExtension ext: String) {
        switch ext.lowercased() {
        case "tex", "ltx", "sty", "cls", "dtx", "ins", "tikz", "bbx", "cbx", "lbx", "def", "clo": self = .latex
        case "bib": self = .bibtex
        default: self = .plain
        }
    }
}

/// 一个快速的、基于 UTF-16 的逐行 LaTeX 词法分析器。
/// 设计要点：每行的着色只依赖「该行文本 + 行首状态」，因此可以增量地重新着色。
public enum LaTeXLexer {
    public typealias Emit = (_ start: Int, _ length: Int, _ kind: TokenKind) -> Void

    public static let mathEnvironments: [String] = [
        "equation", "equation*", "align", "align*", "gather", "gather*",
        "multline", "multline*", "flalign", "flalign*", "alignat", "alignat*",
        "eqnarray", "eqnarray*", "math", "displaymath", "dmath", "dmath*",
        "IEEEeqnarray", "IEEEeqnarray*",
    ]

    public static let verbatimEnvironments: [String] = [
        "verbatim", "verbatim*", "Verbatim", "Verbatim*", "BVerbatim", "LVerbatim",
        "lstlisting", "minted", "comment", "filecontents", "filecontents*",
        "luacode", "luacode*", "pycode", "tcblisting", "codeblock",
    ]

    static let mathEnvIndex: [String: UInt8] = {
        var d: [String: UInt8] = [:]
        for (i, n) in mathEnvironments.enumerated() { d[n] = UInt8(i) }
        return d
    }()

    static let verbatimEnvIndex: [String: UInt8] = {
        var d: [String: UInt8] = [:]
        for (i, n) in verbatimEnvironments.enumerated() { d[n] = UInt8(i) }
        return d
    }()

    static let verbatimUnits: [[UInt16]] = verbatimEnvironments.map { Array($0.utf16) }
    static let commentEnvIdx: UInt8 = UInt8(verbatimEnvironments.firstIndex(of: "comment")!)

    enum CommandClass {
        case begin, end, verb, inlineCode(skipBraceGroups: Int), section, keyword
        case reference(TokenKind)
    }

    static let commandClasses: [String: CommandClass] = {
        var d: [String: CommandClass] = [
            "begin": .begin, "end": .end, "verb": .verb,
            "lstinline": .inlineCode(skipBraceGroups: 0),
            "mintinline": .inlineCode(skipBraceGroups: 1),
            "Verb": .verb,
        ]
        for s in ["part", "chapter", "section", "subsection", "subsubsection",
                  "paragraph", "subparagraph", "frametitle", "addchap", "addsec"] {
            d[s] = .section
        }
        for k in ["newcommand", "renewcommand", "providecommand", "newenvironment",
                  "renewenvironment", "newtheorem", "def", "gdef", "edef", "xdef", "let",
                  "DeclareMathOperator", "NewDocumentCommand", "RenewDocumentCommand",
                  "NewDocumentEnvironment", "maketitle", "tableofcontents", "listoffigures",
                  "listoftables", "appendix", "item", "makeatletter", "makeatother",
                  "frontmatter", "mainmatter", "backmatter", "printbibliography",
                  "bibitem", "newif", "fi", "else", "ifx", "if", "ifdefined",
                  "AtBeginDocument", "pagestyle", "thispagestyle", "setlength", "setcounter",
                  "newpage", "clearpage", "cleardoublepage"] {
            d[k] = .keyword
        }
        // 参数作为「引用」着色，命令本身作为关键字
        for k in ["documentclass", "usepackage", "RequirePackage", "input", "include",
                  "includeonly", "subfile", "bibliography", "bibliographystyle",
                  "addbibresource", "LoadClass", "usetheme", "usecolortheme", "usefonttheme",
                  "useinnertheme", "useoutertheme", "import", "subimport"] {
            d[k] = .reference(.keyword)
        }
        // 参数作为「引用」着色，命令本身作为普通命令
        for k in ["label", "ref", "eqref", "pageref", "autoref", "cref", "Cref", "cpageref",
                  "Cpageref", "vref", "Vref", "nameref", "labelcref", "subref",
                  "cite", "citep", "citet", "citealp", "citealt", "citeauthor", "citeyear",
                  "citeyearpar", "citenum", "Citet", "Citep", "parencite", "Parencite",
                  "textcite", "Textcite", "autocite", "Autocite", "footcite", "fullcite",
                  "nocite", "smartcite", "supercite", "cites", "includegraphics", "url",
                  "href", "hyperref", "includepdf", "lstinputlisting", "inputminted",
                  "includesvg", "input@path"] {
            d[k] = .reference(.command)
        }
        return d
    }()

    // MARK: - 字符工具

    @inline(__always) static func isLetter(_ c: UInt16) -> Bool {
        return (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
    }

    @inline(__always) static func isSpace(_ c: UInt16) -> Bool {
        return c == 32 || c == 9 || c == 13
    }

    static func isBlank(_ b: UnsafeBufferPointer<UInt16>, _ start: Int, _ end: Int) -> Bool {
        var i = start
        while i < end {
            if !isSpace(b[i]) { return false }
            i += 1
        }
        return true
    }

    // MARK: - 整篇扫描

    /// 计算每行起始位置与每行行首状态。
    public static func scanDocument(_ b: UnsafeBufferPointer<UInt16>, language: SourceLanguage) -> (lineStarts: [Int], states: [LexState]) {
        var starts: [Int] = [0]
        var states: [LexState] = [.normal]
        starts.reserveCapacity(b.count / 30 + 16)
        states.reserveCapacity(b.count / 30 + 16)
        let n = b.count
        var lineStart = 0
        var state: LexState = .normal
        var i = 0
        while i < n {
            if b[i] == 10 {
                if language == .latex {
                    state = lexLine(b, start: lineStart, end: i, state: state, emit: nil)
                }
                lineStart = i + 1
                starts.append(lineStart)
                states.append(state)
            }
            i += 1
        }
        return (starts, states)
    }

    // MARK: - 单行分析

    /// 分析一行 [start, end)（不含换行符），返回下一行的行首状态。
    public static func lexLine(_ b: UnsafeBufferPointer<UInt16>, start: Int, end: Int,
                               state initial: LexState, emit: Emit?) -> LexState {
        var state = initial
        if state.isMath && isBlank(b, start, end) { return .normal }
        var i = start
        var run = -1 // 公式中连续普通字符的起点

        while i < end {
            if case .verbatimEnv(let idx) = state {
                let kind: TokenKind = (idx == commentEnvIdx) ? .comment : .verbatim
                if let p = findEnd(of: verbatimUnits[Int(idx)], in: b, from: i, to: end) {
                    if p > i { emit?(i, p - i, kind) }
                    i = lexBeginEnd(b, at: p, nameEnd: p + 4, isBegin: false, end: end, state: &state, emit: emit)
                    state = .normal
                    continue
                } else {
                    if end > i { emit?(i, end - i, kind) }
                    return state
                }
            }

            let c = b[i]
            switch c {
            case 37: // %
                if run >= 0 { if i > run { emit?(run, i - run, .math) }; run = -1 }
                emit?(i, end - i, .comment)
                return state
            case 92: // backslash
                if run >= 0 { if i > run { emit?(run, i - run, .math) }; run = -1 }
                i = lexBackslash(b, at: i, end: end, state: &state, emit: emit)
            case 36: // $
                if run >= 0 { if i > run { emit?(run, i - run, .math) }; run = -1 }
                let dbl = i + 1 < end && b[i + 1] == 36
                switch state {
                case .normal:
                    if dbl { emit?(i, 2, .mathDelimiter); state = .displayDollar; i += 2 }
                    else { emit?(i, 1, .mathDelimiter); state = .inlineDollar; i += 1 }
                case .inlineDollar:
                    emit?(i, 1, .mathDelimiter); state = .normal; i += 1
                case .displayDollar:
                    if dbl { emit?(i, 2, .mathDelimiter); state = .normal; i += 2 }
                    else { emit?(i, 1, .mathDelimiter); i += 1 }
                default:
                    emit?(i, 1, .special); i += 1
                }
            case 123, 125, 91, 93: // { } [ ]
                if run >= 0 { if i > run { emit?(run, i - run, .math) }; run = -1 }
                emit?(i, 1, .brace); i += 1
            case 38, 126, 94, 95, 35: // & ~ ^ _ #
                if run >= 0 { if i > run { emit?(run, i - run, .math) }; run = -1 }
                emit?(i, 1, .special); i += 1
            default:
                if run < 0 && state.isMath { run = i }
                i += 1
            }
        }
        if run >= 0 && end > run { emit?(run, end - run, .math) }
        return state
    }

    static func lexBackslash(_ b: UnsafeBufferPointer<UInt16>, at i: Int, end: Int,
                             state: inout LexState, emit: Emit?) -> Int {
        let cmdKind: TokenKind = state.isMath ? .mathCommand : .command
        guard i + 1 < end else { emit?(i, 1, cmdKind); return i + 1 }
        let n = b[i + 1]
        if !(isLetter(n) || n == 64) {
            switch n {
            case 40: // \(
                if state == .normal { emit?(i, 2, .mathDelimiter); state = .inlineParen } else { emit?(i, 2, cmdKind) }
            case 41: // \)
                if state == .inlineParen { emit?(i, 2, .mathDelimiter); state = .normal } else { emit?(i, 2, cmdKind) }
            case 91: // \[
                if state == .normal { emit?(i, 2, .mathDelimiter); state = .displayBracket } else { emit?(i, 2, cmdKind) }
            case 93: // \]
                if state == .displayBracket { emit?(i, 2, .mathDelimiter); state = .normal } else { emit?(i, 2, cmdKind) }
            default:
                emit?(i, 2, cmdKind)
            }
            return i + 2
        }
        var j = i + 1
        while j < end && (isLetter(b[j]) || b[j] == 64) { j += 1 }
        let name = String(decoding: UnsafeBufferPointer(rebasing: b[(i + 1)..<j]), as: UTF16.self)
        guard let cls = commandClasses[name] else {
            emit?(i, j - i, cmdKind)
            return j
        }
        switch cls {
        case .begin:
            return lexBeginEnd(b, at: i, nameEnd: j, isBegin: true, end: end, state: &state, emit: emit)
        case .end:
            return lexBeginEnd(b, at: i, nameEnd: j, isBegin: false, end: end, state: &state, emit: emit)
        case .verb:
            var k = j
            if k < end && b[k] == 42 { k += 1 } // \verb*
            emit?(i, k - i, cmdKind)
            guard k < end, !isLetter(b[k]), !isSpace(b[k]) else { return k }
            let delim = b[k]
            var q = k + 1
            while q < end && b[q] != delim { q += 1 }
            if q < end {
                emit?(k, q - k + 1, .verbatim)
                return q + 1
            }
            emit?(k, end - k, .verbatim)
            return end
        case .inlineCode(let skipGroups):
            emit?(i, j - i, cmdKind)
            var k = j
            // 可选参数
            while k < end && b[k] == 91 {
                guard let close = matchBracket(b, from: k, end: end, open: 91, close: 93) else { return end }
                emit?(k, 1, .brace); emit?(close, 1, .brace)
                k = close + 1
            }
            var groups = skipGroups
            while groups > 0 && k < end && b[k] == 123 {
                guard let close = matchBracket(b, from: k, end: end, open: 123, close: 125) else { return end }
                emit?(k, 1, .brace)
                if close > k + 1 { emit?(k + 1, close - k - 1, .reference) }
                emit?(close, 1, .brace)
                k = close + 1
                groups -= 1
            }
            guard k < end else { return k }
            if b[k] == 123 {
                if let close = matchBracket(b, from: k, end: end, open: 123, close: 125) {
                    emit?(k, close - k + 1, .verbatim)
                    return close + 1
                }
                emit?(k, end - k, .verbatim)
                return end
            }
            let delim = b[k]
            var q = k + 1
            while q < end && b[q] != delim { q += 1 }
            if q < end { emit?(k, q - k + 1, .verbatim); return q + 1 }
            emit?(k, end - k, .verbatim)
            return end
        case .section:
            var k = j
            if k < end && b[k] == 42 { k += 1 }
            emit?(i, k - i, .section)
            return lexArgument(b, from: k, end: end, kind: .sectionTitle, emit: emit)
        case .reference(let cmdTok):
            var k = j
            if k < end && b[k] == 42 { k += 1 }
            emit?(i, k - i, state.isMath ? .mathCommand : cmdTok)
            return lexArgument(b, from: k, end: end, kind: .reference, emit: emit)
        case .keyword:
            emit?(i, j - i, state.isMath ? .mathCommand : .keyword)
            return j
        }
    }

    /// 跳过可选参数 [...]，然后把 {...} 的内容作为 kind 着色。
    static func lexArgument(_ b: UnsafeBufferPointer<UInt16>, from start: Int, end: Int,
                            kind: TokenKind, emit: Emit?) -> Int {
        var k = start
        while k < end && (b[k] == 32 || b[k] == 9) { k += 1 }
        while k < end && b[k] == 91 {
            guard let close = matchBracket(b, from: k, end: end, open: 91, close: 93) else {
                return start
            }
            emit?(k, 1, .brace)
            emit?(close, 1, .brace)
            k = close + 1
            while k < end && (b[k] == 32 || b[k] == 9) { k += 1 }
        }
        guard k < end, b[k] == 123 else { return k }
        if let close = matchBracket(b, from: k, end: end, open: 123, close: 125) {
            emit?(k, 1, .brace)
            if close > k + 1 { emit?(k + 1, close - k - 1, kind) }
            emit?(close, 1, .brace)
            return close + 1
        }
        emit?(k, 1, .brace)
        if end > k + 1 { emit?(k + 1, end - k - 1, kind) }
        return end
    }

    /// 在同一行内寻找匹配的括号（跳过 \{ 这样的转义）。
    static func matchBracket(_ b: UnsafeBufferPointer<UInt16>, from start: Int, end: Int,
                             open: UInt16, close: UInt16) -> Int? {
        var depth = 0
        var k = start
        while k < end {
            let c = b[k]
            if c == 92 { k += 2; continue }
            if c == open { depth += 1 }
            else if c == close {
                depth -= 1
                if depth == 0 { return k }
            }
            k += 1
        }
        return nil
    }

    static func lexBeginEnd(_ b: UnsafeBufferPointer<UInt16>, at i: Int, nameEnd j: Int, isBegin: Bool,
                            end: Int, state: inout LexState, emit: Emit?) -> Int {
        emit?(i, j - i, .keyword)
        var k = j
        while k < end && (b[k] == 32 || b[k] == 9) { k += 1 }
        guard k < end, b[k] == 123 else { return j }
        var m = k + 1
        while m < end && b[m] != 125 && b[m] != 123 && b[m] != 92 { m += 1 }
        emit?(k, 1, .brace)
        guard m < end, b[m] == 125 else { return k + 1 }
        if m > k + 1 { emit?(k + 1, m - k - 1, .environment) }
        emit?(m, 1, .brace)
        let name = String(decoding: UnsafeBufferPointer(rebasing: b[(k + 1)..<m]), as: UTF16.self)
        if isBegin {
            if state == .normal {
                if let idx = mathEnvIndex[name] { state = .mathEnv(idx) }
                else if let idx = verbatimEnvIndex[name] { state = .verbatimEnv(idx) }
            }
        } else {
            if case .mathEnv(let idx) = state, mathEnvironments[Int(idx)] == name { state = .normal }
            else if case .verbatimEnv(let idx) = state, verbatimEnvironments[Int(idx)] == name { state = .normal }
        }
        return m + 1
    }

    /// 寻找 \end{name}，返回反斜杠位置。
    static func findEnd(of name: [UInt16], in b: UnsafeBufferPointer<UInt16>, from: Int, to end: Int) -> Int? {
        let total = 5 + name.count + 1
        var p = from
        while p + total <= end {
            if b[p] == 92 && b[p + 1] == 101 && b[p + 2] == 110 && b[p + 3] == 100 && b[p + 4] == 123 {
                var ok = true
                var q = 0
                while q < name.count {
                    if b[p + 5 + q] != name[q] { ok = false; break }
                    q += 1
                }
                if ok && b[p + 5 + name.count] == 125 { return p }
            }
            p += 1
        }
        return nil
    }

    // MARK: - BibTeX

    public static func lexBibLine(_ b: UnsafeBufferPointer<UInt16>, start: Int, end: Int, emit: Emit?) {
        var i = start
        while i < end && (b[i] == 32 || b[i] == 9) { i += 1 }
        if i < end && b[i] == 37 { emit?(i, end - i, .comment); return }
        if i < end && b[i] == 64 { // @
            var j = i + 1
            while j < end && isLetter(b[j]) { j += 1 }
            emit?(i, j - i, .bibEntryType)
            var k = j
            while k < end && b[k] == 32 { k += 1 }
            if k < end && (b[k] == 123 || b[k] == 40) {
                emit?(k, 1, .brace)
                var m = k + 1
                while m < end && b[m] != 44 && b[m] != 125 && b[m] != 32 { m += 1 }
                if m > k + 1 { emit?(k + 1, m - k - 1, .bibKey) }
                i = m
            } else {
                i = j
            }
        } else {
            var j = i
            while j < end && (isLetter(b[j]) || b[j] == 45 || b[j] == 95 || (b[j] >= 48 && b[j] <= 57)) { j += 1 }
            var k = j
            while k < end && (b[k] == 32 || b[k] == 9) { k += 1 }
            if j > i && k < end && b[k] == 61 {
                emit?(i, j - i, .bibField)
                emit?(k, 1, .special)
                i = k + 1
            }
        }
        while i < end {
            let c = b[i]
            if c == 123 || c == 125 || c == 34 {
                emit?(i, 1, .brace); i += 1
            } else if c == 92 {
                var j = i + 1
                if j < end && isLetter(b[j]) {
                    while j < end && isLetter(b[j]) { j += 1 }
                } else {
                    j = min(j + 1, end)
                }
                emit?(i, j - i, .command)
                i = j
            } else if c >= 48 && c <= 57 {
                var j = i
                while j < end && b[j] >= 48 && b[j] <= 57 { j += 1 }
                emit?(i, j - i, .math)
                i = j
            } else {
                i += 1
            }
        }
    }

    // MARK: - 便捷接口（测试 / 非性能关键路径）

    public struct Token: Equatable, Sendable {
        public var start: Int
        public var length: Int
        public var kind: TokenKind
    }

    /// 分析整段文本，返回全部记号（用于测试、字数统计等）。
    public static func tokenize(_ text: String, language: SourceLanguage = .latex) -> [Token] {
        let units = Array(text.utf16)
        var tokens: [Token] = []
        units.withUnsafeBufferPointer { b in
            let (starts, states) = scanDocument(b, language: language)
            for (idx, s) in starts.enumerated() {
                let e = idx + 1 < starts.count ? starts[idx + 1] - 1 : b.count
                if language == .bibtex {
                    lexBibLine(b, start: s, end: e) { tokens.append(Token(start: $0, length: $1, kind: $2)) }
                } else if language == .latex {
                    _ = lexLine(b, start: s, end: e, state: states[idx]) { tokens.append(Token(start: $0, length: $1, kind: $2)) }
                }
            }
        }
        return tokens
    }
}
