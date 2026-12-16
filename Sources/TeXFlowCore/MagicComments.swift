import Foundation

public enum TeXEngine: String, CaseIterable, Codable, Sendable {
    case pdflatex, xelatex, lualatex

    public var displayName: String {
        switch self {
        case .pdflatex: return "pdfLaTeX"
        case .xelatex: return "XeLaTeX"
        case .lualatex: return "LuaLaTeX"
        }
    }

    /// latexmk 对应的参数
    public var latexmkFlag: String {
        switch self {
        case .pdflatex: return "-pdf"
        case .xelatex: return "-xelatex"
        case .lualatex: return "-lualatex"
        }
    }

    /// 从魔法注释的取值解析，如 "xelatex"、"XeLaTeX"、"latexmk -xelatex"
    public init?(magicValue: String) {
        let v = magicValue.lowercased()
        if v.contains("xelatex") || v.contains("xetex") { self = .xelatex }
        else if v.contains("lualatex") || v.contains("luatex") { self = .lualatex }
        else if v.contains("pdflatex") || v.contains("pdftex") || v == "latex" { self = .pdflatex }
        else { return nil }
    }
}

/// `% !TEX program = xelatex`、`% !TEX root = main.tex` 之类的魔法注释。
public struct MagicComments: Equatable, Sendable {
    public var program: String?
    public var root: String?
    public var bibProgram: String?

    public init(program: String? = nil, root: String? = nil, bibProgram: String? = nil) {
        self.program = program
        self.root = root
        self.bibProgram = bibProgram
    }

    public var engine: TeXEngine? { program.flatMap(TeXEngine.init(magicValue:)) }

    /// 只检查文件开头的注释行。
    public static func parse(_ text: String) -> MagicComments {
        var result = MagicComments()
        var count = 0
        text.enumerateLines { line, stop in
            count += 1
            if count > 60 { stop = true; return }
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("%") else {
                // 遇到正文就停止（允许空行）
                if !t.isEmpty && t.hasPrefix("\\documentclass") { stop = true }
                return
            }
            var body = t.drop { $0 == "%" }.trimmingCharacters(in: .whitespaces)
            guard body.hasPrefix("!") else { return }
            body = body.dropFirst().trimmingCharacters(in: .whitespaces)
            let lower = body.lowercased()
            guard lower.hasPrefix("tex") || lower.hasPrefix("bib") else { return }
            guard let eq = body.firstIndex(of: "=") else { return }
            let key = body[body.startIndex..<eq].lowercased().replacingOccurrences(of: " ", with: "")
            let value = body[body.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty else { return }
            if key.hasPrefix("tex") {
                let k = key.dropFirst(3)
                if k == "program" || k == "ts-program" || k == "tsprogram" { result.program = value }
                else if k == "root" { result.root = value }
            } else if key.hasPrefix("bib") {
                if key.dropFirst(3) == "program" { result.bibProgram = value }
            }
        }
        return result
    }
}

public enum EngineDetector {
    static let xelatexPackages: Set<String> = [
        "fontspec", "xecjk", "ctex", "unicode-math", "polyglossia", "xltxtra", "xunicode",
        "xeCJK", "zhspacing", "xepersian", "bidi", "ctexcap",
    ]
    static let lualatexPackages: Set<String> = [
        "luatexja", "luatexja-fontspec", "luatexja-preset", "luacode", "lua-ul", "luaotfload",
        "lua-visual-debug", "luamplib", "pyluatex",
    ]
    static let xelatexClasses: Set<String> = ["ctexart", "ctexrep", "ctexbook", "ctexbeamer", "elegantpaper", "elegantbook", "elegantnote"]
    static let lualatexClasses: Set<String> = ["ltjsarticle", "ltjsbook", "ltjsreport", "ltjarticle", "ltjbook"]

    /// 根据导言区推断需要的引擎；返回 nil 表示没有明确线索（用默认引擎）。
    public static func detect(in text: String) -> TeXEngine? {
        let preamble: Substring
        if let r = text.range(of: "\\begin{document}") {
            preamble = text[text.startIndex..<r.lowerBound]
        } else {
            preamble = text.prefix(30_000)
        }
        var usesCJKPackage = false
        for rawLine in preamble.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = stripComment(rawLine)
            if line.isEmpty { continue }
            if let cls = argument(of: "documentclass", in: line) {
                let c = cls.trimmingCharacters(in: .whitespaces)
                if xelatexClasses.contains(c) { return .xelatex }
                if lualatexClasses.contains(c) { return .lualatex }
            }
            for pkgList in arguments(of: "usepackage", in: line) + arguments(of: "RequirePackage", in: line) {
                for p in pkgList.split(separator: ",") {
                    let name = p.trimmingCharacters(in: .whitespacesAndNewlines)
                    if lualatexPackages.contains(name) { return .lualatex }
                    if xelatexPackages.contains(name) || xelatexPackages.contains(name.lowercased()) { return .xelatex }
                    if name == "CJK" || name == "CJKutf8" { usesCJKPackage = true }
                }
            }
        }
        // 正文里有中日韩文字但没有使用 pdfLaTeX 的 CJK 宏包 → XeLaTeX 更合适
        if !usesCJKPackage && containsCJK(text) { return .xelatex }
        return nil
    }

    public static func containsCJK(_ text: String) -> Bool {
        for u in text.utf16 {
            if (u >= 0x4E00 && u <= 0x9FFF) || (u >= 0x3400 && u <= 0x4DBF) || (u >= 0x3040 && u <= 0x30FF) || (u >= 0xAC00 && u <= 0xD7AF) {
                return true
            }
        }
        return false
    }

    static func stripComment(_ line: Substring) -> String {
        var out = ""
        var prevBackslash = false
        for ch in line {
            if ch == "%" && !prevBackslash { break }
            prevBackslash = (ch == "\\") && !prevBackslash
            out.append(ch)
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    static func argument(of command: String, in line: String) -> String? {
        arguments(of: command, in: line).first
    }

    /// 提取 \command[...]{arg} 中所有出现的 arg
    static func arguments(of command: String, in line: String) -> [String] {
        var results: [String] = []
        var searchRange = line.startIndex..<line.endIndex
        let needle = "\\" + command
        while let r = line.range(of: needle, range: searchRange) {
            var idx = r.upperBound
            // 命令名必须完整
            if idx < line.endIndex, line[idx].isLetter { searchRange = idx..<line.endIndex; continue }
            while idx < line.endIndex, line[idx] == " " { idx = line.index(after: idx) }
            if idx < line.endIndex, line[idx] == "[" {
                if let close = line[idx...].firstIndex(of: "]") { idx = line.index(after: close) }
            }
            while idx < line.endIndex, line[idx] == " " { idx = line.index(after: idx) }
            if idx < line.endIndex, line[idx] == "{", let close = line[idx...].firstIndex(of: "}") {
                results.append(String(line[line.index(after: idx)..<close]))
                idx = line.index(after: close)
            }
            searchRange = idx..<line.endIndex
        }
        return results
    }
}
