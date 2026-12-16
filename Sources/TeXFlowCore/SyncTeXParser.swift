import Foundation

/// `synctex view` 返回的一个盒子（单位：bp，原点在页面左上角）。
public struct SyncTeXBox: Equatable, Sendable {
    public var page: Int
    public var x: Double
    public var y: Double
    public var h: Double
    public var v: Double
    public var width: Double
    public var height: Double

    public init(page: Int, x: Double, y: Double, h: Double, v: Double, width: Double, height: Double) {
        self.page = page; self.x = x; self.y = y; self.h = h; self.v = v; self.width = width; self.height = height
    }
}

/// `synctex edit` 返回的源码位置。
public struct SyncTeXSourceLocation: Equatable, Sendable {
    public var file: String
    public var line: Int
    public var column: Int

    public init(file: String, line: Int, column: Int) {
        self.file = file; self.line = line; self.column = column
    }
}

public enum SyncTeXOutputParser {
    public static func parseView(_ output: String) -> [SyncTeXBox] {
        var boxes: [SyncTeXBox] = []
        var cur: [String: Double] = [:]
        var page: Int?

        func flush() {
            if let p = page, let h = cur["h"], let v = cur["v"] {
                boxes.append(SyncTeXBox(page: p, x: cur["x"] ?? h, y: cur["y"] ?? v, h: h, v: v,
                                        width: cur["W"] ?? 0, height: cur["H"] ?? 0))
            }
            cur = [:]
            page = nil
        }

        for raw in output.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[line.startIndex..<colon])
            let value = String(line[line.index(after: colon)...])
            switch key {
            case "Page":
                flush()
                page = Int(value)
            case "x", "y", "h", "v", "W", "H":
                cur[key] = Double(value)
            case "SyncTeX result end":
                break
            default:
                break
            }
        }
        flush()
        return boxes
    }

    public static func parseEdit(_ output: String) -> SyncTeXSourceLocation? {
        var file: String?
        var line: Int?
        var column = -1
        for raw in output.split(separator: "\n") {
            let s = String(raw)
            if s.hasPrefix("Input:") {
                file = String(s.dropFirst("Input:".count))
            } else if s.hasPrefix("Line:") {
                line = Int(s.dropFirst("Line:".count))
            } else if s.hasPrefix("Column:") {
                column = Int(s.dropFirst("Column:".count)) ?? -1
            }
            if file != nil && line != nil && s.hasPrefix("Column:") { break }
        }
        guard let f = file, let l = line else { return nil }
        return SyncTeXSourceLocation(file: f, line: l, column: column)
    }
}
