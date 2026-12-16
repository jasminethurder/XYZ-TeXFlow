import AppKit
import TeXFlowCore

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: alpha)
    }

    /// 随系统外观自动切换的颜色
    static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    static func dynamic(_ light: UInt32, _ dark: UInt32, alpha: CGFloat = 1) -> NSColor {
        dynamic(light: NSColor(hex: light, alpha: alpha), dark: NSColor(hex: dark, alpha: alpha))
    }
}

/// 编辑器配色。所有颜色都是动态颜色，跟随浅色/深色外观。
/// 颜色数据在 TeXFlowCore 的 ThemePalette 里，这里只负责变成 NSColor。
struct EditorTheme {
    var name: String
    var background: NSColor
    var foreground: NSColor
    var comment: NSColor
    var command: NSColor
    var keyword: NSColor
    var section: NSColor
    var sectionTitle: NSColor
    var environment: NSColor
    var math: NSColor
    var mathCommand: NSColor
    var mathDelimiter: NSColor
    var brace: NSColor
    var special: NSColor
    var reference: NSColor
    var verbatim: NSColor
    var currentLine: NSColor
    var selection: NSColor
    var lineNumber: NSColor
    var lineNumberActive: NSColor
    var gutter: NSColor
    var bracketMatch: NSColor
    var insertionPoint: NSColor

    init(palette p: ThemePalette) {
        func c(_ key: KeyPath<ThemeColors, UInt32>) -> NSColor {
            .dynamic(p.light[keyPath: key], p.dark[keyPath: key])
        }
        name = p.id
        background = c(\.background)
        foreground = c(\.foreground)
        comment = c(\.comment)
        command = c(\.command)
        keyword = c(\.keyword)
        section = c(\.section)
        sectionTitle = c(\.sectionTitle)
        environment = c(\.environment)
        math = c(\.math)
        mathCommand = c(\.mathCommand)
        mathDelimiter = c(\.mathDelimiter)
        brace = c(\.brace)
        special = c(\.special)
        reference = c(\.reference)
        verbatim = c(\.verbatim)
        currentLine = c(\.currentLine)
        selection = c(\.selection)
        lineNumber = c(\.lineNumber)
        lineNumberActive = c(\.lineNumberActive)
        gutter = c(\.gutter)
        bracketMatch = .dynamic(light: NSColor(hex: p.light.bracketMatch, alpha: p.light.bracketMatchAlpha),
                                dark: NSColor(hex: p.dark.bracketMatch, alpha: p.dark.bracketMatchAlpha))
        insertionPoint = c(\.insertionPoint)
    }

    func color(for kind: TokenKind) -> NSColor {
        switch kind {
        case .command: return command
        case .keyword: return keyword
        case .section: return section
        case .sectionTitle: return sectionTitle
        case .environment: return environment
        case .comment: return comment
        case .mathDelimiter: return mathDelimiter
        case .math: return math
        case .mathCommand: return mathCommand
        case .brace: return brace
        case .special: return special
        case .reference: return reference
        case .verbatim: return verbatim
        case .bibEntryType: return keyword
        case .bibKey: return reference
        case .bibField: return command
        }
    }

    static let standard = EditorTheme(palette: .standard)

    private static let all: [String: EditorTheme] = Dictionary(
        uniqueKeysWithValues: ThemePalette.all.map { ($0.id, EditorTheme(palette: $0)) })

    /// 设置里存的主题名；找不到时用默认主题
    static func named(_ id: String) -> EditorTheme { all[id] ?? standard }
}

extension IssueSeverity {
    var color: NSColor {
        switch self {
        case .error: return .systemRed
        case .warning: return .systemOrange
        case .badBox: return .systemGray
        case .info: return .systemBlue
        }
    }

    var symbolName: String {
        switch self {
        case .error: return "xmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .badBox: return "rectangle.badge.xmark"
        case .info: return "info.circle.fill"
        }
    }

    var title: String {
        switch self {
        case .error: return "错误"
        case .warning: return "警告"
        case .badBox: return "排版盒子"
        case .info: return "提示"
        }
    }
}
