import Foundation

public enum IssueSeverity: Int, Comparable, Sendable, Codable, CaseIterable {
    case error = 0
    case warning = 1
    case badBox = 2
    case info = 3

    public static func < (a: IssueSeverity, b: IssueSeverity) -> Bool { a.rawValue < b.rawValue }
}

/// 从 .log / .blg 中解析出的一条问题。
public struct LogIssue: Hashable, Sendable {
    public var severity: IssueSeverity
    public var message: String
    /// 日志中出现的文件路径（可能是相对路径，如 ./chapters/a.tex）
    public var file: String?
    public var line: Int?
    /// 额外上下文（如 "l.12 \foo"）
    public var detail: String?

    public init(severity: IssueSeverity, message: String, file: String? = nil, line: Int? = nil, detail: String? = nil) {
        self.severity = severity
        self.message = message
        self.file = file
        self.line = line
        self.detail = detail
    }
}

public enum LaTeXLogParser {
    static let fileExtensions: Set<String> = [
        "tex", "sty", "cls", "ltx", "bib", "bbl", "aux", "toc", "dtx", "def", "cfg", "clo",
        "fd", "lco", "ldf", "tikz", "ins", "out", "lof", "lot", "nav", "snm", "lua", "pgf",
        "code", "dict", "mkii", "map", "enc", "w18",
    ]

    /// 解析 LaTeX 日志（建议在编译时设置 max_print_line=10000，避免长行被折断）。
    public static func parse(_ text: String) -> [LogIssue] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var issues: [LogIssue] = []
        var stack: [String?] = []
        var i = 0

        func currentFile() -> String? {
            for f in stack.reversed() { if let f { return f } }
            return nil
        }

        /// 跳过直到空行（用于错误帮助文字、坏盒子的内容回显，这些行里常有不配对的括号）
        func skipToBlank(from j: Int) -> Int {
            var k = j
            while k < lines.count && !lines[k].trimmingCharacters(in: .whitespaces).isEmpty { k += 1 }
            return k
        }

        while i < lines.count {
            let line = lines[i]

            // 1) file:line: message
            if let fl = matchFileLineError(line) {
                var detail: String?
                var j = i + 1
                while j < lines.count && j < i + 14 {
                    let l = lines[j]
                    if let n = lineNumberFromLDot(l) {
                        _ = n
                        var ctx = l
                        if j + 1 < lines.count {
                            let next = lines[j + 1].trimmingCharacters(in: .whitespaces)
                            if !next.isEmpty { ctx += "\n" + next }
                        }
                        detail = ctx
                        break
                    }
                    j += 1
                }
                let message = joinErrorContinuation(fl.message, lines: lines, after: i)
                issues.append(LogIssue(severity: .error, message: message, file: fl.file, line: fl.line, detail: detail))
                i = skipToBlank(from: i + 1)
                continue
            }

            // 2) ! message
            if line.hasPrefix("! ") {
                let msg = joinErrorContinuation(String(line.dropFirst(2)), lines: lines, after: i)
                var lineNo: Int?
                var detail: String?
                var j = i + 1
                while j < lines.count && j < i + 20 {
                    if let n = lineNumberFromLDot(lines[j]) {
                        lineNo = n
                        detail = lines[j]
                        break
                    }
                    j += 1
                }
                issues.append(LogIssue(severity: .error, message: msg, file: currentFile(), line: lineNo, detail: detail))
                i = skipToBlank(from: i + 1)
                continue
            }

            // 正文为空时 TeX 不会生成 PDF
            if line.hasPrefix("No pages of output") {
                issues.append(LogIssue(severity: .error, message: "No pages of output.", file: currentFile(), line: nil))
                i += 1
                continue
            }

            // 3) 警告
            if let (prefixLen, pkg) = warningPrefix(line) {
                var parts = [String(line.dropFirst(prefixLen))]
                var j = i + 1
                let contPrefix = pkg.map { "(\($0))" }
                while j < lines.count {
                    let l = lines[j]
                    if let cp = contPrefix, l.hasPrefix(cp) {
                        parts.append(String(l.dropFirst(cp.count)).trimmingCharacters(in: .whitespaces))
                        j += 1
                    } else {
                        break
                    }
                }
                var msg = parts.joined(separator: " ")
                msg = collapseSpaces(msg)
                var lineNo: Int?
                if let r = msg.range(of: #" on input line (\d+)\.?"#, options: .regularExpression) {
                    let digits = msg[r].filter { $0.isNumber }
                    lineNo = Int(digits)
                    msg.removeSubrange(r)
                } else if let r = msg.range(of: #"at lines? (\d+)"#, options: .regularExpression) {
                    let digits = msg[r].filter { $0.isNumber }
                    lineNo = Int(digits)
                }
                msg = msg.trimmingCharacters(in: .whitespaces)
                issues.append(LogIssue(severity: .warning, message: msg, file: currentFile(), line: lineNo))
                i = j
                continue
            }

            // 4) 坏盒子
            if line.hasPrefix("Overfull \\") || line.hasPrefix("Underfull \\") {
                var lineNo: Int?
                var msg = line
                if let r = line.range(of: #" (in paragraph|in alignment) at lines (\d+)--(\d+)"#, options: .regularExpression) {
                    let sub = line[r]
                    if let numR = sub.range(of: #"\d+"#, options: .regularExpression) { lineNo = Int(sub[numR]) }
                    msg = String(line[line.startIndex..<r.lowerBound])
                } else if let r = line.range(of: #" detected at line (\d+)"#, options: .regularExpression) {
                    let sub = line[r]
                    if let numR = sub.range(of: #"\d+"#, options: .regularExpression) { lineNo = Int(sub[numR]) }
                    msg = String(line[line.startIndex..<r.lowerBound])
                } else if let r = line.range(of: " has occurred while") {
                    msg = String(line[line.startIndex..<r.lowerBound])
                }
                issues.append(LogIssue(severity: .badBox, message: msg, file: currentFile(), line: lineNo))
                i = skipToBlank(from: i + 1)
                continue
            }

            // 5) 缺字（常见于中文字体问题）
            if line.hasPrefix("Missing character: ") {
                let msg = String(line.dropFirst("Missing character: ".count))
                issues.append(LogIssue(severity: .warning, message: "缺少字符：" + msg, file: currentFile(), line: nil))
                i += 1
                continue
            }

            if line.hasPrefix("Runaway argument?") || line.hasPrefix("Runaway definition?") {
                // 接下来一行是参数内容，常含括号；下一条通常是 file:line 错误
                i += 2
                continue
            }

            // 6) 更新文件栈
            updateFileStack(line, &stack)
            i += 1
        }
        return dedupe(issues)
    }

    // MARK: - 辅助

    struct FileLineMatch { var file: String; var line: Int; var message: String }

    static func matchFileLineError(_ line: String) -> FileLineMatch? {
        guard let r = line.range(of: #":(\d+): "#, options: .regularExpression) else { return nil }
        let file = String(line[line.startIndex..<r.lowerBound])
        guard !file.isEmpty, !file.hasPrefix("LaTeX"), !file.hasPrefix("Package"), !file.contains(" Warning") else { return nil }
        let ext = (file as NSString).pathExtension.lowercased()
        guard fileExtensions.contains(ext) else { return nil }
        let numStr = line[r].dropFirst().prefix { $0.isNumber }
        guard let n = Int(numStr) else { return nil }
        let msg = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        return FileLineMatch(file: file, line: n, message: msg)
    }

    /// "Package fontspec Error: " 这类报错的正文常在下面以 "(fontspec)  …" 开头的续行里，把它们拼起来
    static func joinErrorContinuation(_ message: String, lines: [String], after index: Int) -> String {
        var pkg: String?
        for kind in ["Package ", "Class ", "Module "] {
            if let start = message.range(of: kind), let end = message.range(of: " Error:", range: start.upperBound..<message.endIndex) {
                pkg = String(message[start.upperBound..<end.lowerBound])
                break
            }
        }
        guard let name = pkg, !name.contains(" ") else { return message }
        let prefix = "(\(name))"
        var parts = [message.trimmingCharacters(in: .whitespaces)]
        var j = index + 1
        while j < lines.count, lines[j].hasPrefix(prefix) {
            parts.append(String(lines[j].dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces))
            j += 1
        }
        return collapseSpaces(parts.joined(separator: " "))
    }

    static func lineNumberFromLDot(_ s: String) -> Int? {
        guard s.hasPrefix("l.") else { return nil }
        let digits = s.dropFirst(2).prefix { $0.isNumber }
        return Int(digits)
    }

    /// 返回 (前缀长度, 包名)；包名用于识别续行 "(pkg)   ..."
    static func warningPrefix(_ line: String) -> (Int, String?)? {
        if line.hasPrefix("LaTeX Warning: ") { return ("LaTeX Warning: ".count, "LaTeX") }
        if line.hasPrefix("LaTeX Font Warning: ") { return ("LaTeX Font Warning: ".count, "Font") }
        if line.hasPrefix("LaTeX3 Warning: ") { return ("LaTeX3 Warning: ".count, "LaTeX3") }
        if line.hasPrefix("pdfTeX warning") {
            if let r = line.range(of: ": ") { return (line.distance(from: line.startIndex, to: r.upperBound), nil) }
            return ("pdfTeX warning".count, nil)
        }
        for kind in ["Package ", "Class ", "Module "] where line.hasPrefix(kind) {
            guard let r = line.range(of: " Warning: ") else { return nil }
            let name = String(line[line.index(line.startIndex, offsetBy: kind.count)..<r.lowerBound])
            if name.contains(" ") && kind != "Module " { return nil }
            return (line.distance(from: line.startIndex, to: r.upperBound), name)
        }
        return nil
    }

    static func collapseSpaces(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        var lastSpace = false
        for ch in s {
            if ch == " " || ch == "\t" {
                if !lastSpace { out.append(" ") }
                lastSpace = true
            } else {
                out.append(ch)
                lastSpace = false
            }
        }
        return out
    }

    static func updateFileStack(_ line: String, _ stack: inout [String?]) {
        let chars = Array(line.unicodeScalars)
        var k = 0
        while k < chars.count {
            let c = chars[k]
            if c == "(" {
                var j = k + 1
                var path = ""
                if j < chars.count && chars[j] == "\"" {
                    j += 1
                    while j < chars.count && chars[j] != "\"" { path.unicodeScalars.append(chars[j]); j += 1 }
                    j += 1
                } else {
                    while j < chars.count {
                        let d = chars[j]
                        if d == " " || d == "(" || d == ")" || d == "\t" || d == "[" || d == "{" || d == "<" { break }
                        path.unicodeScalars.append(d)
                        j += 1
                    }
                }
                if looksLikeFile(path) {
                    stack.append(path)
                    k = j
                    continue
                } else {
                    stack.append(nil)
                }
            } else if c == ")" {
                if !stack.isEmpty { stack.removeLast() }
            }
            k += 1
        }
    }

    static func looksLikeFile(_ p: String) -> Bool {
        guard !p.isEmpty else { return false }
        if p.hasPrefix("./") || p.hasPrefix("/") || p.hasPrefix("../") || p.hasPrefix("~/") { return true }
        let ext = (p as NSString).pathExtension.lowercased()
        return !ext.isEmpty && fileExtensions.contains(ext)
    }

    static func dedupe(_ issues: [LogIssue]) -> [LogIssue] {
        var seen = Set<String>()
        var out: [LogIssue] = []
        for issue in issues {
            let key = "\(issue.severity.rawValue)|\(issue.file ?? "")|\(issue.line ?? -1)|\(issue.message)"
            if seen.insert(key).inserted { out.append(issue) }
        }
        return out
    }
}

/// BibTeX / Biber 的 .blg 日志解析。
public enum BibLogParser {
    public static func parse(_ text: String) -> [LogIssue] {
        var issues: [LogIssue] = []
        let lines = text.components(separatedBy: .newlines)
        var prev = ""
        for line in lines {
            // Biber
            if let r = line.range(of: "ERROR - ") {
                let msg = String(line[r.upperBound...])
                issues.append(LogIssue(severity: .error, message: "Biber：" + msg, file: bibFile(in: msg), line: bibLine(in: msg)))
            } else if let r = line.range(of: "WARN - ") {
                let msg = String(line[r.upperBound...])
                issues.append(LogIssue(severity: .warning, message: "Biber：" + msg, file: bibFile(in: msg), line: bibLine(in: msg)))
            }
            // BibTeX
            else if line.hasPrefix("Warning--") {
                issues.append(LogIssue(severity: .warning, message: "BibTeX：" + String(line.dropFirst("Warning--".count))))
            } else if let r = line.range(of: #"---line (\d+) of file (.+)$"#, options: .regularExpression) {
                let tail = String(line[r])
                let num = tail.range(of: #"\d+"#, options: .regularExpression).flatMap { Int(tail[$0]) }
                let file = tail.range(of: "of file ").map { String(tail[$0.upperBound...]).trimmingCharacters(in: .whitespaces) }
                var msg = String(line[line.startIndex..<r.lowerBound])
                if msg.trimmingCharacters(in: .whitespaces).isEmpty { msg = prev }
                issues.append(LogIssue(severity: .error, message: "BibTeX：" + msg, file: file, line: num))
            } else if line.hasPrefix("I couldn't open") || line.hasPrefix("I found no") {
                issues.append(LogIssue(severity: .error, message: "BibTeX：" + line))
            }
            prev = line
        }
        return LaTeXLogParser.dedupe(issues)
    }

    static func bibLine(in msg: String) -> Int? {
        guard let r = msg.range(of: #"line (\d+)"#, options: .regularExpression) else { return nil }
        return Int(msg[r].filter { $0.isNumber })
    }

    static func bibFile(in msg: String) -> String? {
        guard let r = msg.range(of: #"[^\s'"]+\.bib"#, options: .regularExpression) else { return nil }
        return String(msg[r])
    }
}
