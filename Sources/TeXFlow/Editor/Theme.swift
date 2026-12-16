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

    static let names: [(id: String, title: String)] = [
        ("default", "默认（Xcode 风格）"),
        ("github", "GitHub"),
        ("solarized", "Solarized"),
        ("nord", "Nord"),
    ]

    static func named(_ id: String) -> EditorTheme {
        switch id {
        case "github": return github
        case "solarized": return solarized
        case "nord": return nord
        default: return standard
        }
    }

    static let standard = EditorTheme(
        name: "default",
        background: .dynamic(0xFFFFFF, 0x1F1F24),
        foreground: .dynamic(0x1D1D1F, 0xDEDEE3),
        comment: .dynamic(0x8A8F98, 0x7F8C98),
        command: .dynamic(0x0F68A0, 0x6BB7F5),
        keyword: .dynamic(0xAD3DA4, 0xFC5FA3),
        section: .dynamic(0xAD3DA4, 0xFC5FA3),
        sectionTitle: .dynamic(0x1D1D1F, 0xFFFFFF),
        environment: .dynamic(0x996B00, 0xFDBE6D),
        math: .dynamic(0x1A7F37, 0x9EDB8C),
        mathCommand: .dynamic(0x0B7A75, 0x5DD8CB),
        mathDelimiter: .dynamic(0x1A7F37, 0x9EDB8C),
        brace: .dynamic(0x6E7781, 0x9A9AA5),
        special: .dynamic(0xC2410C, 0xFF8170),
        reference: .dynamic(0x6F42C1, 0xD0A8FF),
        verbatim: .dynamic(0x57606A, 0xB0B0BA),
        currentLine: .dynamic(0xF2F6FC, 0x2A2A31),
        selection: .dynamic(light: NSColor(hex: 0xB4D7FF), dark: NSColor(hex: 0x3F638B)),
        lineNumber: .dynamic(0xA8ADB4, 0x5E5E68),
        lineNumberActive: .dynamic(0x1D1D1F, 0xDEDEE3),
        gutter: .dynamic(0xFFFFFF, 0x1F1F24),
        bracketMatch: .dynamic(light: NSColor(hex: 0x34C759, alpha: 0.25), dark: NSColor(hex: 0x34C759, alpha: 0.30)),
        insertionPoint: .dynamic(0x1D1D1F, 0xFFFFFF)
    )

    static let github = EditorTheme(
        name: "github",
        background: .dynamic(0xFFFFFF, 0x0D1117),
        foreground: .dynamic(0x1F2328, 0xE6EDF3),
        comment: .dynamic(0x6E7781, 0x8B949E),
        command: .dynamic(0x0550AE, 0x79C0FF),
        keyword: .dynamic(0xCF222E, 0xFF7B72),
        section: .dynamic(0xCF222E, 0xFF7B72),
        sectionTitle: .dynamic(0x0A3069, 0xA5D6FF),
        environment: .dynamic(0x953800, 0xFFA657),
        math: .dynamic(0x116329, 0x7EE787),
        mathCommand: .dynamic(0x0550AE, 0x79C0FF),
        mathDelimiter: .dynamic(0x116329, 0x7EE787),
        brace: .dynamic(0x57606A, 0x8B949E),
        special: .dynamic(0xCF222E, 0xFF7B72),
        reference: .dynamic(0x8250DF, 0xD2A8FF),
        verbatim: .dynamic(0x57606A, 0xA5B1BD),
        currentLine: .dynamic(0xF6F8FA, 0x161B22),
        selection: .dynamic(light: NSColor(hex: 0xADD6FF), dark: NSColor(hex: 0x264F78)),
        lineNumber: .dynamic(0x8C959F, 0x484F58),
        lineNumberActive: .dynamic(0x1F2328, 0xE6EDF3),
        gutter: .dynamic(0xFFFFFF, 0x0D1117),
        bracketMatch: .dynamic(light: NSColor(hex: 0x4AC26B, alpha: 0.25), dark: NSColor(hex: 0x3FB950, alpha: 0.3)),
        insertionPoint: .dynamic(0x1F2328, 0xE6EDF3)
    )

    static let solarized = EditorTheme(
        name: "solarized",
        background: .dynamic(0xFDF6E3, 0x002B36),
        foreground: .dynamic(0x586E75, 0x93A1A1),
        comment: .dynamic(0x93A1A1, 0x586E75),
        command: .dynamic(0x268BD2, 0x268BD2),
        keyword: .dynamic(0x859900, 0x859900),
        section: .dynamic(0xCB4B16, 0xCB4B16),
        sectionTitle: .dynamic(0x073642, 0xEEE8D5),
        environment: .dynamic(0xB58900, 0xB58900),
        math: .dynamic(0x2AA198, 0x2AA198),
        mathCommand: .dynamic(0x6C71C4, 0x6C71C4),
        mathDelimiter: .dynamic(0x2AA198, 0x2AA198),
        brace: .dynamic(0x93A1A1, 0x657B83),
        special: .dynamic(0xDC322F, 0xDC322F),
        reference: .dynamic(0xD33682, 0xD33682),
        verbatim: .dynamic(0x657B83, 0x839496),
        currentLine: .dynamic(0xEEE8D5, 0x073642),
        selection: .dynamic(light: NSColor(hex: 0xE4DCC4), dark: NSColor(hex: 0x0E4553)),
        lineNumber: .dynamic(0x93A1A1, 0x586E75),
        lineNumberActive: .dynamic(0x586E75, 0x93A1A1),
        gutter: .dynamic(0xFDF6E3, 0x002B36),
        bracketMatch: .dynamic(light: NSColor(hex: 0x859900, alpha: 0.25), dark: NSColor(hex: 0x859900, alpha: 0.35)),
        insertionPoint: .dynamic(0x586E75, 0x93A1A1)
    )

    static let nord = EditorTheme(
        name: "nord",
        background: .dynamic(0xECEFF4, 0x2E3440),
        foreground: .dynamic(0x2E3440, 0xD8DEE9),
        comment: .dynamic(0x8F9BB0, 0x616E88),
        command: .dynamic(0x5E81AC, 0x81A1C1),
        keyword: .dynamic(0x8F5E95, 0xB48EAD),
        section: .dynamic(0xBF616A, 0xBF616A),
        sectionTitle: .dynamic(0x2E3440, 0xECEFF4),
        environment: .dynamic(0xA07B2E, 0xEBCB8B),
        math: .dynamic(0x4C7A3E, 0xA3BE8C),
        mathCommand: .dynamic(0x3B8C97, 0x88C0D0),
        mathDelimiter: .dynamic(0x4C7A3E, 0xA3BE8C),
        brace: .dynamic(0x7B88A1, 0x7B88A1),
        special: .dynamic(0xBF616A, 0xD08770),
        reference: .dynamic(0x8F5E95, 0xB48EAD),
        verbatim: .dynamic(0x5B6475, 0xA0A9B8),
        currentLine: .dynamic(0xE5E9F0, 0x3B4252),
        selection: .dynamic(light: NSColor(hex: 0xD8DEE9), dark: NSColor(hex: 0x434C5E)),
        lineNumber: .dynamic(0x9AA5B8, 0x4C566A),
        lineNumberActive: .dynamic(0x2E3440, 0xD8DEE9),
        gutter: .dynamic(0xECEFF4, 0x2E3440),
        bracketMatch: .dynamic(light: NSColor(hex: 0xA3BE8C, alpha: 0.35), dark: NSColor(hex: 0xA3BE8C, alpha: 0.3)),
        insertionPoint: .dynamic(0x2E3440, 0xD8DEE9)
    )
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
