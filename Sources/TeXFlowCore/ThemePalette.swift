import Foundation

/// 编辑器主题里一种外观（浅色或深色）的全部颜色，用 0xRRGGBB 表示。
/// 放在核心模块里、不依赖 AppKit，这样可以在单元测试里检查对比度。
public struct ThemeColors: Equatable, Sendable {
    public var background: UInt32
    public var foreground: UInt32
    public var comment: UInt32
    public var command: UInt32
    public var keyword: UInt32
    public var section: UInt32
    public var sectionTitle: UInt32
    public var environment: UInt32
    public var math: UInt32
    public var mathCommand: UInt32
    public var mathDelimiter: UInt32
    public var brace: UInt32
    public var special: UInt32
    public var reference: UInt32
    public var verbatim: UInt32
    public var currentLine: UInt32
    public var selection: UInt32
    public var lineNumber: UInt32
    public var lineNumberActive: UInt32
    public var gutter: UInt32
    /// 匹配括号的底色，和 bracketMatchAlpha 一起使用
    public var bracketMatch: UInt32
    public var bracketMatchAlpha: Double
    public var insertionPoint: UInt32

    public init(background: UInt32, foreground: UInt32, comment: UInt32, command: UInt32,
                keyword: UInt32, section: UInt32, sectionTitle: UInt32, environment: UInt32,
                math: UInt32, mathCommand: UInt32, mathDelimiter: UInt32, brace: UInt32,
                special: UInt32, reference: UInt32, verbatim: UInt32, currentLine: UInt32,
                selection: UInt32, lineNumber: UInt32, lineNumberActive: UInt32, gutter: UInt32,
                bracketMatch: UInt32, bracketMatchAlpha: Double, insertionPoint: UInt32) {
        self.background = background
        self.foreground = foreground
        self.comment = comment
        self.command = command
        self.keyword = keyword
        self.section = section
        self.sectionTitle = sectionTitle
        self.environment = environment
        self.math = math
        self.mathCommand = mathCommand
        self.mathDelimiter = mathDelimiter
        self.brace = brace
        self.special = special
        self.reference = reference
        self.verbatim = verbatim
        self.currentLine = currentLine
        self.selection = selection
        self.lineNumber = lineNumber
        self.lineNumberActive = lineNumberActive
        self.gutter = gutter
        self.bracketMatch = bracketMatch
        self.bracketMatchAlpha = bracketMatchAlpha
        self.insertionPoint = insertionPoint
    }

    /// 语法着色用到的颜色（不含注释和括号，它们本来就该淡一些）
    public var syntaxColors: [UInt32] {
        [command, keyword, section, sectionTitle, environment, math, mathCommand, mathDelimiter,
         special, reference, verbatim]
    }
}

/// 一个编辑器主题：浅色、深色各一套，跟随系统（或设置里选的）外观切换。
public struct ThemePalette: Identifiable, Sendable {
    /// 存进设置里的名字，发布后不要改
    public let id: String
    public let title: String
    /// 浅色 / 深色两套的名字，或来历
    public let detail: String
    public let light: ThemeColors
    public let dark: ThemeColors

    public func colors(dark isDark: Bool) -> ThemeColors { isDark ? dark : light }

    /// 设置里列出的顺序
    public static let all: [ThemePalette] = [standard, github, solarized, nord, catppuccin, tokyonight, gruvbox, rosepine, one, xuan, celadon]

    /// 找不到时（比如设置里存着已经删掉的主题）用默认主题
    public static func named(_ id: String) -> ThemePalette {
        all.first { $0.id == id } ?? standard
    }

    // 配色来源：GitHub Primer、Solarized、Nord、Catppuccin、Tokyo Night、Gruvbox、Rosé Pine、Atom One 均为 MIT 许可的公开配色；
    // 个别颜色为了在浅色背景上看得清稍微调深了一点。“宣纸 · 墨夜”和“青瓷”是 XYZ TeXFlow 自己的配色。

    public static let standard = ThemePalette(
        id: "default", title: "默认", detail: "Xcode 风格",
        light: ThemeColors(
            background: 0xFFFFFF, foreground: 0x1D1D1F, comment: 0x8A8F98, command: 0x0F68A0,
            keyword: 0xAD3DA4, section: 0xAD3DA4, sectionTitle: 0x1D1D1F, environment: 0x996B00,
            math: 0x1A7F37, mathCommand: 0x0B7A75, mathDelimiter: 0x1A7F37, brace: 0x6E7781,
            special: 0xC2410C, reference: 0x6F42C1, verbatim: 0x57606A, currentLine: 0xF2F6FC,
            selection: 0xB4D7FF, lineNumber: 0xA8ADB4, lineNumberActive: 0x1D1D1F, gutter: 0xFFFFFF,
            bracketMatch: 0x34C759, bracketMatchAlpha: 0.25, insertionPoint: 0x1D1D1F
        ),
        dark: ThemeColors(
            background: 0x1F1F24, foreground: 0xDEDEE3, comment: 0x7F8C98, command: 0x6BB7F5,
            keyword: 0xFC5FA3, section: 0xFC5FA3, sectionTitle: 0xFFFFFF, environment: 0xFDBE6D,
            math: 0x9EDB8C, mathCommand: 0x5DD8CB, mathDelimiter: 0x9EDB8C, brace: 0x9A9AA5,
            special: 0xFF8170, reference: 0xD0A8FF, verbatim: 0xB0B0BA, currentLine: 0x2A2A31,
            selection: 0x3F638B, lineNumber: 0x5E5E68, lineNumberActive: 0xDEDEE3, gutter: 0x1F1F24,
            bracketMatch: 0x34C759, bracketMatchAlpha: 0.3, insertionPoint: 0xFFFFFF
        )
    )

    public static let github = ThemePalette(
        id: "github", title: "GitHub", detail: "Light / Dark",
        light: ThemeColors(
            background: 0xFFFFFF, foreground: 0x1F2328, comment: 0x6E7781, command: 0x0550AE,
            keyword: 0xCF222E, section: 0xCF222E, sectionTitle: 0x0A3069, environment: 0x953800,
            math: 0x116329, mathCommand: 0x0550AE, mathDelimiter: 0x116329, brace: 0x57606A,
            special: 0xCF222E, reference: 0x8250DF, verbatim: 0x57606A, currentLine: 0xF6F8FA,
            selection: 0xADD6FF, lineNumber: 0x8C959F, lineNumberActive: 0x1F2328, gutter: 0xFFFFFF,
            bracketMatch: 0x4AC26B, bracketMatchAlpha: 0.25, insertionPoint: 0x1F2328
        ),
        dark: ThemeColors(
            background: 0x0D1117, foreground: 0xE6EDF3, comment: 0x8B949E, command: 0x79C0FF,
            keyword: 0xFF7B72, section: 0xFF7B72, sectionTitle: 0xA5D6FF, environment: 0xFFA657,
            math: 0x7EE787, mathCommand: 0x79C0FF, mathDelimiter: 0x7EE787, brace: 0x8B949E,
            special: 0xFF7B72, reference: 0xD2A8FF, verbatim: 0xA5B1BD, currentLine: 0x161B22,
            selection: 0x264F78, lineNumber: 0x484F58, lineNumberActive: 0xE6EDF3, gutter: 0x0D1117,
            bracketMatch: 0x3FB950, bracketMatchAlpha: 0.3, insertionPoint: 0xE6EDF3
        )
    )

    public static let solarized = ThemePalette(
        id: "solarized", title: "Solarized", detail: "Light / Dark",
        light: ThemeColors(
            background: 0xFDF6E3, foreground: 0x586E75, comment: 0x93A1A1, command: 0x268BD2,
            keyword: 0x859900, section: 0xCB4B16, sectionTitle: 0x073642, environment: 0xB58900,
            math: 0x2AA198, mathCommand: 0x6C71C4, mathDelimiter: 0x2AA198, brace: 0x93A1A1,
            special: 0xDC322F, reference: 0xD33682, verbatim: 0x657B83, currentLine: 0xEEE8D5,
            selection: 0xE4DCC4, lineNumber: 0x93A1A1, lineNumberActive: 0x586E75, gutter: 0xFDF6E3,
            bracketMatch: 0x859900, bracketMatchAlpha: 0.25, insertionPoint: 0x586E75
        ),
        dark: ThemeColors(
            background: 0x002B36, foreground: 0x93A1A1, comment: 0x586E75, command: 0x268BD2,
            keyword: 0x859900, section: 0xCB4B16, sectionTitle: 0xEEE8D5, environment: 0xB58900,
            math: 0x2AA198, mathCommand: 0x6C71C4, mathDelimiter: 0x2AA198, brace: 0x657B83,
            special: 0xDC322F, reference: 0xD33682, verbatim: 0x839496, currentLine: 0x073642,
            selection: 0x0E4553, lineNumber: 0x586E75, lineNumberActive: 0x93A1A1, gutter: 0x002B36,
            bracketMatch: 0x859900, bracketMatchAlpha: 0.35, insertionPoint: 0x93A1A1
        )
    )

    public static let nord = ThemePalette(
        id: "nord", title: "Nord", detail: "Snow Storm / Polar Night",
        light: ThemeColors(
            background: 0xECEFF4, foreground: 0x2E3440, comment: 0x8F9BB0, command: 0x5E81AC,
            keyword: 0x8F5E95, section: 0xBF616A, sectionTitle: 0x2E3440, environment: 0xA07B2E,
            math: 0x4C7A3E, mathCommand: 0x3B8C97, mathDelimiter: 0x4C7A3E, brace: 0x7B88A1,
            special: 0xBF616A, reference: 0x8F5E95, verbatim: 0x5B6475, currentLine: 0xE5E9F0,
            selection: 0xD8DEE9, lineNumber: 0x9AA5B8, lineNumberActive: 0x2E3440, gutter: 0xECEFF4,
            bracketMatch: 0xA3BE8C, bracketMatchAlpha: 0.35, insertionPoint: 0x2E3440
        ),
        dark: ThemeColors(
            background: 0x2E3440, foreground: 0xD8DEE9, comment: 0x616E88, command: 0x81A1C1,
            keyword: 0xB48EAD, section: 0xBF616A, sectionTitle: 0xECEFF4, environment: 0xEBCB8B,
            math: 0xA3BE8C, mathCommand: 0x88C0D0, mathDelimiter: 0xA3BE8C, brace: 0x7B88A1,
            special: 0xD08770, reference: 0xB48EAD, verbatim: 0xA0A9B8, currentLine: 0x3B4252,
            selection: 0x434C5E, lineNumber: 0x4C566A, lineNumberActive: 0xD8DEE9, gutter: 0x2E3440,
            bracketMatch: 0xA3BE8C, bracketMatchAlpha: 0.3, insertionPoint: 0xD8DEE9
        )
    )

    public static let catppuccin = ThemePalette(
        id: "catppuccin", title: "Catppuccin", detail: "Latte / Mocha",
        light: ThemeColors(
            background: 0xEFF1F5, foreground: 0x4C4F69, comment: 0x8C8FA1, command: 0x1E66F5,
            keyword: 0x8839EF, section: 0xD20F39, sectionTitle: 0x4C4F69, environment: 0xC6560A,
            math: 0x389726, mathCommand: 0x137B80, mathDelimiter: 0x389726, brace: 0x6C6F85,
            special: 0xE64553, reference: 0xB4479E, verbatim: 0x6C6F85, currentLine: 0xE6E9EF,
            selection: 0xCCD0DA, lineNumber: 0x9CA0B0, lineNumberActive: 0x7287FD, gutter: 0xEFF1F5,
            bracketMatch: 0x40A02B, bracketMatchAlpha: 0.25, insertionPoint: 0xDC8A78
        ),
        dark: ThemeColors(
            background: 0x1E1E2E, foreground: 0xCDD6F4, comment: 0x7F849C, command: 0x89B4FA,
            keyword: 0xCBA6F7, section: 0xF38BA8, sectionTitle: 0xCDD6F4, environment: 0xFAB387,
            math: 0xA6E3A1, mathCommand: 0x94E2D5, mathDelimiter: 0xA6E3A1, brace: 0x9399B2,
            special: 0xEBA0AC, reference: 0xF5C2E7, verbatim: 0xA6ADC8, currentLine: 0x2A2B3C,
            selection: 0x45475A, lineNumber: 0x6C7086, lineNumberActive: 0xB4BEFE, gutter: 0x1E1E2E,
            bracketMatch: 0xA6E3A1, bracketMatchAlpha: 0.25, insertionPoint: 0xF5E0DC
        )
    )

    public static let tokyonight = ThemePalette(
        id: "tokyonight", title: "Tokyo Night", detail: "Day / Night",
        light: ThemeColors(
            background: 0xE1E2E7, foreground: 0x3760BF, comment: 0x7A82AB, command: 0x2E6BD9,
            keyword: 0x8A47E6, section: 0xD1214F, sectionTitle: 0x343B58, environment: 0x9A5000,
            math: 0x4F6A33, mathCommand: 0x006A8E, mathDelimiter: 0x4F6A33, brace: 0x6172B0,
            special: 0xB15C00, reference: 0x7847BD, verbatim: 0x5A6797, currentLine: 0xD4D6E2,
            selection: 0xB7C1E3, lineNumber: 0xA1A7C4, lineNumberActive: 0x3760BF, gutter: 0xE1E2E7,
            bracketMatch: 0x587539, bracketMatchAlpha: 0.25, insertionPoint: 0x3760BF
        ),
        dark: ThemeColors(
            background: 0x1A1B26, foreground: 0xC0CAF5, comment: 0x6B75A0, command: 0x7AA2F7,
            keyword: 0xBB9AF7, section: 0xF7768E, sectionTitle: 0xC0CAF5, environment: 0xFF9E64,
            math: 0x9ECE6A, mathCommand: 0x7DCFFF, mathDelimiter: 0x9ECE6A, brace: 0x737AA2,
            special: 0xE0AF68, reference: 0x73DACA, verbatim: 0xA9B1D6, currentLine: 0x232433,
            selection: 0x33467C, lineNumber: 0x3B4261, lineNumberActive: 0x737AA2, gutter: 0x1A1B26,
            bracketMatch: 0x9ECE6A, bracketMatchAlpha: 0.25, insertionPoint: 0xC0CAF5
        )
    )

    public static let gruvbox = ThemePalette(
        id: "gruvbox", title: "Gruvbox", detail: "Light / Dark",
        light: ThemeColors(
            background: 0xFBF1C7, foreground: 0x3C3836, comment: 0x928374, command: 0x076678,
            keyword: 0x9D0006, section: 0x9D0006, sectionTitle: 0xAF3A03, environment: 0xB57614,
            math: 0x79740E, mathCommand: 0x427B58, mathDelimiter: 0x79740E, brace: 0x7C6F64,
            special: 0xAF3A03, reference: 0x8F3F71, verbatim: 0x665C54, currentLine: 0xF2E5BC,
            selection: 0xEBDBB2, lineNumber: 0xBDAE93, lineNumberActive: 0x3C3836, gutter: 0xFBF1C7,
            bracketMatch: 0x79740E, bracketMatchAlpha: 0.25, insertionPoint: 0x3C3836
        ),
        dark: ThemeColors(
            background: 0x282828, foreground: 0xEBDBB2, comment: 0x928374, command: 0x83A598,
            keyword: 0xFB4934, section: 0xFB4934, sectionTitle: 0xFE8019, environment: 0xFABD2F,
            math: 0xB8BB26, mathCommand: 0x8EC07C, mathDelimiter: 0xB8BB26, brace: 0xA89984,
            special: 0xFE8019, reference: 0xD3869B, verbatim: 0xBDAE93, currentLine: 0x32302F,
            selection: 0x504945, lineNumber: 0x7C6F64, lineNumberActive: 0xEBDBB2, gutter: 0x282828,
            bracketMatch: 0xB8BB26, bracketMatchAlpha: 0.25, insertionPoint: 0xEBDBB2
        )
    )

    public static let rosepine = ThemePalette(
        id: "rosepine", title: "Rosé Pine", detail: "Dawn / Main",
        light: ThemeColors(
            background: 0xFAF4ED, foreground: 0x575279, comment: 0x9893A5, command: 0x286983,
            keyword: 0x907AA9, section: 0xB4637A, sectionTitle: 0x575279, environment: 0xB26E1B,
            math: 0x3E7A86, mathCommand: 0x286983, mathDelimiter: 0x3E7A86, brace: 0x797593,
            special: 0xB4637A, reference: 0x907AA9, verbatim: 0x797593, currentLine: 0xF4EDE8,
            selection: 0xDFDAD9, lineNumber: 0xB5B0BF, lineNumberActive: 0x575279, gutter: 0xFAF4ED,
            bracketMatch: 0x56949F, bracketMatchAlpha: 0.25, insertionPoint: 0xD7827E
        ),
        dark: ThemeColors(
            background: 0x191724, foreground: 0xE0DEF4, comment: 0x6E6A86, command: 0x9CCFD8,
            keyword: 0xC4A7E7, section: 0xEB6F92, sectionTitle: 0xEBBCBA, environment: 0xF6C177,
            math: 0xEBBCBA, mathCommand: 0x9CCFD8, mathDelimiter: 0xEBBCBA, brace: 0x908CAA,
            special: 0xEB6F92, reference: 0xC4A7E7, verbatim: 0x908CAA, currentLine: 0x21202E,
            selection: 0x403D52, lineNumber: 0x524F67, lineNumberActive: 0xE0DEF4, gutter: 0x191724,
            bracketMatch: 0x9CCFD8, bracketMatchAlpha: 0.25, insertionPoint: 0xEBBCBA
        )
    )

    public static let one = ThemePalette(
        id: "one", title: "One", detail: "Light / Dark",
        light: ThemeColors(
            background: 0xFAFAFA, foreground: 0x383A42, comment: 0x9D9DA4, command: 0x4078F2,
            keyword: 0xA626A4, section: 0xE45649, sectionTitle: 0x986801, environment: 0xA46A00,
            math: 0x50A14F, mathCommand: 0x0184BC, mathDelimiter: 0x50A14F, brace: 0x696C77,
            special: 0xCA1243, reference: 0xA626A4, verbatim: 0x696C77, currentLine: 0xF0F0F1,
            selection: 0xE5E5E6, lineNumber: 0xA0A1A7, lineNumberActive: 0x383A42, gutter: 0xFAFAFA,
            bracketMatch: 0x50A14F, bracketMatchAlpha: 0.25, insertionPoint: 0x526FFF
        ),
        dark: ThemeColors(
            background: 0x282C34, foreground: 0xABB2BF, comment: 0x7F848E, command: 0x61AFEF,
            keyword: 0xC678DD, section: 0xE06C75, sectionTitle: 0xE5C07B, environment: 0xD19A66,
            math: 0x98C379, mathCommand: 0x56B6C2, mathDelimiter: 0x98C379, brace: 0x8B919C,
            special: 0xE06C75, reference: 0xC678DD, verbatim: 0x9DA5B4, currentLine: 0x2C313C,
            selection: 0x3E4451, lineNumber: 0x4B5263, lineNumberActive: 0xABB2BF, gutter: 0x282C34,
            bracketMatch: 0x98C379, bracketMatchAlpha: 0.25, insertionPoint: 0x528BFF
        )
    )

    public static let xuan = ThemePalette(
        id: "xuan", title: "宣纸 · 墨夜", detail: "XYZ 原创",
        light: ThemeColors(
            background: 0xF7F3EA, foreground: 0x2E2A26, comment: 0x968C7C, command: 0x2C5D87,
            keyword: 0xA8342A, section: 0xA8342A, sectionTitle: 0x2E2A26, environment: 0x8C5A26,
            math: 0x3A7046, mathCommand: 0x1E6A7A, mathDelimiter: 0x3A7046, brace: 0x8A7B6A,
            special: 0xB8452F, reference: 0x7A5285, verbatim: 0x5E564C, currentLine: 0xF0EADC,
            selection: 0xE3D9C3, lineNumber: 0xBDB3A2, lineNumberActive: 0x2E2A26, gutter: 0xF7F3EA,
            bracketMatch: 0x3A7046, bracketMatchAlpha: 0.22, insertionPoint: 0xB8392B
        ),
        dark: ThemeColors(
            background: 0x1F1D1A, foreground: 0xE6DFD1, comment: 0x8A8274, command: 0x86ADD4,
            keyword: 0xE58A6F, section: 0xE58A6F, sectionTitle: 0xF3EDE2, environment: 0xD9A766,
            math: 0xA3C98F, mathCommand: 0x74C3C6, mathDelimiter: 0xA3C98F, brace: 0xA0968A,
            special: 0xE58A6F, reference: 0xC7A9D9, verbatim: 0xB8AF9F, currentLine: 0x29261F,
            selection: 0x433D33, lineNumber: 0x5E574C, lineNumberActive: 0xE6DFD1, gutter: 0x1F1D1A,
            bracketMatch: 0xA3C98F, bracketMatchAlpha: 0.25, insertionPoint: 0xE58A6F
        )
    )

    public static let celadon = ThemePalette(
        id: "celadon", title: "青瓷", detail: "XYZ 原创",
        light: ThemeColors(
            background: 0xEEF4F0, foreground: 0x24332D, comment: 0x82918A, command: 0x2B6876,
            keyword: 0x8A4468, section: 0xA6463A, sectionTitle: 0x1D4D3F, environment: 0x85661C,
            math: 0x3A7A4A, mathCommand: 0x1A7480, mathDelimiter: 0x3A7A4A, brace: 0x74857C,
            special: 0xA6463A, reference: 0x635498, verbatim: 0x52635B, currentLine: 0xE3ECE6,
            selection: 0xC9DDD2, lineNumber: 0xA3B2A9, lineNumberActive: 0x24332D, gutter: 0xEEF4F0,
            bracketMatch: 0x3A7A4A, bracketMatchAlpha: 0.22, insertionPoint: 0x2B6876
        ),
        dark: ThemeColors(
            background: 0x17211E, foreground: 0xD5E3DB, comment: 0x6F857B, command: 0x7CC3C9,
            keyword: 0xD8A0C3, section: 0xE8907F, sectionTitle: 0xBFE7D3, environment: 0xE0C07A,
            math: 0x9BD3A6, mathCommand: 0x6FD0CC, mathDelimiter: 0x9BD3A6, brace: 0x82968D,
            special: 0xE8907F, reference: 0xB5A8E8, verbatim: 0xA6B8AF, currentLine: 0x1E2A26,
            selection: 0x2E4740, lineNumber: 0x4A5C55, lineNumberActive: 0xD5E3DB, gutter: 0x17211E,
            bracketMatch: 0x9BD3A6, bracketMatchAlpha: 0.25, insertionPoint: 0x7CC3C9
        )
    )
}

/// 按 WCAG 2 的定义计算颜色的相对亮度和对比度
public enum ColorContrast {
    public static func luminance(_ hex: UInt32) -> Double {
        func channel(_ v: UInt32) -> Double {
            let c = Double(v) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel((hex >> 16) & 0xFF) + 0.7152 * channel((hex >> 8) & 0xFF) + 0.0722 * channel(hex & 0xFF)
    }

    /// 1（完全相同）到 21（黑白）
    public static func ratio(_ a: UInt32, _ b: UInt32) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }
}
