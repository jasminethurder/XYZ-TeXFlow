import Foundation

/// 检测运行环境时用：解析 TeX、Codex 命令行的版本输出，判断安装来源
public enum ToolVersion {
    /// `pdflatex --version` 的第一行，例如 "pdfTeX 3.14…-1.40.29 (TeX Live 2026)" → "TeX Live 2026"；
    /// "(TeX Live 2024/Homebrew)" → "TeX Live 2024（Homebrew）"
    public static func texDistribution(_ output: String) -> String? {
        guard let first = output.split(whereSeparator: \.isNewline).first else { return nil }
        let line = String(first)
        guard let open = line.range(of: "(", options: .backwards),
              let close = line.range(of: ")", options: .backwards),
              open.upperBound <= close.lowerBound else { return nil }
        let inside = line[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespaces)
        guard inside.range(of: "TeX Live|MiKTeX|MacTeX", options: .regularExpression) != nil else { return nil }
        let parts = inside.split(separator: "/", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 2, !parts[1].isEmpty { return "\(parts[0])（\(parts[1])）" }
        return inside
    }

    /// `latexmk -v`："Latexmk, John Collins, 9 March 2026. Version 4.88" → "4.88"
    public static func latexmkVersion(_ output: String) -> String? {
        guard let r = output.range(of: #"Version\s+[0-9][0-9A-Za-z.\-]*"#, options: .regularExpression) else { return nil }
        return output[r].split(whereSeparator: \.isWhitespace).last.map(String.init)
    }

    /// `codex --version`："codex-cli 0.177.4" → "0.177.4"
    public static func codexVersion(_ output: String) -> String? {
        for line in output.split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: \.isWhitespace)
            guard let first = words.first, first.lowercased().hasPrefix("codex"),
                  let last = words.last, words.count >= 2, last.first?.isNumber == true else { continue }
            return String(last)
        }
        return nil
    }

    /// 缺少某个命令时，用 tlmgr 安装的包名
    public static func tlmgrPackage(forCommand command: String) -> String {
        switch command {
        case "pdflatex", "lualatex": return "latex-bin"
        case "xelatex": return "xetex"
        default: return command
        }
    }

    /// 按顺序去重后的 tlmgr 包名
    public static func tlmgrPackages(forCommands commands: [String]) -> [String] {
        var seen = Set<String>()
        return commands.map(tlmgrPackage(forCommand:)).filter { seen.insert($0).inserted }
    }

    /// codex 是从哪里装的（显示在路径后面）
    public static func codexSource(path: String) -> String? {
        if path.contains("/ChatGPT.app/") { return "ChatGPT 桌面版自带" }
        if path.contains("/Codex.app/") { return "Codex 桌面版自带" }
        if path.contains("/.nvm/") || path.contains("/fnm/") || path.contains("/.volta/")
            || path.contains("/mise/") || path.contains("/.asdf/") || path.contains("/pnpm")
            || path.contains("/.npm-global/") { return "npm" }
        if path.hasPrefix("/opt/homebrew/") || path.contains("/Caskroom/") { return "Homebrew" }
        if path.hasPrefix("/opt/local/") { return "MacPorts" }
        return nil
    }

    /// TeX 是哪种发行版（找不到版本号时用）
    public static func texSource(path: String) -> String? {
        if path.contains("TinyTeX") { return "TinyTeX" }
        if path.hasPrefix("/Library/TeX/") || path.hasPrefix("/usr/local/texlive/") { return "TeX Live" }
        if path.hasPrefix("/opt/homebrew/") { return "Homebrew" }
        if path.hasPrefix("/opt/local/") { return "MacPorts" }
        return nil
    }

    /// 放进终端命令里的路径：有空格等特殊字符时加引号
    public static func shellQuoted(_ s: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-+~")
        if s.unicodeScalars.allSatisfy({ safe.contains($0) }) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
