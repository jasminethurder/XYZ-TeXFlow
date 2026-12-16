import Foundation

/// 代码片段：支持 $1、$2、$0 以及 ${1:默认文字} 占位符。
/// 片段中的 "\n" 会自动带上当前行的缩进，"\t" 会替换为一个缩进单位。
struct ParsedSnippet {
    var text: String
    /// 按跳转顺序排列（$1, $2, ..., 最后 $0），range 相对于片段开头（UTF-16）
    var stops: [NSRange]
}

enum SnippetParser {
    static func parse(_ snippet: String, indent: String, unit: String) -> ParsedSnippet {
        var out = ""
        var outLen = 0 // UTF-16 长度
        var stops: [(index: Int, range: NSRange)] = []
        let chars = Array(snippet)
        var i = 0

        func append(_ s: String) {
            out += s
            outLen += (s as NSString).length
        }

        while i < chars.count {
            let c = chars[i]
            if c == "$", i + 1 < chars.count {
                let n = chars[i + 1]
                if n.isNumber {
                    let idx = Int(String(n)) ?? 0
                    stops.append((idx, NSRange(location: outLen, length: 0)))
                    i += 2
                    continue
                }
                if n == "{", i + 2 < chars.count, chars[i + 2].isNumber {
                    // ${1:default}
                    var j = i + 2
                    var num = ""
                    while j < chars.count, chars[j].isNumber { num.append(chars[j]); j += 1 }
                    var placeholder = ""
                    if j < chars.count, chars[j] == ":" {
                        j += 1
                        var depth = 0
                        while j < chars.count {
                            if chars[j] == "{" { depth += 1 }
                            if chars[j] == "}" {
                                if depth == 0 { break }
                                depth -= 1
                            }
                            placeholder.append(chars[j])
                            j += 1
                        }
                    }
                    // j 指向 }
                    let start = outLen
                    append(placeholder)
                    stops.append((Int(num) ?? 0, NSRange(location: start, length: outLen - start)))
                    i = j + 1
                    continue
                }
            }
            if c == "\n" {
                append("\n" + indent)
                i += 1
                continue
            }
            if c == "\t" {
                append(unit)
                i += 1
                continue
            }
            append(String(c))
            i += 1
        }
        // 排序：1,2,3...，0 放最后；没有 $0 时在末尾补一个
        var ordered = stops.filter { $0.index > 0 }.sorted { $0.index < $1.index }.map(\.range)
        if let zero = stops.first(where: { $0.index == 0 }) {
            ordered.append(zero.range)
        } else {
            ordered.append(NSRange(location: outLen, length: 0))
        }
        return ParsedSnippet(text: out, stops: ordered)
    }
}

/// 插入片段后的「跳转会话」：Tab 依次跳到下一个占位符
struct SnippetSession {
    var stops: [NSRange]
    var current: Int

    /// 文本将要在 range 处被替换为长度 newLength 的内容时，调整各占位符位置。返回 false 表示会话失效。
    mutating func adjust(for range: NSRange, newLength: Int) -> Bool {
        let delta = newLength - range.length
        let r0 = range.location
        let r1 = NSMaxRange(range)
        for k in stops.indices {
            var s = stops[k]
            let s0 = s.location
            let s1 = NSMaxRange(s)
            if k == current && r0 >= s0 && r1 <= s1 {
                s.length = max(0, s.length + delta)      // 在当前占位符内编辑
            } else if r1 <= s0 {
                s.location += delta                       // 编辑在占位符之前
            } else if r0 >= s1 {
                // 编辑在占位符之后：不变
            } else if r0 >= s0 && r1 <= s1 {
                s.length = max(0, s.length + delta)
            } else {
                return false                              // 跨越占位符边界：结束会话
            }
            stops[k] = s
        }
        return true
    }
}
