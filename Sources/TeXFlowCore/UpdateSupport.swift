import Foundation
import CryptoKit

/// 版本号比较："1.10" 比 "1.9" 新，"1.0" 和 "1" 相同，开头的 v 会被忽略
public enum AppVersion {
    public static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let x = components(a), y = components(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0
            let r = i < y.count ? y[i] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        compare(candidate, current) == .orderedDescending
    }

    private static func components(_ s: String) -> [Int] {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.first == "v" || t.first == "V" { t.removeFirst() }
        return t.split(separator: ".").map { part in
            Int(part.prefix(while: \.isNumber)) ?? 0
        }
    }
}

/// 发布在 GitHub Releases 上的 update.json：TeXFlow 检查更新时读取它
public struct UpdateManifest: Codable, Equatable, Sendable {
    public var version: String
    public var build: String?
    public var minimumSystemVersion: String?
    /// 更新包（XYZ-TeXFlow.zip）的下载地址
    public var url: URL
    public var size: Int?
    /// 用作者私钥对整个 zip 文件做的 Ed25519 签名（base64）
    public var signature: String
    public var notes: String?

    public init(version: String, build: String?, minimumSystemVersion: String?, url: URL,
                size: Int?, signature: String, notes: String?) {
        self.version = version
        self.build = build
        self.minimumSystemVersion = minimumSystemVersion
        self.url = url
        self.size = size
        self.signature = signature
        self.notes = notes
    }

    public static func decode(_ data: Data) throws -> UpdateManifest {
        try JSONDecoder().decode(UpdateManifest.self, from: data)
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try e.encode(self)
    }
}

/// 更新包签名（Ed25519）：私钥只在作者电脑上，公钥写在 TeXFlow 的 Info.plist 里
public enum UpdateSignature {
    public enum Failure: Error { case badKey }

    public static func generatePrivateKey() -> String {
        Curve25519.Signing.PrivateKey().rawRepresentation.base64EncodedString()
    }

    public static func publicKey(fromPrivateKey privateKey: String) throws -> String {
        try key(privateKey).publicKey.rawRepresentation.base64EncodedString()
    }

    public static func sign(_ data: Data, privateKey: String) throws -> String {
        try key(privateKey).signature(for: data).base64EncodedString()
    }

    public static func isValid(_ signature: String, for data: Data, publicKey: String) -> Bool {
        guard let keyData = Data(base64Encoded: publicKey.trimmingCharacters(in: .whitespacesAndNewlines)),
              let sig = Data(base64Encoded: signature.trimmingCharacters(in: .whitespacesAndNewlines)),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else { return false }
        return key.isValidSignature(sig, for: data)
    }

    private static func key(_ base64: String) throws -> Curve25519.Signing.PrivateKey {
        guard let d = Data(base64Encoded: base64.trimmingCharacters(in: .whitespacesAndNewlines)),
              let k = try? Curve25519.Signing.PrivateKey(rawRepresentation: d) else { throw Failure.badKey }
        return k
    }
}

/// 更新说明：GitHub 的发布说明是 Markdown，窗口里只显示纯文本加行内格式
public enum ReleaseNotes {
    /// 标题变成粗体，列表符号换成“•”，去掉 HTML 注释和多余空行
    public static func plainText(_ markdown: String) -> String {
        var text = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        text = text.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
        var lines: [String] = []
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(raw).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                let title = line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                line = title.isEmpty ? "" : "**\(title)**"
            } else if line.hasPrefix("* ") || line.hasPrefix("- ") || line.hasPrefix("+ ") {
                line = "• " + line.dropFirst(2)
            }
            if line.isEmpty, lines.last?.isEmpty ?? true { continue }
            lines.append(line)
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }
}
