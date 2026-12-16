import Foundation

/// 一处连续的改动：把旧文本从第 oldStart 行开始的 oldLines 换成 newLines（行号从 0 开始）。
public struct DiffHunk: Codable, Hashable, Sendable {
    public var oldStart: Int
    public var oldLines: [String]
    public var newStart: Int
    public var newLines: [String]

    public init(oldStart: Int, oldLines: [String], newStart: Int, newLines: [String]) {
        self.oldStart = oldStart
        self.oldLines = oldLines
        self.newStart = newStart
        self.newLines = newLines
    }

    public var added: Int { newLines.count }
    public var removed: Int { oldLines.count }
}

// MARK: - Myers 差异算法

enum Myers {
    /// 返回两个序列的最长公共子序列（按顺序的下标对）。改动太多（编辑距离超过 maxD）时返回 nil。
    static func matches(_ a: [Int], _ b: [Int], maxD: Int = 4000) -> [(Int, Int)]? {
        let n = a.count, m = b.count
        if n == 0 || m == 0 { return [] }
        let maxSteps = n + m
        let offset = maxSteps + 1
        var v = [Int](repeating: 0, count: 2 * maxSteps + 3)
        // trace[d] 保存第 d 步开始前 k ∈ [-(d-1), d-1] 的 v 值
        var trace: [[Int]] = []
        trace.reserveCapacity(64)

        for d in 0...maxSteps {
            if d > maxD { return nil }
            if d == 0 {
                trace.append([])
            } else {
                trace.append(Array(v[(offset - (d - 1))...(offset + (d - 1))]))
            }
            var k = -d
            while k <= d {
                var x: Int
                if k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1]) {
                    x = v[offset + k + 1]
                } else {
                    x = v[offset + k - 1] + 1
                }
                var y = x - k
                while x < n && y < m && a[x] == b[y] {
                    x += 1
                    y += 1
                }
                v[offset + k] = x
                if x >= n && y >= m {
                    return backtrack(trace: trace, a: a, b: b, finalD: d)
                }
                k += 2
            }
        }
        return nil
    }

    private static func backtrack(trace: [[Int]], a: [Int], b: [Int], finalD: Int) -> [(Int, Int)] {
        var x = a.count, y = b.count
        var pairs: [(Int, Int)] = []
        var d = finalD
        while d > 0 {
            let prev = trace[d]                  // k ∈ [-(d-1), d-1]
            func vp(_ k: Int) -> Int { prev[k + (d - 1)] }
            let k = x - y
            let prevK = (k == -d || (k != d && vp(k - 1) < vp(k + 1))) ? k + 1 : k - 1
            let prevX = vp(prevK)
            let prevY = prevX - prevK
            while x > prevX && y > prevY {
                x -= 1
                y -= 1
                pairs.append((x, y))
            }
            x = prevX
            y = prevY
            d -= 1
        }
        while x > 0 && y > 0 {
            x -= 1
            y -= 1
            pairs.append((x, y))
        }
        return pairs.reversed()
    }

    /// 把任意可哈希元素映射成整数，加快比较
    static func ids<T: Hashable>(_ a: [T], _ b: [T]) -> ([Int], [Int]) {
        var table: [T: Int] = [:]
        func id(_ t: T) -> Int {
            if let i = table[t] { return i }
            let i = table.count
            table[t] = i
            return i
        }
        return (a.map(id), b.map(id))
    }
}

// MARK: - 行级差异

public enum LineDiff {
    /// 按 "\n" 切分；用 "\n" 拼回去可以得到原文（最后的换行会留下一个空行）
    public static func lines(_ text: String) -> [String] {
        text.components(separatedBy: "\n")
    }

    /// 两段文字之间的最小改动块（每个连续的增删各自成为一处，方便逐处审阅）
    public static func hunks(old: [String], new: [String]) -> [DiffHunk] {
        // 先去掉相同的开头和结尾，大部分修改只涉及中间一小段
        var prefix = 0
        while prefix < old.count && prefix < new.count && old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix && suffix < new.count - prefix
                && old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }
        let a = Array(old[prefix..<(old.count - suffix)])
        let b = Array(new[prefix..<(new.count - suffix)])
        if a.isEmpty && b.isEmpty { return [] }

        let (ia, ib) = Myers.ids(a, b)
        guard let pairs = Myers.matches(ia, ib) else {
            // 改动过多：整段作为一处
            return [DiffHunk(oldStart: prefix, oldLines: a, newStart: prefix, newLines: b)]
        }
        var result: [DiffHunk] = []
        var i = 0, j = 0
        for (x, y) in pairs + [(a.count, b.count)] {
            if x > i || y > j {
                result.append(DiffHunk(oldStart: prefix + i, oldLines: Array(a[i..<x]),
                                       newStart: prefix + j, newLines: Array(b[j..<y])))
            }
            i = x + 1
            j = y + 1
        }
        return result
    }

    public static func hunks(old: String, new: String) -> [DiffHunk] {
        hunks(old: lines(old), new: lines(new))
    }

    /// 在旧文本上应用选中的若干处改动（按 oldStart 排序、互不重叠）
    public static func apply(_ hunks: [DiffHunk], to old: [String]) -> [String] {
        var out: [String] = []
        var i = 0
        for h in hunks.sorted(by: { $0.oldStart < $1.oldStart }) {
            guard h.oldStart >= i else { continue }
            out.append(contentsOf: old[i..<min(h.oldStart, old.count)])
            out.append(contentsOf: h.newLines)
            i = min(old.count, h.oldStart + h.oldLines.count)
        }
        if i < old.count { out.append(contentsOf: old[i...]) }
        return out
    }
}

// MARK: - 行内差异（标出一行里具体改了哪些字）

public enum InlineDiff {
    /// LaTeX 友好的切词：\命令、英文单词/数字、连续空白各成一个词；中文等其他字符逐字
    public static func tokenize(_ s: String) -> [Range<String.Index>] {
        var tokens: [Range<String.Index>] = []
        var i = s.startIndex
        func isWord(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber) }
        while i < s.endIndex {
            let c = s[i]
            var j = s.index(after: i)
            if c == "\\" {
                if j < s.endIndex, s[j].isASCII, s[j].isLetter {
                    while j < s.endIndex, s[j].isASCII, s[j].isLetter { j = s.index(after: j) }
                } else if j < s.endIndex {
                    j = s.index(after: j)
                }
            } else if isWord(c) {
                while j < s.endIndex, isWord(s[j]) { j = s.index(after: j) }
            } else if c == " " || c == "\t" {
                while j < s.endIndex, s[j] == " " || s[j] == "\t" { j = s.index(after: j) }
            }
            tokens.append(i..<j)
            i = j
        }
        return tokens
    }

    /// 两行之间改动的片段；改动占比太大（几乎整行重写）时返回 nil，此时整行高亮即可
    public static func changes(old: String, new: String, maxChangedRatio: Double = 0.7)
        -> (old: [Range<String.Index>], new: [Range<String.Index>])? {
        let ta = tokenize(old), tb = tokenize(new)
        if ta.isEmpty || tb.isEmpty { return nil }
        let (ia, ib) = Myers.ids(ta.map { old[$0] }, tb.map { new[$0] })
        guard let pairs = Myers.matches(ia, ib, maxD: 600) else { return nil }
        var matchedA = Set<Int>(), matchedB = Set<Int>()
        for (x, y) in pairs { matchedA.insert(x); matchedB.insert(y) }

        func ranges(_ tokens: [Range<String.Index>], matched: Set<Int>) -> [Range<String.Index>] {
            var out: [Range<String.Index>] = []
            for (idx, r) in tokens.enumerated() where !matched.contains(idx) {
                if let last = out.last, last.upperBound == r.lowerBound {
                    out[out.count - 1] = last.lowerBound..<r.upperBound
                } else {
                    out.append(r)
                }
            }
            return out
        }
        let ra = ranges(ta, matched: matchedA), rb = ranges(tb, matched: matchedB)
        func count(_ rs: [Range<String.Index>], in s: String) -> Int { rs.reduce(0) { $0 + s[$1].count } }
        let changed = count(ra, in: old) + count(rb, in: new)
        let total = old.count + new.count
        if total == 0 || Double(changed) / Double(total) > maxChangedRatio { return nil }
        return (ra, rb)
    }

    /// 一处改动里删除的行和新增的行一一配对，用于行内高亮（行数不同时只配对开头相似的行）
    public static func pairs(old: [String], new: [String]) -> [(Int, Int)] {
        var result: [(Int, Int)] = []
        for i in 0..<min(old.count, new.count) {
            if old.count == new.count || similarity(old[i], new[i]) >= 0.4 {
                result.append((i, i))
            }
        }
        return result
    }

    static func similarity(_ a: String, _ b: String) -> Double {
        let ta = tokenize(a).map { a[$0] }, tb = tokenize(b).map { b[$0] }
        if ta.isEmpty || tb.isEmpty { return 0 }
        let (ia, ib) = Myers.ids(ta, tb)
        guard let p = Myers.matches(ia, ib, maxD: 400) else { return 0 }
        return Double(p.count) / Double(max(ta.count, tb.count))
    }
}

// MARK: - 把一处改动应用到（可能已被修改过的）当前文本

public enum HunkLocator {
    /// 找出这处改动在当前文本中应替换的行区间；原文已被改得对不上时返回 nil
    /// - Parameters:
    ///   - base: 生成这处改动时的原始文本（按行）
    ///   - current: 现在的文本（按行）
    ///   - expectedStart: 预计的位置（原位置 + 之前已接受的改动造成的行数偏移）
    public static func locate(_ hunk: DiffHunk, base: [String], in current: [String], expectedStart: Int) -> Range<Int>? {
        let k = hunk.oldLines.count
        if k > 0 {
            func matches(at i: Int) -> Bool {
                guard i >= 0, i + k <= current.count else { return false }
                for t in 0..<k where current[i + t] != hunk.oldLines[t] { return false }
                return true
            }
            if matches(at: expectedStart) { return expectedStart..<(expectedStart + k) }
            var best: Int?
            if current.count >= k {
                for i in 0...(current.count - k) where matches(at: i) {
                    if best == nil || abs(i - expectedStart) < abs(best! - expectedStart) { best = i }
                }
            }
            return best.map { $0..<($0 + k) }
        }

        // 纯插入：用前一行（或后一行）作为锚点
        if base.isEmpty || current.isEmpty || (current.count == 1 && current[0].isEmpty && hunk.oldStart == 0) {
            return 0..<0
        }
        if hunk.oldStart > 0 {
            let anchor = base[hunk.oldStart - 1]
            let next = hunk.oldStart < base.count ? base[hunk.oldStart] : nil
            var best: Int?
            var bestScore = Int.min
            for (j, line) in current.enumerated() where line == anchor {
                // 后一行也对得上的位置更可信
                let nextOK = next == nil ? (j == current.count - 1) : (j + 1 < current.count && current[j + 1] == next!)
                let score = (nextOK ? 100_000 : 0) - abs((j + 1) - expectedStart)
                if score > bestScore { bestScore = score; best = j }
            }
            return best.map { ($0 + 1)..<($0 + 1) }
        } else {
            let anchor = base[0]
            var best: Int?
            for (j, line) in current.enumerated() where line == anchor {
                if best == nil || abs(j - expectedStart) < abs(best! - expectedStart) { best = j }
            }
            return best.map { $0..<$0 }
        }
    }
}

public enum TextPatch {
    /// 把 text（按 "\n" 分行）中 lines 区间的行换成 newLines，返回要替换的 UTF-16 区间和替换文字。
    public static func replacement(in text: String, lines range: Range<Int>, with newLines: [String]) -> (range: NSRange, string: String) {
        let ns = text as NSString
        var starts = [0]
        var loc = 0
        while loc <= ns.length {
            let r = ns.range(of: "\n", options: .literal, range: NSRange(location: loc, length: ns.length - loc))
            if r.location == NSNotFound { break }
            starts.append(r.location + 1)
            loc = r.location + 1
        }
        let count = starts.count
        let a = max(0, min(range.lowerBound, count)), b = max(a, min(range.upperBound, count))
        if b < count {
            // 连同每行末尾的换行一起替换
            let s = newLines.map { $0 + "\n" }.joined()
            return (NSRange(location: starts[a], length: starts[b] - starts[a]), s)
        }
        // 一直到文本末尾
        if a == 0 {
            return (NSRange(location: 0, length: ns.length), newLines.joined(separator: "\n"))
        }
        let joined = newLines.isEmpty ? "" : "\n" + newLines.joined(separator: "\n")
        if a >= count {
            return (NSRange(location: ns.length, length: 0), joined)
        }
        let start = starts[a] - 1   // 包含前一行末尾的换行
        return (NSRange(location: start, length: ns.length - start), joined)
    }
}
