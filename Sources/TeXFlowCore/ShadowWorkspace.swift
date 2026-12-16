import Foundation

/// 项目的“影子副本”：Codex 只在副本里改文件，TeXFlow 再把改动逐处交给用户决定。
public struct ShadowWorkspace: Sendable {
    public let projectRoot: URL
    public let shadowRoot: URL

    /// 作为文本比较、逐行审阅的文件
    public static let textExtensions: Set<String> = [
        "tex", "ltx", "bib", "sty", "cls", "bst", "bbx", "cbx", "dtx", "ins", "def", "cfg", "clo",
        "txt", "md", "markdown", "csv", "tsv", "dat", "tikz", "pgf", "lua", "py", "m", "r", "sh",
        "json", "yaml", "yml", "toml", "latexmkrc", "bbl",
    ]
    /// 编译产生的辅助文件，不复制也不比较
    public static let ignoredExtensions: Set<String> = [
        "aux", "log", "fls", "fdb_latexmk", "synctex", "gz", "out", "toc", "lof", "lot", "blg",
        "xdv", "nav", "snm", "vrb", "bcf", "idx", "ilg", "ind", "run", "xml", "dvi", "glo", "gls", "glg", "ist",
    ]
    public static let maxFileSize = 200 * 1024 * 1024
    public static let maxFiles = 20_000

    public init(projectRoot: URL, shadowRoot: URL) {
        self.projectRoot = projectRoot.standardizedFileURL
        self.shadowRoot = shadowRoot.standardizedFileURL
    }

    public struct SyncResult: Sendable {
        /// 本轮开始时每个文本文件的内容（相对路径 → 文本，换行统一为 \n）
        public var base: [String: String]
        /// 和上一轮结束时的副本相比，被同步更新的文本文件（用户改过或拒绝了改动）
        public var updated: [String]
        public var truncated: Bool
    }

    struct Entry {
        var size: Int
        var modified: Date
    }

    public static func isText(_ relativePath: String) -> Bool {
        let name = (relativePath as NSString).lastPathComponent.lowercased()
        let ext = (name as NSString).pathExtension
        return textExtensions.contains(ext) || textExtensions.contains(name) || name == "makefile"
    }

    /// 列出目录中参与同步的文件（跳过隐藏文件夹和编译辅助文件）
    static func listFiles(_ root: URL) -> (files: [String: Entry], truncated: Bool) {
        var out: [String: Entry] = [:]
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return ([:], false) }
        let base = root.path.hasSuffix("/") ? root.path : root.path + "/"
        for case let url as URL in en {
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            let ext = url.pathExtension.lowercased()
            if ignoredExtensions.contains(ext) { continue }
            let size = v.fileSize ?? 0
            if size > maxFileSize { continue }
            let path = url.standardizedFileURL.path
            let resolvedBase = root.standardizedFileURL.path.hasSuffix("/") ? root.standardizedFileURL.path : root.standardizedFileURL.path + "/"
            let rel: String
            if path.hasPrefix(resolvedBase) {
                rel = String(path.dropFirst(resolvedBase.count))
            } else if url.path.hasPrefix(base) {
                rel = String(url.path.dropFirst(base.count))
            } else {
                continue
            }
            out[rel] = Entry(size: size, modified: v.contentModificationDate ?? .distantPast)
            if out.count >= maxFiles { return (out, true) }
        }
        return (out, false)
    }

    /// 读取文本（UTF-8 或 GB18030），统一换行为 \n；不是文本时返回 nil
    public static func readText(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if data.isEmpty { return "" }
        var s = String(data: data, encoding: .utf8)
        if s == nil {
            let gb = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
            s = String(data: data, encoding: gb)
        }
        guard let text = s else { return nil }
        return text.contains("\r\n") ? text.replacingOccurrences(of: "\r\n", with: "\n") : text
    }

    /// 把项目同步到副本：文本文件用编辑器里的内容（含未保存的修改），其他文件用 APFS 克隆复制；删掉项目里已经没有的文件。
    public func sync(overrides: [String: String]) throws -> SyncResult {
        let fm = FileManager.default
        try fm.createDirectory(at: shadowRoot, withIntermediateDirectories: true)
        let (projectFiles, truncated) = Self.listFiles(projectRoot)
        let (shadowFiles, _) = Self.listFiles(shadowRoot)
        var base: [String: String] = [:]
        var updated: [String] = []

        for (rel, entry) in projectFiles {
            let src = projectRoot.appendingPathComponent(rel)
            let dst = shadowRoot.appendingPathComponent(rel)
            if Self.isText(rel), let text = overrides[rel] ?? Self.readText(src) {
                base[rel] = text
                let existing = shadowFiles[rel] != nil ? Self.readText(dst) : nil
                if existing != text {
                    try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data(text.utf8).write(to: dst, options: .atomic)
                    if existing != nil { updated.append(rel) }
                }
            } else {
                if let s = shadowFiles[rel], s.size == entry.size, abs(s.modified.timeIntervalSince(entry.modified)) < 1 { continue }
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
                try fm.copyItem(at: src, to: dst)   // APFS 上是克隆，几乎不占空间
            }
        }
        for rel in shadowFiles.keys where projectFiles[rel] == nil && !truncated {
            try? fm.removeItem(at: shadowRoot.appendingPathComponent(rel))
        }
        return SyncResult(base: base, updated: updated.sorted(), truncated: truncated)
    }

    public struct Change: Equatable, Sendable {
        public enum Kind: String, Codable, Sendable { case modified, added, deleted, binary }
        public let path: String
        public let kind: Kind
        public let oldText: String?
        public let newText: String?
    }

    /// 编译产物：和某个 .tex 同名的 .pdf / .bbl（Codex 在副本里编译时会更新它们，不必让用户审阅）
    static func isBuildProduct(_ rel: String, in files: [String: Entry]) -> Bool {
        let ext = (rel as NSString).pathExtension.lowercased()
        guard ext == "pdf" || ext == "bbl" else { return false }
        return files[(rel as NSString).deletingPathExtension + ".tex"] != nil
    }

    /// 本轮结束后，副本相对本轮开始时的变化
    public func changes(since base: [String: String]) -> [Change] {
        let (shadowFiles, _) = Self.listFiles(shadowRoot)
        var result: [Change] = []
        for (rel, _) in shadowFiles where !Self.isBuildProduct(rel, in: shadowFiles) {
            let url = shadowRoot.appendingPathComponent(rel)
            if Self.isText(rel), let text = Self.readText(url) {
                if let old = base[rel] {
                    if old != text { result.append(Change(path: rel, kind: .modified, oldText: old, newText: text)) }
                } else if !FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent(rel).path) {
                    result.append(Change(path: rel, kind: .added, oldText: nil, newText: text))
                }
            } else {
                let proj = projectRoot.appendingPathComponent(rel)
                let a = try? Data(contentsOf: url)
                let b = try? Data(contentsOf: proj)
                if a != b { result.append(Change(path: rel, kind: .binary, oldText: nil, newText: nil)) }
            }
        }
        for (rel, old) in base where shadowFiles[rel] == nil && !rel.lowercased().hasSuffix(".bbl") {
            result.append(Change(path: rel, kind: .deleted, oldText: old, newText: nil))
        }
        return result.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
}
