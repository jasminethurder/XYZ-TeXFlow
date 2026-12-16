import AppKit
import TeXFlowCore

struct CompletionItem {
    enum Kind {
        case command, mathSymbol, environment, label, citation, file, package, documentClass, userCommand, keyword

        var symbol: String {
            switch self {
            case .command: return "chevron.left.forwardslash.chevron.right"
            case .mathSymbol: return "function"
            case .environment: return "curlybraces"
            case .label: return "tag"
            case .citation: return "book.closed"
            case .file: return "doc"
            case .package: return "shippingbox"
            case .documentClass: return "doc.richtext"
            case .userCommand: return "person.crop.square"
            case .keyword: return "textformat"
            }
        }

        var tint: NSColor {
            switch self {
            case .command: return .systemBlue
            case .mathSymbol: return .systemGreen
            case .environment: return .systemOrange
            case .label: return .systemPurple
            case .citation: return .systemPink
            case .file: return .systemTeal
            case .package: return .systemBrown
            case .documentClass: return .systemIndigo
            case .userCommand: return .systemMint
            case .keyword: return .systemGray
            }
        }
    }

    var kind: Kind
    var title: String
    var filterText: String
    var insertText: String   // 片段
    var detail: String
    var symbol: String?
    var priority: Int
    var score: Int = 0
}

struct CompletionContext {
    enum Kind: Equatable {
        case command
        case environment(isEnd: Bool)
        case label
        case citation
        case file(extensions: [String], stripExtension: Bool)
        case package
        case documentClass
        case bibStyle
        case beamerTheme
    }
    var kind: Kind
    /// 需要被替换的部分文字
    var replaceRange: NSRange
    var prefix: String
    /// 对于 \begin{...}：整个 \begin{xxx} 的起点（用于插入完整环境）
    var commandStart: Int = 0
}

enum CompletionEngine {
    static let refCommands: Set<String> = ["ref", "eqref", "pageref", "autoref", "cref", "Cref", "cpageref", "Cpageref",
                                           "vref", "Vref", "nameref", "labelcref", "subref", "hyperref"]
    static let citeCommands: Set<String> = ["cite", "citep", "citet", "citealp", "citealt", "citeauthor", "citeyear",
                                            "citeyearpar", "citenum", "Citet", "Citep", "parencite", "Parencite", "textcite",
                                            "Textcite", "autocite", "Autocite", "footcite", "fullcite", "nocite", "smartcite",
                                            "supercite", "cites", "Cite", "citetitle", "citeurl"]

    static func isLetter(_ c: unichar) -> Bool { (c >= 65 && c <= 90) || (c >= 97 && c <= 122) }

    /// 根据光标位置判断补全上下文
    static func context(in ns: NSString, cursor: Int) -> CompletionContext? {
        guard cursor <= ns.length else { return nil }
        // 光标后面紧跟字母时不弹出（在单词中间编辑）
        if cursor < ns.length, isLetter(ns.character(at: cursor)) { return nil }

        // 1) 命令：\abc|
        var i = cursor
        while i > 0, cursor - i < 64 {
            let ch = ns.character(at: i - 1)
            if isLetter(ch) || ch == 64 { i -= 1 } else { break }
        }
        if i > 0 && ns.character(at: i - 1) == 92 {
            // 统计连续反斜杠的个数，奇数才是命令
            var count = 0
            var k = i - 1
            while k >= 0 && ns.character(at: k) == 92 { count += 1; k -= 1 }
            if count % 2 == 1 {
                let range = NSRange(location: i - 1, length: cursor - i + 1)
                let prefix = ns.substring(with: NSRange(location: i, length: cursor - i))
                return CompletionContext(kind: .command, replaceRange: range, prefix: prefix)
            }
        }

        // 2) 参数：\cmd[..]{abc,de|
        var p = cursor
        var segStart = cursor
        var steps = 0
        while p > 0 && steps < 300 {
            let ch = ns.character(at: p - 1)
            if ch == 123 { break } // {
            if ch == 125 || ch == 10 || ch == 37 { return nil } // } 换行 %
            if ch == 44 && segStart == cursor { segStart = p } // 最后一个逗号之后
            p -= 1
            steps += 1
        }
        guard p > 0, ns.character(at: p - 1) == 123 else { return nil }
        let braceIndex = p - 1
        if segStart == cursor { segStart = p }
        // 去掉开头空白
        while segStart < cursor && (ns.character(at: segStart) == 32) { segStart += 1 }
        // 找命令名（跳过 [...] 可选参数）
        var q = braceIndex
        while q > 0 && ns.character(at: q - 1) == 32 { q -= 1 }
        while q > 0 && ns.character(at: q - 1) == 93 { // ]
            var depth = 0
            var r = q - 1
            while r >= 0 {
                let ch = ns.character(at: r)
                if ch == 93 { depth += 1 } else if ch == 91 { depth -= 1; if depth == 0 { break } }
                r -= 1
            }
            guard r >= 0 else { return nil }
            q = r
            while q > 0 && ns.character(at: q - 1) == 32 { q -= 1 }
        }
        var nameStart = q
        while nameStart > 0 && (isLetter(ns.character(at: nameStart - 1)) || ns.character(at: nameStart - 1) == 42) { nameStart -= 1 }
        guard nameStart > 0, ns.character(at: nameStart - 1) == 92, nameStart < q else { return nil }
        var name = ns.substring(with: NSRange(location: nameStart, length: q - nameStart))
        if name.hasSuffix("*") { name.removeLast() }
        let hasComma = segStart > p
        let range = NSRange(location: segStart, length: cursor - segStart)
        let prefix = ns.substring(with: range)
        let kind: CompletionContext.Kind
        switch name {
        case "begin": kind = .environment(isEnd: false)
        case "end": kind = .environment(isEnd: true)
        case _ where refCommands.contains(name): kind = .label
        case _ where citeCommands.contains(name): kind = .citation
        case "input", "include", "subfile", "includeonly":
            kind = .file(extensions: ["tex"], stripExtension: name != "input")
        case "includegraphics", "includesvg":
            kind = .file(extensions: ["png", "jpg", "jpeg", "pdf", "eps", "svg"], stripExtension: false)
        case "bibliography": kind = .file(extensions: ["bib"], stripExtension: true)
        case "addbibresource": kind = .file(extensions: ["bib"], stripExtension: false)
        case "lstinputlisting", "inputminted": kind = .file(extensions: ["py", "m", "c", "cpp", "java", "js", "r", "txt", "sh", "jl"], stripExtension: false)
        case "usepackage", "RequirePackage": kind = .package
        case "documentclass", "LoadClass": kind = .documentClass
        case "bibliographystyle": kind = .bibStyle
        case "usetheme": kind = .beamerTheme
        default: return nil
        }
        // 只有部分命令允许逗号分隔的多个值
        if hasComma {
            switch kind {
            case .citation, .package, .label: break
            case .file(let exts, _) where exts == ["tex"]: break
            default: return nil
            }
        }
        var ctx = CompletionContext(kind: kind, replaceRange: range, prefix: prefix)
        ctx.commandStart = nameStart - 1
        return ctx
    }

    /// 生成补全条目（已过滤并排序）
    @MainActor
    static func items(for ctx: CompletionContext, workspace: Workspace?, inMath: Bool, text ns: NSString, cursor: Int, currentFile: URL?) -> [CompletionItem] {
        var items: [CompletionItem] = []
        switch ctx.kind {
        case .command:
            var seen = Set<String>()
            for cmd in LaTeXCatalog.commands {
                guard seen.insert(cmd.name).inserted else { continue }
                var pr = cmd.priority
                if inMath { pr += cmd.math ? 30 : -25 } else { pr += cmd.math ? -20 : 0 }
                items.append(CompletionItem(kind: cmd.symbol != nil ? .mathSymbol : .command, title: "\\" + cmd.name,
                                            filterText: cmd.name, insertText: cmd.snippet, detail: cmd.detail,
                                            symbol: cmd.symbol, priority: pr))
            }
            for uc in workspace?.userCommands ?? [] where seen.insert(uc.name).inserted {
                var snippet = "\\" + uc.name
                if uc.hasOptional { snippet += "[$\(uc.argCount + 1)]" }
                for k in 0..<uc.argCount { snippet += "{$\(k + 1)}" }
                if uc.argCount > 0 || uc.hasOptional { snippet += "$0" }
                let args = uc.argCount > 0 ? "，\(uc.argCount) 个参数" : ""
                items.append(CompletionItem(kind: .userCommand, title: "\\" + uc.name, filterText: uc.name,
                                            insertText: snippet, detail: (uc.isMathOperator ? "自定义算子" : "自定义命令") + args,
                                            symbol: nil, priority: 85))
            }
        case .environment(let isEnd):
            var seen = Set<String>()
            if isEnd, let open = innermostOpenEnvironment(in: ns, before: ctx.commandStart) {
                items.append(CompletionItem(kind: .environment, title: open, filterText: open, insertText: open,
                                            detail: "闭合当前环境", symbol: nil, priority: 1000))
                seen.insert(open)
            }
            for env in LaTeXCatalog.environments where seen.insert(env.name).inserted {
                items.append(CompletionItem(kind: .environment, title: env.name, filterText: env.name,
                                            insertText: isEnd ? env.name : env.snippet, detail: env.detail,
                                            symbol: nil, priority: env.priority))
            }
            for name in workspace?.userEnvironments ?? [] where seen.insert(name).inserted {
                let snippet = "\\begin{\(name)}\n\t$0\n\\end{\(name)}"
                items.append(CompletionItem(kind: .environment, title: name, filterText: name,
                                            insertText: isEnd ? name : snippet, detail: "自定义环境", symbol: nil, priority: 80))
            }
        case .label:
            for l in workspace?.labels ?? [] {
                let file = l.fileURL.lastPathComponent
                let env = l.environment.map { envTitle($0) + " · " } ?? ""
                items.append(CompletionItem(kind: .label, title: l.name, filterText: l.name, insertText: l.name,
                                            detail: "\(env)\(l.context)  —  \(file):\(l.line)", symbol: nil,
                                            priority: l.fileURL == currentFile ? 60 : 50))
            }
        case .citation:
            for c in workspace?.citations ?? [] {
                let e = c.entry
                var detail = [e.shortAuthor, e.year].filter { !$0.isEmpty }.joined(separator: " ")
                if !e.title.isEmpty { detail += detail.isEmpty ? e.title : " · " + e.title }
                items.append(CompletionItem(kind: .citation, title: e.key,
                                            filterText: e.key + " " + e.title + " " + e.author,
                                            insertText: e.key, detail: detail, symbol: nil, priority: 50))
            }
        case .file(let exts, let strip):
            guard let ws = workspace else { break }
            let base = (ws.compileTarget() ?? ws.rootURL.appendingPathComponent("x")).deletingLastPathComponent()
            for node in ProjectScanner.flatten(ws.fileTree) where exts.contains(node.url.pathExtension.lowercased()) {
                var rel = ws.relativePath(from: base, to: node.url)
                if strip { rel = (rel as NSString).deletingPathExtension }
                items.append(CompletionItem(kind: .file, title: rel, filterText: rel, insertText: rel,
                                            detail: node.kind == .image ? "图片" : node.url.pathExtension, symbol: nil, priority: 50))
            }
        case .package:
            for (name, d) in LaTeXCatalog.packages {
                items.append(CompletionItem(kind: .package, title: name, filterText: name, insertText: name, detail: d, symbol: nil, priority: 50))
            }
        case .documentClass:
            for (name, d) in LaTeXCatalog.documentClasses {
                items.append(CompletionItem(kind: .documentClass, title: name, filterText: name, insertText: name, detail: d, symbol: nil, priority: 50))
            }
        case .bibStyle:
            for (name, d) in LaTeXCatalog.bibliographyStyles {
                items.append(CompletionItem(kind: .keyword, title: name, filterText: name, insertText: name, detail: d, symbol: nil, priority: 50))
            }
        case .beamerTheme:
            for (name, d) in LaTeXCatalog.beamerThemes {
                items.append(CompletionItem(kind: .keyword, title: name, filterText: name, insertText: name, detail: d, symbol: nil, priority: 50))
            }
        }

        // 过滤与排序
        let q = ctx.prefix
        var result: [CompletionItem] = []
        result.reserveCapacity(items.count)
        for var item in items {
            if q.isEmpty {
                item.score = item.priority * 100
            } else if let s = FuzzyMatcher.score(item.filterText, query: q) {
                item.score = s + item.priority * 20
            } else {
                continue
            }
            result.append(item)
        }
        result.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.title.count < $1.title.count
        }
        // 完全匹配且只有它一个时不必弹出
        if result.count == 1, result[0].filterText == q, ctx.kind != .command { return [] }
        return Array(result.prefix(150))
    }

    static func envTitle(_ env: String) -> String {
        switch env {
        case "equation", "equation*", "align", "align*", "gather", "multline", "eqnarray": return "公式"
        case "figure", "figure*", "subfigure", "wrapfigure": return "图"
        case "table", "table*", "tabular": return "表"
        case "theorem": return "定理"
        case "lemma": return "引理"
        case "definition": return "定义"
        case "proposition": return "命题"
        case "corollary": return "推论"
        case "itemize", "enumerate": return "列表"
        case "algorithm": return "算法"
        default: return env
        }
    }

    /// 找到光标前最内层未闭合的环境名
    static func innermostOpenEnvironment(in ns: NSString, before loc: Int) -> String? {
        let start = max(0, loc - 30_000)
        let text = ns.substring(with: NSRange(location: start, length: max(0, loc - start)))
        var stack: [String] = []
        let pattern = try! NSRegularExpression(pattern: #"\\(begin|end)\s*\{([^}]+)\}"#)
        let tns = text as NSString
        for m in pattern.matches(in: text, range: NSRange(location: 0, length: tns.length)) {
            // 跳过注释行中的匹配
            let lineRange = tns.lineRange(for: NSRange(location: m.range.location, length: 0))
            let before = tns.substring(with: NSRange(location: lineRange.location, length: m.range.location - lineRange.location))
            if before.contains("%") && !before.contains("\\%") { continue }
            let kind = tns.substring(with: m.range(at: 1))
            let name = tns.substring(with: m.range(at: 2))
            if kind == "begin" { stack.append(name) }
            else if let idx = stack.lastIndex(of: name) { stack.removeSubrange(idx...) }
        }
        return stack.last(where: { $0 != "document" }) ?? stack.last
    }
}
