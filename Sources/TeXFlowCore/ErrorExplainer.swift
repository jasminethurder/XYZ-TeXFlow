import Foundation

/// 把常见的 LaTeX / BibTeX 报错翻译成中文说明（原文仍保留在界面的次要位置）。
public enum LaTeXErrorExplainer {
    /// - Parameter knownCommands: 已知命令名（不含反斜杠），用于“你是不是想写 …？”的拼写建议
    public static func explain(message: String, detail: String?, knownCommands: [String] = []) -> String? {
        let m = message.trimmingCharacters(in: .whitespaces)

        // MARK: 错误
        if m.hasPrefix("Undefined control sequence") {
            if let cs = offendingCommand(detail) {
                if let pkg = packageForCommand[String(cs.dropFirst())] {
                    return "未定义的命令 \(cs)：需要在导言区加上 \\usepackage{\(pkg)}"
                }
                if let guess = suggestion(for: String(cs.dropFirst()), among: knownCommands) {
                    return "未定义的命令 \(cs)：你是不是想写 \\\(guess)？"
                }
                return "未定义的命令 \(cs)：检查拼写，或是否忘了加载相应的宏包"
            }
            return "未定义的命令：检查拼写，或是否忘了加载相应的宏包"
        }
        if m.hasPrefix("Missing $ inserted") {
            return "缺少 $：^、_、\\alpha 等数学符号只能写在公式里"
        }
        if let name = capture(m, #"File `([^']+)' not found"#) {
            if name.hasSuffix(".sty") || name.hasSuffix(".cls") {
                return "找不到 \(name)：宏包未安装，或名字写错了"
            }
            return "找不到文件 \(name)：检查文件名和路径"
        }
        if let name = capture(m, #"Environment ([^ ]+) undefined"#) {
            return "未定义的环境 \(name)：检查拼写，或是否忘了加载相应的宏包"
        }
        if let g = captures(m, #"\\begin\{([^}]*)\} on input line (\d+) ended by \\end\{([^}]*)\}"#), g.count == 3 {
            return "环境不配对：第 \(g[1]) 行的 \\begin{\(g[0])} 被 \\end{\(g[2])} 结束了"
        }
        if m.contains("Missing \\begin{document}") {
            return "缺少 \\begin{document}，或在导言区写了正文内容"
        }
        if m.contains("Can be used only in preamble") {
            return "这个命令只能写在导言区（\\begin{document} 之前）"
        }
        if m.hasPrefix("Extra }, or forgotten $") {
            return "多了一个 }，或者公式少了一个 $"
        }
        if m.hasPrefix("Missing } inserted") {
            return "缺少 }：花括号没有配对"
        }
        if m.hasPrefix("Missing { inserted") {
            return "缺少 {：花括号没有配对"
        }
        if m.hasPrefix("Extra \\right") || m.contains("Missing \\right. inserted") {
            return "\\left 和 \\right 没有配对"
        }
        if m.hasPrefix("Extra alignment tab has been changed to \\cr") {
            return "表格这一行的 & 比列数多"
        }
        if m.hasPrefix("Misplaced alignment tab character &") {
            return "& 只能用在表格或对齐环境里（正文中请写 \\&）"
        }
        if m.hasPrefix("Paragraph ended before") {
            return "命令的参数里出现了空行，通常是少了 }"
        }
        if m.hasPrefix("File ended while scanning use of") || m.hasPrefix("Runaway argument") {
            return "命令的参数直到文件末尾都没有结束，通常是少了 }"
        }
        if m.contains("There's no line here to end") {
            return "这里没有可以结束的行：\\\\ 不能用在段落开头或空行之后"
        }
        if m.contains("Something's wrong--perhaps a missing \\item") {
            return "列表环境里缺少 \\item"
        }
        if m.contains("Lonely \\item") {
            return "\\item 只能用在 itemize、enumerate 等列表环境中"
        }
        if m.hasPrefix("Double superscript") {
            return "连续两个上标，请用 {} 分组，例如 x^{a^b}"
        }
        if m.hasPrefix("Double subscript") {
            return "连续两个下标，请用 {} 分组，例如 x_{a_b}"
        }
        if m.hasPrefix("Illegal unit of measure") {
            return "长度单位不合法（可能漏写了 pt、cm、em 等单位）"
        }
        if m.hasPrefix("Display math should end with $$") {
            return "行间公式没有正确结束"
        }
        if let pkg = capture(m, #"Option clash for package ([^ .]+)"#) {
            return "宏包 \(pkg) 被用不同的选项加载了两次"
        }
        if m.contains("Unicode character") && m.contains("not set up for use with LaTeX") {
            return "pdfLaTeX 不支持这个字符：含中文的文档请用 XeLaTeX 编译"
        }
        if m.contains("Fontspec error") || m.contains("The font \"") && m.contains("cannot be found") {
            return "找不到字体：检查字体名称是否正确、是否已安装"
        }
        if m.contains("fontspec") && m.contains("requires either XeTeX or LuaTeX") {
            return "fontspec / ctex 等宏包需要用 XeLaTeX 或 LuaLaTeX 编译"
        }
        if m.hasPrefix("No pages of output") {
            return "正文是空的，所以没有生成 PDF：在 \\begin{document} 和 \\end{document} 之间写点内容吧"
        }
        if m.hasPrefix("Emergency stop") {
            return "编译被迫中止，请先修复前面的错误"
        }
        if m.hasPrefix("TeX capacity exceeded") {
            return "超出 TeX 内存限制，通常是命令无限递归造成的"
        }
        if m.hasPrefix("I can't write on file") {
            return "无法写入输出文件：PDF 可能被其他程序占用"
        }

        // MARK: 警告
        if let key = capture(m, #"Citation [`']([^']+)' on page \d+ undefined"#)
            ?? capture(m, #"Citation [`']([^']+)' undefined"#) {
            return "找不到文献 \(key)：检查 .bib 文件里有没有这个条目"
        }
        if let key = capture(m, #"Reference [`']([^']+)' on page \d+ undefined"#) {
            return "找不到标签 \(key)：检查对应的 \\label 是否存在"
        }
        if let key = capture(m, #"Label [`']([^']+)' multiply defined"#) {
            return "标签 \(key) 被定义了不止一次"
        }
        if m.hasPrefix("There were undefined references") {
            return "文档中有未定义的引用"
        }
        if m.hasPrefix("There were multiply-defined labels") {
            return "文档中有重复定义的标签"
        }
        if m.contains("Label(s) may have changed") {
            return "标签可能有变化，需要再编译一次"
        }
        if let shape = capture(m, #"Font shape [`']([^']+)' undefined"#) {
            return "字体样式 \(shape) 不可用，已使用替代字体"
        }
        if m.contains("Float too large for page") {
            return "浮动体（图或表）太大，超出了页面"
        }
        if m.hasPrefix("`h' float specifier changed to `ht'") || m.hasPrefix("`!h' float specifier changed to `!ht'") {
            return "图表放不下当前位置，已改为页面顶部"
        }
        if m.contains("No \\author given") {
            return "没有设置 \\author"
        }

        // MARK: BibTeX / biber
        if let key = capture(m, #"I didn't find a database entry for "([^"]+)""#) {
            return "文献库里没有条目 \(key)"
        }
        if let key = capture(m, #"I couldn't open database file ([^ ]+)"#) {
            return "打不开文献库 \(key)：检查 \\bibliography 中的文件名"
        }
        return nil
    }

    /// “Undefined control sequence” 的上下文第一行以出错的命令结尾，例如 “l.30 …中文测试。 \undefinedmacro”
    /// 常用命令所属的宏包：忘了 \usepackage 时直接告诉用户该加什么
    static let packageForCommand: [String: String] = [
        "includegraphics": "graphicx", "graphicspath": "graphicx", "resizebox": "graphicx",
        "rotatebox": "graphicx", "scalebox": "graphicx",
        "toprule": "booktabs", "midrule": "booktabs", "bottomrule": "booktabs", "cmidrule": "booktabs",
        "multirow": "multirow", "makecell": "makecell", "diagbox": "diagbox",
        "mathbb": "amssymb", "mathfrak": "amssymb", "checkmark": "amssymb", "blacksquare": "amssymb",
        "therefore": "amssymb", "because": "amssymb", "leqslant": "amssymb", "geqslant": "amssymb",
        "text": "amsmath", "eqref": "amsmath", "operatorname": "amsmath", "dfrac": "amsmath",
        "tfrac": "amsmath", "binom": "amsmath", "boldsymbol": "amsmath", "DeclareMathOperator": "amsmath",
        "mathscr": "mathrsfs", "bm": "bm",
        "url": "url", "href": "hyperref", "autoref": "hyperref", "hypersetup": "hyperref",
        "textcolor": "xcolor", "colorbox": "xcolor", "definecolor": "xcolor", "color": "xcolor",
        "SI": "siunitx", "si": "siunitx", "num": "siunitx", "qty": "siunitx", "unit": "siunitx", "ang": "siunitx",
        "cref": "cleveref", "Cref": "cleveref",
        "citep": "natbib", "citet": "natbib", "citeauthor": "natbib",
        "lipsum": "lipsum", "zhlipsum": "zhlipsum",
        "subfloat": "subfig", "captionof": "caption",
        "lstinline": "listings", "lstset": "listings", "lstinputlisting": "listings",
        "tikz": "tikz", "ce": "mhchem", "FloatBarrier": "placeins",
        "hl": "soul", "sout": "ulem", "uline": "ulem",
        "setmainfont": "fontspec", "newfontfamily": "fontspec",
        "fancyhf": "fancyhdr", "fancyhead": "fancyhdr", "fancyfoot": "fancyhdr",
        "titleformat": "titlesec", "setlist": "enumitem",
    ]

    /// 在已知命令里找拼写最接近的一个（编辑距离很小才算）
    static func suggestion(for name: String, among known: [String]) -> String? {
        // 命令本身就在清单里：多半是没加载宏包，而不是拼错了
        guard name.count >= 3, !known.isEmpty, !known.contains(name) else { return nil }
        let limit = name.count <= 7 ? 1 : 2
        let a = Array(name.lowercased())
        var best: (name: String, distance: Int)?
        for candidate in Set(known) where candidate != name {
            guard abs(candidate.count - name.count) <= limit else { continue }
            let d = editDistance(a, Array(candidate.lowercased()), limit: limit)
            guard d <= limit else { continue }
            if best == nil || d < best!.distance || (d == best!.distance && candidate < best!.name) {
                best = (candidate, d)
            }
        }
        return best?.name
    }

    /// 带相邻交换的编辑距离（超过 limit 时提前返回）
    static func editDistance(_ a: [Character], _ b: [Character], limit: Int) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prevPrev = [Int](repeating: 0, count: b.count + 1)
        var prev = Array(0...b.count)
        var cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            var rowMin = cur[0]
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                var v = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    v = min(v, prevPrev[j - 2] + 1)
                }
                cur[j] = v
                rowMin = min(rowMin, v)
            }
            if rowMin > limit { return rowMin }
            prevPrev = prev
            prev = cur
        }
        return prev[b.count]
    }

    static func offendingCommand(_ detail: String?) -> String? {
        guard let d = detail else { return nil }
        let first = d.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? d
        guard let r = first.range(of: #"\\([A-Za-z@]+|.)\s*$"#, options: .regularExpression) else { return nil }
        return first[r].trimmingCharacters(in: .whitespaces)
    }

    private static func capture(_ s: String, _ pattern: String) -> String? {
        captures(s, pattern)?.first
    }

    private static func captures(_ s: String, _ pattern: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 else { return nil }
        return (1..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? "" : ns.substring(with: r)
        }
    }
}
