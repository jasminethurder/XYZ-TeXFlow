import AppKit
import SwiftUI
import TeXFlowCore

extension Notification.Name {
    /// 检测完 TeX / Codex 之后发出，让打开着的窗口重新查找
    static let texflowToolsChanged = Notification.Name("TeXFlowToolsChanged")
}

/// 登录 shell 里的 PATH（从访达打开的程序拿不到用户在 .zprofile 等文件里加的路径）
enum LoginShell {
    nonisolated static func path() -> String? {
        let marker = "__TEXFLOW_PATH__"
        guard let r = ToolProbe.run("/bin/zsh", ["-lc", "printf '\(marker)%s' \"$PATH\""], timeout: 3),
              r.status == 0, let range = r.output.range(of: marker) else { return nil }
        let s = r.output[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}

/// 运行一个命令行工具并取回输出（只用于很短的输出，例如 --version）
enum ToolProbe {
    nonisolated static func run(_ executable: String, _ arguments: [String],
                                environment: [String: String]? = nil,
                                timeout: TimeInterval = 8) -> (status: Int32, output: String)? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        if let environment { p.environment = environment }
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        if p.isRunning { p.terminate(); return (-2, "超时（\(Int(timeout)) 秒没有响应）") }
        let s = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (p.terminationStatus, s.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

/// 一项检测的结果
struct ToolReport: Equatable, Sendable {
    enum Level: Sendable { case ok, warning, missing, optional }
    var level: Level
    var headline: String
    var path: String?
    var source: String?
    var notes: [String] = []
    /// 可以拷贝到终端运行的命令
    var commands: [String] = []
    var linkTitle: String?
    var link: URL?
    /// 找到的其他安装位置（可以改用）
    var alternatives: [String] = []
}

/// 实际的检测工作（在后台线程运行）
enum EnvironmentProbe {
    private static let texTools: [(String, String)] = [
        ("pdflatex", "编译英文文档"),
        ("xelatex", "中文文档（ctex）和自定义字体常用"),
        ("lualatex", "部分模板需要"),
        ("bibtex", "参考文献"),
        ("biber", "biblatex 参考文献"),
        ("synctex", "源码与 PDF 互相定位"),
    ]

    nonisolated static func checkTeX(custom: String, shellPATH: String?) -> ToolReport {
        let fm = FileManager.default
        func has(_ dir: String, _ tool: String) -> Bool {
            fm.isExecutableFile(atPath: (dir as NSString).appendingPathComponent(tool))
        }
        let candidates = TeXToolchain.candidateDirectories(custom: custom)
        let shellDirs = (shellPATH ?? "").split(separator: ":").map(String.init)
        // 和编译时的查找顺序一致
        let inUse = candidates.first { has($0, "latexmk") }
        let alternatives = uniqueInstalls((candidates + shellDirs).filter { has($0, "latexmk") }, excluding: inUse)

        var notes: [String] = []
        let customDir = (custom.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        if !customDir.isEmpty, !has(customDir, "latexmk") {
            let what = fm.fileExists(atPath: customDir) ? "里面没有 latexmk" : "不存在"
            notes.append("你在“设置 → 编译”里填的路径 \(customDir.abbreviatingHome) \(what)，已改用自动找到的位置。")
        }

        guard let bin = inUse else {
            if let partial = (candidates + shellDirs).first(where: { has($0, "pdflatex") }) {
                notes.append("找到了 TeX，但缺少 XYZ TeXFlow 用来编译的 latexmk。在终端运行下面的命令安装，装好后再点“检测”。")
                return ToolReport(level: .warning, headline: "缺少 latexmk", path: partial,
                                  source: ToolVersion.texSource(path: partial), notes: notes,
                                  commands: tlmgrCommand(bin: partial, packages: ["latexmk"]).map { [$0] } ?? [],
                                  alternatives: alternatives)
            }
            if !alternatives.isEmpty {
                notes.append("在下面的位置找到了 TeX，但 XYZ TeXFlow 默认不会去那里找。点“使用”即可。")
                return ToolReport(level: .warning, headline: "需要指定位置", notes: notes, alternatives: alternatives)
            }
            notes.append("XYZ TeXFlow 需要 TeX 发行版才能编译。推荐安装 MacTeX（内容最全，约 6 GB）；想省空间可以装 BasicTeX，缺少的组件再用 tlmgr 补装。")
            notes.append("装好后点“检测”，不用重新打开 XYZ TeXFlow。")
            return ToolReport(level: .missing, headline: "未找到 TeX", notes: notes,
                              linkTitle: "下载 MacTeX", link: URL(string: "https://www.tug.org/mactex/"))
        }

        var headline = "已找到"
        if let out = ToolProbe.run((bin as NSString).appendingPathComponent("pdflatex"), ["--version"], timeout: 8)?.output,
           let dist = ToolVersion.texDistribution(out) {
            headline = dist
        } else if let src = ToolVersion.texSource(path: bin) {
            headline = src
        }
        if let out = ToolProbe.run((bin as NSString).appendingPathComponent("latexmk"), ["-v"],
                                   environment: TeXToolchain.environment(), timeout: 8)?.output,
           let v = ToolVersion.latexmkVersion(out) {
            headline += " · latexmk \(v)"
        }

        var level = ToolReport.Level.ok
        var commands: [String] = []
        let missing = texTools.filter { !has(bin, $0.0) }
        if !missing.isEmpty {
            level = .warning
            notes.append("缺少：" + missing.map { "\($0.0)（\($0.1)）" }.joined(separator: "、"))
            if let cmd = tlmgrCommand(bin: bin, packages: ToolVersion.tlmgrPackages(forCommands: missing.map(\.0))) {
                notes.append("需要时在终端运行下面的命令补装：")
                commands.append(cmd)
            }
        }
        return ToolReport(level: level, headline: headline, path: bin, source: nil,
                          notes: notes, commands: commands, alternatives: alternatives)
    }

    nonisolated static func checkCodex(custom: String) -> ToolReport {
        let fm = FileManager.default
        CodexRunner.resetCache()
        let setup = CodexRunner.resolveSetup(customPath: custom)
        let shellPATH = LoginShell.path()
        let installs = CodexRunner.candidatePaths(shellPATH: shellPATH).filter { fm.isExecutableFile(atPath: $0) }
        let alternatives = uniqueInstalls(installs, excluding: setup.executable?.path)

        var notes: [String] = []
        let customPath = (custom.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        if !customPath.isEmpty, !fm.isExecutableFile(atPath: customPath) {
            notes.append("你在“设置 → Codex”里填的路径 \(customPath.abbreviatingHome) 不存在或不能运行，已改用自动找到的位置。")
        }

        guard let exe = setup.executable else {
            notes.append("Codex 是可选的：没有它也能正常编辑和编译，只是用不了 Codex 对话。")
            notes.append("安装下面任意一种，然后在终端运行 codex login 登录 ChatGPT 账号；也可以直接装 ChatGPT 桌面版，它自带 Codex。")
            return ToolReport(level: .optional, headline: "未安装（可选）", notes: notes,
                              commands: ["npm install -g @openai/codex", "brew install --cask codex"],
                              linkTitle: "Codex 安装说明", link: URL(string: "https://github.com/openai/codex"))
        }

        let source = ToolVersion.codexSource(path: exe.path)
        guard let version = ToolProbe.run(exe.path, ["--version"], environment: setup.environment, timeout: 15) else {
            notes.append("找到了 codex，但无法运行它。")
            return ToolReport(level: .warning, headline: "无法运行", path: exe.path, source: source,
                              notes: notes, alternatives: alternatives)
        }
        guard version.status == 0 else {
            let first = version.output.split(whereSeparator: \.isNewline).prefix(3).joined(separator: "\n")
            if version.output.contains("node") {
                notes.append("这个 codex 需要 Node.js，但没有找到 node。可以换用下面的其他位置，或安装 Node.js 后再检测。")
            } else {
                notes.append("找到了 codex，但运行出错（代码 \(version.status)）。")
            }
            if !first.isEmpty { notes.append(first) }
            return ToolReport(level: .warning, headline: "无法运行", path: exe.path, source: source,
                              notes: notes, alternatives: alternatives)
        }

        var headline = ToolVersion.codexVersion(version.output).map { "codex \($0)" } ?? "已找到"
        let login = CodexRunner.loginStatus(executable: exe, environment: setup.environment)
        var level = ToolReport.Level.ok
        var commands: [String] = []
        if login.hasPrefix("已登录") {
            headline += " · \(login)"
        } else {
            level = .warning
            headline += " · 未登录"
            notes.append(login.hasPrefix("未登录")
                         ? "还没有登录。在终端运行下面的命令，按提示用 ChatGPT 账号登录；用的是 ChatGPT 桌面版自带的 Codex 时，也可以在桌面版里登录。"
                         : "登录状态：\(login)")
            commands.append("\(ToolVersion.shellQuoted(exe.path)) login")
        }
        return ToolReport(level: level, headline: headline, path: exe.path, source: source,
                          notes: notes, commands: commands, alternatives: alternatives)
    }

    /// 去掉重复（同一个安装经由不同的链接出现多次）和正在使用的那个
    nonisolated private static func uniqueInstalls(_ paths: [String], excluding current: String?) -> [String] {
        func real(_ p: String) -> String { URL(fileURLWithPath: p).resolvingSymlinksInPath().path }
        var seen = Set<String>()
        if let current { seen.insert(real(current)) }
        return paths.filter { seen.insert(real($0)).inserted }
    }

    nonisolated private static func tlmgrCommand(bin: String, packages: [String]) -> String? {
        let tlmgr = (bin as NSString).appendingPathComponent("tlmgr")
        guard FileManager.default.isExecutableFile(atPath: tlmgr) else { return nil }
        // TinyTeX 装在用户目录里，不需要管理员权限
        let sudo = bin.hasPrefix(NSHomeDirectory()) ? "" : "sudo "
        return sudo + ToolVersion.shellQuoted(tlmgr) + " install " + packages.joined(separator: " ")
    }
}

/// 保存最近一次检测结果，供设置页和欢迎页显示
@MainActor
@Observable
final class EnvironmentChecker {
    static let shared = EnvironmentChecker()

    private(set) var tex: ToolReport?
    private(set) var codex: ToolReport?
    private(set) var checking = false
    private(set) var checkedAt: Date?

    func checkIfNeeded() {
        if tex == nil && !checking { check() }
    }

    func check() {
        guard !checking else { return }
        checking = true
        let texPath = UserDefaults.standard.string(forKey: SettingsKey.texPath) ?? ""
        let codexPath = UserDefaults.standard.string(forKey: SettingsKey.codexPath) ?? ""
        Task {
            async let t = Task.detached(priority: .userInitiated) {
                EnvironmentProbe.checkTeX(custom: texPath, shellPATH: LoginShell.path())
            }.value
            async let c = Task.detached(priority: .userInitiated) {
                EnvironmentProbe.checkCodex(custom: codexPath)
            }.value
            let (texReport, codexReport) = await (t, c)
            tex = texReport
            codex = codexReport
            checkedAt = Date()
            checking = false
            TeXToolchain.resetCache()
            NotificationCenter.default.post(name: .texflowToolsChanged, object: nil)
        }
    }

    /// 选的正好是自动查找会选中的那个时，清空自定义路径，以后继续自动查找
    func useTeX(directory: String) {
        let fm = FileManager.default
        let auto = TeXToolchain.candidateDirectories(custom: "")
            .first { fm.isExecutableFile(atPath: ($0 as NSString).appendingPathComponent("latexmk")) }
        UserDefaults.standard.set(Self.same(auto, directory) ? "" : directory, forKey: SettingsKey.texPath)
        check()
    }

    func useCodex(path: String) {
        let fm = FileManager.default
        let auto = CodexRunner.candidatePaths(shellPATH: nil).first { fm.isExecutableFile(atPath: $0) }
        UserDefaults.standard.set(Self.same(auto, path) ? "" : path, forKey: SettingsKey.codexPath)
        check()
    }

    private static func same(_ a: String?, _ b: String) -> Bool {
        guard let a else { return false }
        return URL(fileURLWithPath: a).resolvingSymlinksInPath().path == URL(fileURLWithPath: b).resolvingSymlinksInPath().path
    }
}

extension String {
    var abbreviatingHome: String {
        let home = NSHomeDirectory()
        return hasPrefix(home + "/") ? "~" + dropFirst(home.count) : self
    }
}

// MARK: - 界面

struct ToolStatusIcon: View {
    let level: ToolReport.Level?
    var size: CGFloat = 13

    var body: some View {
        Group {
            switch level {
            case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .warning: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            case .missing: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
            case .optional: Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
            case nil: Image(systemName: "circle.dashed").foregroundStyle(.tertiary)
            }
        }
        .font(.system(size: size))
    }
}

/// 一项检测结果（TeX 或 Codex）
struct ToolReportRow: View {
    let title: String
    let report: ToolReport?
    let checking: Bool
    let onUse: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ToolStatusIcon(level: checking ? nil : report?.level)
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(checking ? "正在检测…" : (report?.headline ?? "尚未检测"))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            if let r = report, !checking {
                if let path = r.path {
                    PathLine(path: path, source: r.source)
                }
                ForEach(Array(r.notes.enumerated()), id: \.offset) { _, note in
                    Text(note)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                ForEach(r.commands, id: \.self) { CommandRow(command: $0) }
                if let url = r.link, let t = r.linkTitle {
                    Link(t, destination: url).font(.system(size: 11.5))
                }
                if !r.alternatives.isEmpty {
                    Text(r.path == nil ? "找到的位置" : "其他位置")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                    ForEach(r.alternatives, id: \.self) { alt in
                        HStack(spacing: 6) {
                            PathLine(path: alt, source: title == "Codex" ? ToolVersion.codexSource(path: alt) : ToolVersion.texSource(path: alt))
                            Spacer(minLength: 4)
                            Button("使用") { onUse(alt) }
                                .controlSize(.small)
                                .help("让 XYZ TeXFlow 改用这个位置")
                        }
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

private struct PathLine: View {
    let path: String
    let source: String?

    var body: some View {
        HStack(spacing: 6) {
            Text(path.abbreviatingHome)
                .font(.system(size: 11, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(path)
            if let source {
                Text(source)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.secondary.opacity(0.12)))
                    .fixedSize()
            }
        }
    }
}

private struct CommandRow: View {
    let command: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            Text(command)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button(copied ? "已拷贝" : "拷贝") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
    }
}

/// 设置 → 通用 里的“运行环境”
struct EnvironmentCheckSection: View {
    private let env = EnvironmentChecker.shared

    var body: some View {
        Section {
            ToolReportRow(title: "TeX", report: env.tex, checking: env.checking) { env.useTeX(directory: $0) }
            ToolReportRow(title: "Codex", report: env.codex, checking: env.checking) { env.useCodex(path: $0) }
            HStack(spacing: 8) {
                if env.checking {
                    ProgressView().controlSize(.small)
                } else if let t = env.checkedAt {
                    Text("检测于 \(t.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("检测 TeX 和 Codex") { env.check() }
                    .disabled(env.checking)
            }
        } header: {
            Text("运行环境")
        } footer: {
            Text("XYZ TeXFlow 用 TeX 发行版编译文档；Codex 是可选的，用于 Codex 对话。新装或更新了这些软件后，点“检测”即可生效，不用重新打开 XYZ TeXFlow。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task { env.checkIfNeeded() }
    }
}
