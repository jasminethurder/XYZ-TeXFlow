import AppKit
import CoreServices
import UniformTypeIdentifiers

enum FileKind {
    case folder, tex, bib, style, image, pdf, text, other

    init(url: URL, isDirectory: Bool) {
        if isDirectory { self = .folder; return }
        switch url.pathExtension.lowercased() {
        case "tex", "ltx", "tikz": self = .tex
        case "bib": self = .bib
        case "sty", "cls", "bst", "def", "cfg", "clo", "dtx", "ins", "bbx", "cbx": self = .style
        case "png", "jpg", "jpeg", "gif", "eps", "svg", "tif", "tiff", "bmp", "heic", "webp": self = .image
        case "pdf": self = .pdf
        case "txt", "md", "markdown", "csv", "dat", "json", "yaml", "yml", "py", "m", "r", "lua", "sh", "log", "latexmkrc": self = .text
        default: self = .other
        }
    }

    var symbol: String {
        switch self {
        case .folder: return "folder"
        case .tex: return "doc.text"
        case .bib: return "books.vertical"
        case .style: return "paintbrush"
        case .image: return "photo"
        case .pdf: return "doc.richtext"
        case .text: return "doc.plaintext"
        case .other: return "doc"
        }
    }

    var tint: NSColor {
        switch self {
        case .folder: return .systemBlue
        case .tex: return .systemTeal
        case .bib: return .systemOrange
        case .style: return .systemPurple
        case .image: return .systemPink
        case .pdf: return .systemRed
        case .text, .other: return .secondaryLabelColor
        }
    }

    /// 能在编辑器里打开的文本文件
    var isEditable: Bool {
        switch self {
        case .tex, .bib, .style, .text: return true
        default: return false
        }
    }
}

struct FileNode: Identifiable, Hashable {
    let url: URL
    let name: String
    let kind: FileKind
    var children: [FileNode]?

    var id: URL { url }
    var isDirectory: Bool { kind == .folder }

    static func == (a: FileNode, b: FileNode) -> Bool { a.url == b.url && a.children == b.children }
    func hash(into hasher: inout Hasher) { hasher.combine(url) }
}

enum ProjectScanner {
    /// 编译产生的辅助文件，不在文件树中显示
    static let auxExtensions: Set<String> = [
        "aux", "log", "out", "toc", "lof", "lot", "fls", "fdb_latexmk", "bbl", "blg", "bcf",
        "nav", "snm", "vrb", "xdv", "dvi", "idx", "ind", "ilg", "glo", "gls", "glg", "ist",
        "acn", "acr", "alg", "lol", "thm", "loa", "spl", "synctex", "run", "brf", "ptc", "maf",
        "mtc", "auxlock", "xref", "4ct", "4tc", "tmp", "listing",
    ]
    static let ignoredNames: Set<String> = ["node_modules", "__pycache__", ".git", ".texflow", "_minted"]

    static func isAuxFile(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        if name.hasSuffix(".synctex.gz") || name.hasSuffix(".synctex(busy)") || name.hasSuffix(".run.xml") { return true }
        return auxExtensions.contains(url.pathExtension.lowercased())
    }

    /// 扫描项目目录，生成文件树（最多 4000 个条目）。
    static func scan(root: URL) -> [FileNode] {
        var budget = 4000
        return scanDirectory(root, depth: 0, budget: &budget)
    }

    private static func scanDirectory(_ dir: URL, depth: Int, budget: inout Int) -> [FileNode] {
        guard depth < 8, budget > 0 else { return [] }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isHiddenKey, .isPackageKey]
        guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return []
        }
        var folders: [FileNode] = []
        var files: [FileNode] = []
        for rawItem in items {
            guard budget > 0 else { break }
            // 目录列举返回的是真实路径（如 /private/tmp/…），统一成与其余代码相同的规范形式
            let item = rawItem.standardizedFileURL
            let name = item.lastPathComponent
            if name.hasPrefix(".") || ignoredNames.contains(name) || name.hasPrefix("_minted") { continue }
            let values = try? item.resourceValues(forKeys: Set(keys))
            let isDir = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
            budget -= 1
            if isDir {
                let children = scanDirectory(item, depth: depth + 1, budget: &budget)
                folders.append(FileNode(url: item, name: name, kind: .folder, children: children))
            } else {
                if isAuxFile(item) { continue }
                files.append(FileNode(url: item, name: name, kind: FileKind(url: item, isDirectory: false), children: nil))
            }
        }
        folders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        files.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return folders + files
    }

    static func flatten(_ nodes: [FileNode]) -> [FileNode] {
        var out: [FileNode] = []
        func walk(_ ns: [FileNode]) {
            for n in ns {
                if let c = n.children { walk(c) } else { out.append(n) }
            }
        }
        walk(nodes)
        return out
    }

    static func containsDocumentClass(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 64 * 1024)) ?? Data()
        let text = String(decoding: data, as: UTF8.self)
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("%") { continue }
            if t.contains("\\documentclass") { return true }
        }
        return false
    }

    /// 在项目中推测主文件。
    static func guessMainFile(root: URL, nodes: [FileNode]) -> URL? {
        let tex = flatten(nodes).filter { $0.kind == .tex }
        let candidates = tex.filter { containsDocumentClass($0.url) }
        guard !candidates.isEmpty else { return nil }
        let rootLevel = candidates.filter { $0.url.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL }
        let pool = rootLevel.isEmpty ? candidates : rootLevel
        for preferred in ["main.tex", "thesis.tex", "paper.tex", "article.tex", "\(root.lastPathComponent).tex", "document.tex", "report.tex"] {
            if let m = pool.first(where: { $0.name.lowercased() == preferred.lowercased() }) { return m.url }
        }
        return pool.first?.url
    }
}

/// 使用 FSEvents 监听项目目录的变化。
final class DirectoryWatcher {
    private var stream: FSEventStreamRef?
    private let handler: ([String]) -> Void

    init(url: URL, handler: @escaping ([String]) -> Void) {
        self.handler = handler
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, numEvents, eventPaths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
            let cfArray = unsafeBitCast(eventPaths, to: NSArray.self)
            var paths: [String] = []
            for i in 0..<numEvents {
                if let p = cfArray[i] as? String { paths.append(p) }
            }
            watcher.handler(paths)
        }
        let flags = UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        stream = FSEventStreamCreate(kCFAllocatorDefault, callback, &context, [url.path] as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.25, flags)
        if let stream {
            FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
            FSEventStreamStart(stream)
        }
    }

    func stop() {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        stream = nil
    }

    deinit { stop() }
}
