import AppKit
import Observation
import TeXFlowCore

/// 一个打开的源文件（.tex / .bib / ...）。文本保存在 NSTextStorage 中，由编辑器直接编辑。
@Observable
@MainActor
final class SourceDocument {
    let url: URL
    @ObservationIgnored let textStorage = NSTextStorage()
    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored var lastKnownModificationDate: Date?
    @ObservationIgnored private(set) var encoding: String.Encoding = .utf8
    @ObservationIgnored private(set) var usesCRLF = false
    /// 正在由程序写入文本（例如从磁盘重新载入），此时不应标记为已修改
    @ObservationIgnored var isLoading = false

    var isDirty = false

    var language: SourceLanguage { SourceLanguage(pathExtension: url.pathExtension) }
    var name: String { url.lastPathComponent }
    var text: String { textStorage.string }

    init(url: URL) throws {
        self.url = url
        let content = try Self.read(url: url)
        self.encoding = content.encoding
        self.usesCRLF = content.text.contains("\r\n")
        let normalized = usesCRLF ? content.text.replacingOccurrences(of: "\r\n", with: "\n") : content.text
        isLoading = true
        textStorage.replaceCharacters(in: NSRange(location: 0, length: 0), with: normalized)
        isLoading = false
        lastKnownModificationDate = Self.modificationDate(of: url)
        undoManager.groupsByEvent = true
    }

    nonisolated static let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))

    nonisolated static func read(url: URL) throws -> (text: String, encoding: String.Encoding) {
        let data = try Data(contentsOf: url)
        if data.isEmpty { return ("", .utf8) }
        if let s = String(data: data, encoding: .utf8) { return (s, .utf8) }
        // 常见的中文旧编码
        if let s = String(data: data, encoding: gb18030) { return (s, gb18030) }
        if let s = String(data: data, encoding: .isoLatin1) { return (s, .isoLatin1) }
        return (String(decoding: data, as: UTF8.self), .utf8)
    }

    nonisolated static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    }

    func save() throws {
        var s = textStorage.string
        if usesCRLF { s = s.replacingOccurrences(of: "\n", with: "\r\n") }
        guard let data = s.data(using: encoding) ?? s.data(using: .utf8) else {
            throw NSError(domain: "TeXFlow", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法编码文件内容"])
        }
        try data.write(to: url, options: .atomic)
        lastKnownModificationDate = Self.modificationDate(of: url)
        isDirty = false
    }

    /// 文件在外部被修改时重新载入（保留选区位置）。
    func reloadFromDisk() throws {
        let content = try Self.read(url: url)
        var text = content.text
        usesCRLF = text.contains("\r\n")
        if usesCRLF { text = text.replacingOccurrences(of: "\r\n", with: "\n") }
        encoding = content.encoding
        if text != textStorage.string {
            isLoading = true
            textStorage.beginEditing()
            textStorage.replaceCharacters(in: NSRange(location: 0, length: textStorage.length), with: text)
            textStorage.endEditing()
            isLoading = false
            undoManager.removeAllActions()
        }
        lastKnownModificationDate = Self.modificationDate(of: url)
        isDirty = false
    }

    var changedOnDisk: Bool {
        guard let disk = Self.modificationDate(of: url), let known = lastKnownModificationDate else { return false }
        return disk.timeIntervalSince(known) > 0.5
    }
}
