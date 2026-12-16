import Foundation

public struct BibEntry: Hashable, Sendable {
    public var key: String
    public var type: String
    public var title: String
    public var author: String
    public var year: String
    public var venue: String
    public var line: Int

    public init(key: String, type: String, title: String = "", author: String = "", year: String = "", venue: String = "", line: Int = 1) {
        self.key = key; self.type = type; self.title = title; self.author = author; self.year = year; self.venue = venue; self.line = line
    }

    /// 简短的作者显示，如 "Knuth 等"
    public var shortAuthor: String {
        let parts = author.components(separatedBy: " and ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let first = parts.first else { return "" }
        let last: String
        if let comma = first.firstIndex(of: ",") {
            last = String(first[first.startIndex..<comma])
        } else {
            last = first.split(separator: " ").last.map(String.init) ?? first
        }
        return parts.count > 1 ? "\(last) 等" : last
    }
}

public enum BibParser {
    /// 解析 .bib 文件内容。容错：遇到格式错误跳过该条目。
    public static func parse(_ text: String) -> [BibEntry] {
        let u = Array(text.utf16)
        var entries: [BibEntry] = []
        var i = 0
        let n = u.count
        var line = 1
        var lineAt = 0 // 已统计到的位置

        func lineNumber(at pos: Int) -> Int {
            while lineAt < pos && lineAt < n {
                if u[lineAt] == 10 { line += 1 }
                lineAt += 1
            }
            return line
        }

        while i < n {
            guard u[i] == 64 else { i += 1; continue } // @
            let entryStart = i
            var j = i + 1
            while j < n && isIdent(u[j]) { j += 1 }
            let type = String(decoding: u[(i + 1)..<j], as: UTF16.self).lowercased()
            while j < n && isWS(u[j]) { j += 1 }
            guard j < n, u[j] == 123 || u[j] == 40 else { i = j; continue }
            let closeChar: UInt16 = u[j] == 123 ? 125 : 41
            // 找到整个条目的结束位置
            var depth = 0
            var k = j
            var inQuote = false
            while k < n {
                let c = u[k]
                if c == 92 { k += 2; continue }
                if c == 34 && depth == 1 { inQuote.toggle() }
                if !inQuote {
                    if c == 123 || (c == 40 && closeChar == 41 && depth == 0) { depth += 1 }
                    else if c == 125 || (c == 41 && closeChar == 41 && depth == 1) {
                        depth -= 1
                        if depth == 0 { break }
                    }
                }
                k += 1
            }
            let bodyStart = j + 1
            let bodyEnd = min(k, n)
            defer { i = bodyEnd + 1 }
            if type == "comment" || type == "string" || type == "preamble" { continue }
            // key
            var p = bodyStart
            while p < bodyEnd && isWS(u[p]) { p += 1 }
            let keyStart = p
            while p < bodyEnd && u[p] != 44 && !isWS(u[p]) && u[p] != 125 { p += 1 }
            let key = String(decoding: u[keyStart..<p], as: UTF16.self)
            guard !key.isEmpty else { continue }
            let fields = parseFields(u, from: p, to: bodyEnd)
            let venue = fields["journal"] ?? fields["booktitle"] ?? fields["journaltitle"] ?? fields["publisher"] ?? fields["school"] ?? ""
            entries.append(BibEntry(key: key, type: type,
                                    title: clean(fields["title"] ?? ""),
                                    author: clean(fields["author"] ?? fields["editor"] ?? ""),
                                    year: clean(fields["year"] ?? String((fields["date"] ?? "").prefix(4))),
                                    venue: clean(venue),
                                    line: lineNumber(at: entryStart)))
        }
        return entries
    }

    static func parseFields(_ u: [UInt16], from start: Int, to end: Int) -> [String: String] {
        var fields: [String: String] = [:]
        var p = start
        while p < end {
            // 跳过逗号和空白
            while p < end && (u[p] == 44 || isWS(u[p])) { p += 1 }
            let nameStart = p
            while p < end && isIdent(u[p]) { p += 1 }
            guard p > nameStart else { p += 1; continue }
            let name = String(decoding: u[nameStart..<p], as: UTF16.self).lowercased()
            while p < end && isWS(u[p]) { p += 1 }
            guard p < end, u[p] == 61 else { continue }
            p += 1
            while p < end && isWS(u[p]) { p += 1 }
            var value = ""
            // 值可以由 # 连接
            while p < end {
                if u[p] == 123 {
                    var depth = 0
                    let vs = p
                    while p < end {
                        if u[p] == 92 { p += 2; continue }
                        if u[p] == 123 { depth += 1 }
                        else if u[p] == 125 { depth -= 1; if depth == 0 { break } }
                        p += 1
                    }
                    value += String(decoding: u[(vs + 1)..<min(p, end)], as: UTF16.self)
                    p += 1
                } else if u[p] == 34 {
                    let vs = p + 1
                    p += 1
                    var depth = 0
                    while p < end {
                        if u[p] == 92 { p += 2; continue }
                        if u[p] == 123 { depth += 1 } else if u[p] == 125 { depth -= 1 }
                        else if u[p] == 34 && depth == 0 { break }
                        p += 1
                    }
                    value += String(decoding: u[vs..<min(p, end)], as: UTF16.self)
                    p += 1
                } else {
                    let vs = p
                    while p < end && u[p] != 44 && u[p] != 35 && !isWS(u[p]) { p += 1 }
                    value += String(decoding: u[vs..<p], as: UTF16.self)
                }
                while p < end && isWS(u[p]) { p += 1 }
                if p < end && u[p] == 35 { p += 1; while p < end && isWS(u[p]) { p += 1 }; continue }
                break
            }
            fields[name] = value
        }
        return fields
    }

    /// 去掉花括号与常见的 LaTeX 记号，合并空白。
    public static func clean(_ s: String) -> String {
        let chars = Array(s)
        var out = ""
        var i = 0
        var pendingSpace = false
        func append(_ c: Character) {
            if pendingSpace && !out.isEmpty { out.append(" ") }
            pendingSpace = false
            out.append(c)
        }
        while i < chars.count {
            let c = chars[i]
            if c == "{" || c == "}" { i += 1; continue }
            if c == "\\" {
                i += 1
                guard i < chars.count else { break }
                let n = chars[i]
                if n.isLetter {
                    var name = ""
                    while i < chars.count, chars[i].isLetter { name.append(chars[i]); i += 1 }
                    if i < chars.count, chars[i] == " " { i += 1 }
                    switch name {
                    case "ss": append("ß")
                    case "o": append("ø")
                    case "ae": append("æ")
                    case "l": append("ł")
                    default: break
                    }
                } else if "\"'`^~=.".contains(n) {
                    i += 1
                } else {
                    append(n)
                    i += 1
                }
                continue
            }
            if c.isWhitespace { pendingSpace = true; i += 1; continue }
            append(c)
            i += 1
        }
        return out
    }

    @inline(__always) static func isIdent(_ c: UInt16) -> Bool {
        return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 95 || c == 45 || c == 58 || c == 46 || c == 43 || c == 47
    }

    @inline(__always) static func isWS(_ c: UInt16) -> Bool {
        return c == 32 || c == 9 || c == 10 || c == 13
    }
}
