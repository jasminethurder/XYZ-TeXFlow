import Foundation

public enum OutlineKind: String, Sendable, Hashable {
    case part, chapter, section, subsection, subsubsection, paragraph, subparagraph, frame, figure, table

    public var level: Int {
        switch self {
        case .part: return 0
        case .chapter: return 1
        case .section: return 2
        case .subsection: return 3
        case .subsubsection: return 4
        case .paragraph: return 5
        case .subparagraph: return 6
        case .frame: return 3
        case .figure, .table: return 7
        }
    }

    public var isFloat: Bool { self == .figure || self == .table }
}

public struct OutlineEntry: Hashable, Sendable {
    public var kind: OutlineKind
    public var title: String
    public var line: Int
    public var starred: Bool

    public init(kind: OutlineKind, title: String, line: Int, starred: Bool = false) {
        self.kind = kind; self.title = title; self.line = line; self.starred = starred
    }
}

public struct LabelDef: Hashable, Sendable {
    public var name: String
    public var line: Int
    public var environment: String?
    public var context: String
}

public struct IncludeRef: Hashable, Sendable {
    public var command: String
    public var path: String
    public var line: Int
}

public struct CommandDef: Hashable, Sendable {
    public var name: String
    public var argCount: Int
    public var hasOptional: Bool
    public var isMathOperator: Bool
    public var line: Int
}

public struct FileIndex: Sendable {
    public var outline: [OutlineEntry] = []
    public var labels: [LabelDef] = []
    public var includes: [IncludeRef] = []
    public var bibResources: [String] = []
    public var commands: [CommandDef] = []
    public var environments: [String] = []
    public var hasDocumentClass = false

    public init() {}
}

public enum DocumentIndexer {
    static let sectionKinds: [String: OutlineKind] = [
        "part": .part, "chapter": .chapter, "section": .section, "subsection": .subsection,
        "subsubsection": .subsubsection, "paragraph": .paragraph, "subparagraph": .subparagraph,
        "addchap": .chapter, "addsec": .section,
    ]

    public static func index(_ text: String) -> FileIndex {
        var result = FileIndex()
        let rawLines = text.components(separatedBy: "\n")
        let lines: [[UInt16]] = rawLines.map { stripComment(Array($0.utf16)) }
        var envStack: [String] = []
        var floatInfo: (kind: OutlineKind, line: Int, captioned: Bool)?
        var frameIndexInOutline: Int?  // 当前 frame 在 outline 里的下标（用于 \frametitle）
        var lastNonEmptyLine = ""
        var inVerbatim: String?

        for (li, u) in lines.enumerated() {
            let lineNo = li + 1
            if u.isEmpty { continue }
            // verbatim 环境内不解析
            if let v = inVerbatim {
                let s = String(decoding: u, as: UTF16.self)
                if s.contains("\\end{\(v)}") { inVerbatim = nil }
                continue
            }
            var i = 0
            while i < u.count {
                guard u[i] == 92, i + 1 < u.count, isLetter(u[i + 1]) else { i += 1; continue }
                var j = i + 1
                while j < u.count && (isLetter(u[j]) || u[j] == 64) { j += 1 }
                let name = String(decoding: u[(i + 1)..<j], as: UTF16.self)
                var k = j
                var starred = false
                if k < u.count && u[k] == 42 { starred = true; k += 1 }

                if let kind = sectionKinds[name] {
                    _ = readOptional(u, &k)
                    if let title = readGroupMultiline(lines, line: li, &k) {
                        result.outline.append(OutlineEntry(kind: kind, title: cleanTitle(title), line: lineNo, starred: starred))
                    }
                    // 继续扫描标题内部（标题里可能有 \label）
                    i = j
                    continue
                }

                switch name {
                case "documentclass":
                    result.hasDocumentClass = true
                case "label":
                    if let lbl = readGroup(u, &k) {
                        let lineStr = String(decoding: u, as: UTF16.self)
                        var ctx = lineStr.replacingOccurrences(of: "\\label{\(lbl)}", with: "").trimmingCharacters(in: .whitespaces)
                        if ctx.isEmpty { ctx = lastNonEmptyLine }
                        let env = envStack.last(where: { $0 != "document" && $0 != "center" })
                        result.labels.append(LabelDef(name: lbl.trimmingCharacters(in: .whitespaces), line: lineNo,
                                                      environment: env, context: String(ctx.prefix(90))))
                    }
                case "begin":
                    if let env = readGroup(u, &k) {
                        envStack.append(env)
                        if LaTeXLexer.verbatimEnvIndex[env] != nil { inVerbatim = env }
                        if env == "figure" || env == "figure*" || env == "wrapfigure" {
                            floatInfo = (.figure, lineNo, false)
                        } else if env == "table" || env == "table*" || env == "longtable" {
                            floatInfo = (.table, lineNo, false)
                        } else if env == "frame" {
                            var kk = k
                            while kk < u.count && u[kk] == 91 { _ = readOptional(u, &kk) }
                            skipSpaces(u, &kk)
                            var title = "（未命名幻灯片）"
                            if kk < u.count && u[kk] == 123, let t = readGroup(u, &kk) { title = cleanTitle(t); k = kk }
                            result.outline.append(OutlineEntry(kind: .frame, title: title, line: lineNo))
                            frameIndexInOutline = result.outline.count - 1
                        }
                    }
                case "end":
                    if let env = readGroup(u, &k) {
                        if let idx = envStack.lastIndex(of: env) { envStack.removeSubrange(idx...) }
                        if env.hasPrefix("figure") || env.hasPrefix("table") || env == "wrapfigure" || env == "longtable" {
                            floatInfo = nil
                        }
                        if env == "frame" { frameIndexInOutline = nil }
                    }
                case "caption":
                    _ = readOptional(u, &k)
                    if let cap = readGroupMultiline(lines, line: li, &k), let f = floatInfo, !f.captioned {
                        result.outline.append(OutlineEntry(kind: f.kind, title: cleanTitle(cap), line: f.line))
                        floatInfo?.captioned = true
                    }
                    k = j // 图注里常有 \label，继续扫描
                case "frametitle":
                    if let t = readGroup(u, &k), let idx = frameIndexInOutline {
                        result.outline[idx].title = cleanTitle(t)
                    }
                case "input", "include", "subfile", "InputIfFileExists", "includeonly":
                    skipSpaces(u, &k)
                    if k < u.count && u[k] == 123 {
                        if let p = readGroup(u, &k) {
                            if name == "includeonly" { break }
                            result.includes.append(IncludeRef(command: name, path: p.trimmingCharacters(in: .whitespaces), line: lineNo))
                        }
                    } else if name == "input" {
                        // \input file
                        let s = k
                        while k < u.count && !isSpaceUnit(u[k]) && u[k] != 92 && u[k] != 125 { k += 1 }
                        if k > s {
                            result.includes.append(IncludeRef(command: name, path: String(decoding: u[s..<k], as: UTF16.self), line: lineNo))
                        }
                    }
                case "import", "subimport", "inputfrom", "subinputfrom", "includefrom", "subincludefrom":
                    if let dir = readGroup(u, &k), let file = readGroup(u, &k) {
                        var d = dir.trimmingCharacters(in: .whitespaces)
                        if !d.isEmpty && !d.hasSuffix("/") { d += "/" }
                        result.includes.append(IncludeRef(command: name, path: d + file.trimmingCharacters(in: .whitespaces), line: lineNo))
                    }
                case "bibliography":
                    if let list = readGroup(u, &k) {
                        for item in list.split(separator: ",") {
                            let t = item.trimmingCharacters(in: .whitespaces)
                            if !t.isEmpty { result.bibResources.append(t.hasSuffix(".bib") ? t : t + ".bib") }
                        }
                    }
                case "addbibresource", "addglobalbib":
                    _ = readOptional(u, &k)
                    if let r = readGroup(u, &k) { result.bibResources.append(r.trimmingCharacters(in: .whitespaces)) }
                case "newcommand", "renewcommand", "providecommand", "DeclareRobustCommand":
                    skipSpaces(u, &k)
                    var cmdName: String?
                    if k < u.count && u[k] == 123 {
                        if let g = readGroup(u, &k) { cmdName = g.trimmingCharacters(in: .whitespaces) }
                    } else if k < u.count && u[k] == 92 {
                        let s = k
                        k += 1
                        while k < u.count && (isLetter(u[k]) || u[k] == 64) { k += 1 }
                        cmdName = String(decoding: u[s..<k], as: UTF16.self)
                    }
                    var argc = 0
                    var hasOpt = false
                    if let n = readOptional(u, &k), let v = Int(n.trimmingCharacters(in: .whitespaces)) { argc = v }
                    if readOptional(u, &k) != nil { hasOpt = true }
                    if var cn = cmdName, cn.hasPrefix("\\") {
                        cn.removeFirst()
                        if !cn.isEmpty {
                            result.commands.append(CommandDef(name: cn, argCount: hasOpt ? max(argc - 1, 0) : argc, hasOptional: hasOpt, isMathOperator: false, line: lineNo))
                        }
                    }
                case "DeclareMathOperator":
                    if var cn = readGroup(u, &k)?.trimmingCharacters(in: .whitespaces), cn.hasPrefix("\\") {
                        cn.removeFirst()
                        result.commands.append(CommandDef(name: cn, argCount: 0, hasOptional: false, isMathOperator: true, line: lineNo))
                    }
                case "NewDocumentCommand", "RenewDocumentCommand", "DeclareDocumentCommand", "ProvideDocumentCommand":
                    if var cn = readGroup(u, &k)?.trimmingCharacters(in: .whitespaces), cn.hasPrefix("\\") {
                        cn.removeFirst()
                        let spec = readGroup(u, &k) ?? ""
                        let m = spec.filter { $0 == "m" }.count
                        let o = spec.contains("o") || spec.contains("O")
                        result.commands.append(CommandDef(name: cn, argCount: m, hasOptional: o, isMathOperator: false, line: lineNo))
                    }
                case "def", "gdef", "edef", "xdef":
                    if k < u.count && u[k] == 92 {
                        let s = k + 1
                        k += 1
                        while k < u.count && (isLetter(u[k]) || u[k] == 64) { k += 1 }
                        let cn = String(decoding: u[s..<k], as: UTF16.self)
                        var argc = 0
                        while k < u.count && u[k] != 123 {
                            if u[k] == 35 { argc += 1 }
                            k += 1
                        }
                        if !cn.isEmpty && !cn.contains("@") {
                            result.commands.append(CommandDef(name: cn, argCount: argc, hasOptional: false, isMathOperator: false, line: lineNo))
                        }
                    }
                case "newenvironment", "renewenvironment", "NewDocumentEnvironment", "newtheorem", "declaretheorem", "newtcolorbox", "newmdenv":
                    _ = readOptional(u, &k)
                    if let env = readGroup(u, &k)?.trimmingCharacters(in: .whitespaces), !env.isEmpty {
                        result.environments.append(env)
                    }
                default:
                    break
                }
                i = max(k, j)
            }
            let trimmed = String(decoding: u, as: UTF16.self).trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { lastNonEmptyLine = String(trimmed.prefix(90)) }
        }
        return result
    }

    // MARK: - 小工具

    @inline(__always) static func isLetter(_ c: UInt16) -> Bool {
        return (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
    }

    @inline(__always) static func isSpaceUnit(_ c: UInt16) -> Bool { c == 32 || c == 9 || c == 13 }

    /// 去掉未转义的 % 之后的内容
    public static func stripComment(_ u: [UInt16]) -> [UInt16] {
        var i = 0
        while i < u.count {
            if u[i] == 92 { i += 2; continue }
            if u[i] == 37 { return Array(u[0..<i]) }
            i += 1
        }
        if let last = u.last, last == 13 { return Array(u.dropLast()) }
        return u
    }

    static func skipSpaces(_ u: [UInt16], _ i: inout Int) {
        while i < u.count && isSpaceUnit(u[i]) { i += 1 }
    }

    static func readOptional(_ u: [UInt16], _ i: inout Int) -> String? {
        var k = i
        skipSpaces(u, &k)
        guard k < u.count, u[k] == 91 else { return nil }
        var depth = 0
        let s = k
        while k < u.count {
            if u[k] == 92 { k += 2; continue }
            if u[k] == 91 || u[k] == 123 { depth += 1 }
            else if u[k] == 93 || u[k] == 125 {
                depth -= 1
                if depth == 0 { break }
            }
            k += 1
        }
        guard k < u.count else { return nil }
        i = k + 1
        return String(decoding: u[(s + 1)..<k], as: UTF16.self)
    }

    static func readGroup(_ u: [UInt16], _ i: inout Int) -> String? {
        var k = i
        skipSpaces(u, &k)
        guard k < u.count, u[k] == 123 else { return nil }
        var depth = 0
        let s = k
        while k < u.count {
            if u[k] == 92 { k += 2; continue }
            if u[k] == 123 { depth += 1 }
            else if u[k] == 125 {
                depth -= 1
                if depth == 0 { break }
            }
            k += 1
        }
        guard k < u.count else { return nil }
        i = k + 1
        return String(decoding: u[(s + 1)..<k], as: UTF16.self)
    }

    /// 允许参数跨行（最多再看 4 行）
    static func readGroupMultiline(_ lines: [[UInt16]], line li: Int, _ i: inout Int) -> String? {
        let u = lines[li]
        if let g = readGroup(u, &i) { return g }
        var k = i
        skipSpaces(u, &k)
        guard k < u.count, u[k] == 123 else { return nil }
        var joined = Array(u[k...])
        var extra = 1
        while extra <= 4 && li + extra < lines.count {
            joined.append(32)
            joined.append(contentsOf: lines[li + extra])
            var p = 0
            if let g = readGroup(joined, &p) {
                i = u.count
                return g
            }
            extra += 1
        }
        i = u.count
        return String(decoding: joined.dropFirst(), as: UTF16.self)
    }

    /// 把标题里的命令去掉，只保留可读文字。
    public static func cleanTitle(_ s: String) -> String {
        var t = s
        for cmd in ["label", "footnote", "cite", "ref", "index", "thanks"] {
            while let r = t.range(of: "\\\(cmd){") {
                var depth = 0
                var idx = t.index(before: r.upperBound)
                var endIdx: String.Index?
                while idx < t.endIndex {
                    if t[idx] == "{" { depth += 1 }
                    else if t[idx] == "}" { depth -= 1; if depth == 0 { endIdx = idx; break } }
                    idx = t.index(after: idx)
                }
                if let e = endIdx { t.removeSubrange(r.lowerBound...e) } else { break }
            }
        }
        t = t.replacingOccurrences(of: "\\\\", with: " ")
        t = t.replacingOccurrences(of: "~", with: " ")
        var out = ""
        var it = Array(t)
        var i = 0
        while i < it.count {
            let c = it[i]
            if c == "\\" {
                var j = i + 1
                if j < it.count && it[j].isLetter {
                    while j < it.count && it[j].isLetter { j += 1 }
                    let name = String(it[(i + 1)..<j])
                    if name == "LaTeX" { out += "LaTeX" } else if name == "TeX" { out += "TeX" }
                    i = j
                    continue
                } else if j < it.count {
                    out.append(it[j])
                    i = j + 1
                    continue
                }
            }
            if c != "{" && c != "}" { out.append(c) }
            i += 1
        }
        it = []
        return out.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
    }
}

// MARK: - 模糊匹配

public enum FuzzyMatcher {
    /// 返回得分（越高越好）；不匹配返回 nil。
    public static func score(_ candidate: String, query: String) -> Int? {
        if query.isEmpty { return 1 }
        let c = Array(candidate.utf16)
        let q = Array(query.utf16)
        if q.count > c.count { return nil }
        // 前缀（区分大小写）
        if c.starts(with: q) { return 100_000 - c.count }
        let cl = c.map(lower)
        let ql = q.map(lower)
        if cl.starts(with: ql) { return 90_000 - c.count }
        // 包含
        if let pos = indexOf(ql, in: cl) {
            let boundaryBonus = (pos > 0 && !isAlnum(c[pos - 1])) ? 2000 : 0
            return 50_000 - pos * 50 - c.count + boundaryBonus
        }
        // 子序列
        var qi = 0
        var gaps = 0
        var last = -1
        var bonus = 0
        for (ci, ch) in cl.enumerated() where qi < ql.count {
            if ch == ql[qi] {
                if last >= 0 { gaps += ci - last - 1 }
                if ci == 0 || !isAlnum(c[ci - 1]) || (isUpper(c[ci]) && ci > 0 && !isUpper(c[ci - 1])) { bonus += 30 }
                last = ci
                qi += 1
            }
        }
        guard qi == ql.count else { return nil }
        return 10_000 - gaps * 10 + bonus - c.count
    }

    @inline(__always) static func lower(_ u: UInt16) -> UInt16 { (u >= 65 && u <= 90) ? u + 32 : u }
    @inline(__always) static func isUpper(_ u: UInt16) -> Bool { u >= 65 && u <= 90 }
    @inline(__always) static func isAlnum(_ u: UInt16) -> Bool { (u >= 48 && u <= 57) || (u >= 65 && u <= 90) || (u >= 97 && u <= 122) }

    static func indexOf(_ needle: [UInt16], in hay: [UInt16]) -> Int? {
        guard !needle.isEmpty, needle.count <= hay.count else { return nil }
        var i = 0
        while i + needle.count <= hay.count {
            if hay[i] == needle[0] {
                var ok = true
                var j = 1
                while j < needle.count { if hay[i + j] != needle[j] { ok = false; break }; j += 1 }
                if ok { return i }
            }
            i += 1
        }
        return nil
    }
}

// MARK: - 字数统计

public struct WordCountResult: Equatable, Sendable {
    public var cjkCharacters = 0
    public var words = 0
    public var inlineMath = 0
    public var displayMath = 0
    public var total: Int { cjkCharacters + words }
    public init() {}
}

public enum WordCounter {
    /// 统计正文字数（中日韩字符按字计，西文按词计）；跳过命令、公式、注释。
    public static func count(_ text: String) -> WordCountResult {
        var result = WordCountResult()
        let units = Array(text.utf16)
        // 只统计 \begin{document} ... \end{document} 之间（如果有）
        var startOffset = 0
        var endOffset = units.count
        if let r = text.range(of: "\\begin{document}") {
            startOffset = text.utf16.distance(from: text.startIndex, to: r.upperBound)
        }
        if let r = text.range(of: "\\end{document}", options: .backwards) {
            endOffset = text.utf16.distance(from: text.startIndex, to: r.lowerBound)
        }
        var dollarInline = 0, dollarDisplay = 0, parenInline = 0, bracketDisplay = 0
        guard startOffset < endOffset else { return result }

        units.withUnsafeBufferPointer { b in
            let (starts, states) = LaTeXLexer.scanDocument(b, language: .latex)
            var inWord = false
            func countRange(_ s: Int, _ e: Int) {
                var i = max(s, startOffset)
                let end = min(e, endOffset)
                while i < end {
                    let u = b[i]
                    if (u >= 0x4E00 && u <= 0x9FFF) || (u >= 0x3400 && u <= 0x4DBF) || (u >= 0xF900 && u <= 0xFAFF) || (u >= 0x3040 && u <= 0x30FF) || (u >= 0xAC00 && u <= 0xD7AF) {
                        result.cjkCharacters += 1
                        inWord = false
                    } else if (u >= 48 && u <= 57) || (u >= 65 && u <= 90) || (u >= 97 && u <= 122) || u == 39 || (u >= 0xC0 && u <= 0x24F) {
                        if !inWord { result.words += 1; inWord = true }
                    } else {
                        inWord = false
                    }
                    i += 1
                }
            }
            for (idx, s) in starts.enumerated() {
                let e = idx + 1 < starts.count ? starts[idx + 1] - 1 : b.count
                if e <= startOffset || s >= endOffset { continue }
                var cursor = s
                inWord = false
                _ = LaTeXLexer.lexLine(b, start: s, end: e, state: states[idx]) { ts, tl, kind in
                    if ts > cursor { countRange(cursor, ts) }
                    inWord = false
                    if kind == .sectionTitle { countRange(ts, ts + tl) }
                    if kind == .mathDelimiter && ts >= startOffset && ts < endOffset {
                        let u0 = b[ts]
                        if u0 == 36 {
                            if tl == 2 { dollarDisplay += 1 } else { dollarInline += 1 }
                        } else if tl == 2 {
                            if b[ts + 1] == 91 { bracketDisplay += 1 } else if b[ts + 1] == 40 { parenInline += 1 }
                        }
                    }
                    cursor = ts + tl
                }
                if e > cursor { countRange(cursor, e) }
            }
        }
        // $ 与 $$ 的开、闭定界符相同，各算一半
        result.inlineMath = dollarInline / 2 + parenInline
        result.displayMath = dollarDisplay / 2 + bracketDisplay
        return result
    }
}
