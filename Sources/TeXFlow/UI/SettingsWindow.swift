import AppKit
import SwiftUI
import TeXFlowCore

/// 偏好设置窗口（工具栏样式的标签页）
@MainActor
final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    private init() {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        func add<V: View>(_ title: String, _ symbol: String, _ view: V) {
            let vc = NSHostingController(rootView: view)
            vc.sizingOptions = [.preferredContentSize]
            vc.title = title
            let item = NSTabViewItem(viewController: vc)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }
        add("通用", "gearshape", GeneralSettingsView())
        add("编辑器", "character.cursor.ibeam", EditorSettingsView())
        add("编译", "hammer", CompileSettingsView())
        add("预览", "doc.richtext", PreviewSettingsView())
        add("Codex", "sparkles", CodexSettingsView())
        add("快捷键", "command", ShortcutsView())
        let window = ClosableWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.title = "设置"
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .preference
        super.init(window: window)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(tab: String) {
        if let tabs = contentViewController as? NSTabViewController,
           let i = tabs.tabViewItems.firstIndex(where: { $0.label == tab }) {
            tabs.selectedTabViewItemIndex = i
        }
        show()
    }

    func show() {
        if window?.isVisible != true { window?.center() }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct SettingsPage<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        Form { content }
            .formStyle(.grouped)
            .frame(width: 560)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct GeneralSettingsView: View {
    @AppStorage(SettingsKey.restoreProjects) private var restore = true
    @AppStorage(SettingsKey.updateAutoCheck) private var autoCheckUpdates = true
    @AppStorage(SettingsKey.updateLastCheck) private var lastUpdateCheck = 0.0

    var body: some View {
        SettingsPage {
            EnvironmentCheckSection()
            Section {
                Toggle("启动时重新打开上次的项目", isOn: $restore)
            }
            Section("最近打开") {
                HStack {
                    Text("清除欢迎页中的最近项目列表")
                    Spacer()
                    Button("清除") { ProjectStore.clearRecents() }
                }
            }
            Section {
                Toggle("自动检查更新", isOn: $autoCheckUpdates)
                HStack {
                    Text(lastUpdateCheck > 0
                         ? "上次检查：\(Date(timeIntervalSince1970: lastUpdateCheck).formatted(date: .abbreviated, time: .shortened))"
                         : "还没有检查过")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("检查更新…") {
                        Task { await Updater.shared.check(userInitiated: true) }
                    }
                }
            } header: {
                Text("软件更新")
            } footer: {
                Text("每天打开 XYZ TeXFlow 时检查一次 GitHub 上有没有新版本。新版本带有作者的签名，验证无误才会安装；安装后自动重新打开，打开着的项目会自动恢复。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                LabeledContent("版本", value: "\(Updater.currentVersion)（\(Updater.currentBuild)）")
            } header: {
                Text("关于")
            } footer: {
                Text("编译产生的辅助文件默认放在项目内隐藏的 .texflow 文件夹中，不会弄乱你的目录。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct EditorSettingsView: View {
    @AppStorage(SettingsKey.theme) private var theme = "default"
    @AppStorage(SettingsKey.appearance) private var appearance = AppAppearance.system.rawValue
    @AppStorage(SettingsKey.fontName) private var fontName = ""
    @AppStorage(SettingsKey.fontSize) private var fontSize = 14.0
    @AppStorage(SettingsKey.lineHeight) private var lineHeight = 1.35
    @AppStorage(SettingsKey.tabWidth) private var tabWidth = 2
    @AppStorage(SettingsKey.softWrap) private var softWrap = true
    @AppStorage(SettingsKey.showLineNumbers) private var lineNumbers = true
    @AppStorage(SettingsKey.highlightCurrentLine) private var highlightLine = true
    @AppStorage(SettingsKey.autoPair) private var autoPair = true
    @AppStorage(SettingsKey.autoCompletion) private var autoCompletion = true
    @AppStorage(SettingsKey.spellCheck) private var spellCheck = false
    @AppStorage(SettingsKey.inlineIssues) private var inlineIssues = true

    private static let fontCandidates: [(String, String)] = {
        let families = Set(NSFontManager.shared.availableFontFamilies)
        var list: [(String, String)] = [("", "系统等宽字体（SF Mono）")]
        for name in ["Menlo", "Monaco", "JetBrains Mono", "Fira Code", "Source Code Pro", "Cascadia Code",
                     "IBM Plex Mono", "Hack", "Sarasa Mono SC", "Maple Mono", "Courier New"] where families.contains(name) {
            list.append((name, name))
        }
        return list
    }()

    var body: some View {
        SettingsPage {
            Section {
                Picker("界面外观", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { a in Text(a.title).tag(a.rawValue) }
                }
                .pickerStyle(.segmented)
                ThemePicker(selection: $theme)
            } header: {
                Text("配色主题")
            } footer: {
                Text("每个主题都有浅色和深色两套，跟着界面外观切换。也可以在菜单“显示 › 编辑器主题”里换。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Section("字体与显示") {
                Picker("字体", selection: $fontName) {
                    ForEach(Self.fontCandidates, id: \.0) { f in Text(f.1).tag(f.0) }
                }
                LabeledContent("字号") {
                    Stepper(value: $fontSize, in: 9...40, step: 1) {
                        Text("\(Int(fontSize)) pt").monospacedDigit()
                    }
                }
                LabeledContent("行高") {
                    HStack {
                        Slider(value: $lineHeight, in: 1.0...2.0, step: 0.05).frame(width: 180)
                        Text(String(format: "%.2f", lineHeight)).monospacedDigit().frame(width: 36)
                    }
                }
                Toggle("显示行号", isOn: $lineNumbers)
                Toggle("高亮当前行", isOn: $highlightLine)
                Toggle("自动换行", isOn: $softWrap)
            }
            Section("输入") {
                Picker("缩进宽度", selection: $tabWidth) {
                    Text("2 个空格").tag(2)
                    Text("4 个空格").tag(4)
                    Text("8 个空格").tag(8)
                }
                Toggle("自动补全括号与 $", isOn: $autoPair)
                Toggle("输入时显示命令、环境、引用补全", isOn: $autoCompletion)
                Toggle("拼写检查（自动跳过命令和公式）", isOn: $spellCheck)
            }
            Section("编译问题") {
                Toggle("在出错的行尾直接显示错误和警告", isOn: $inlineIssues)
            }
        }
    }
}

struct CompileSettingsView: View {
    @AppStorage(SettingsKey.defaultEngine) private var engine = EngineChoice.auto.rawValue
    @AppStorage(SettingsKey.compileMode) private var mode = AutoCompileMode.live.rawValue
    @AppStorage(SettingsKey.compileDelay) private var delay = 1.0
    @AppStorage(SettingsKey.hideAux) private var hideAux = true
    @AppStorage(SettingsKey.copyPDF) private var copyPDF = true
    @AppStorage(SettingsKey.shellEscape) private var shellEscape = false
    @AppStorage(SettingsKey.texPath) private var texPath = ""
    @AppStorage(SettingsKey.extraArgs) private var extraArgs = ""
    @State private var detected: String = TeXToolchain.binDirectory()?.path ?? "未找到"

    var body: some View {
        SettingsPage {
            Section("引擎") {
                Picker("默认编译引擎", selection: $engine) {
                    ForEach(EngineChoice.allCases) { c in Text(c.title).tag(c.rawValue) }
                }
                Text("「自动检测」会根据魔法注释（% !TEX program = xelatex）、文档类与宏包（如 ctex、fontspec）选择引擎；每个项目也可以单独指定。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Section("编译时机") {
                Picker("何时编译", selection: $mode) {
                    ForEach(AutoCompileMode.allCases) { m in Text(m.title).tag(m.rawValue) }
                }
                if mode == AutoCompileMode.live.rawValue {
                    LabeledContent("停止输入后等待") {
                        HStack {
                            Slider(value: $delay, in: 0.3...5.0, step: 0.1).frame(width: 180)
                            Text(String(format: "%.1f 秒", delay)).monospacedDigit().frame(width: 50)
                        }
                    }
                }
            }
            Section("文件") {
                Toggle("把辅助文件放进隐藏的 .texflow 文件夹", isOn: $hideAux)
                Toggle("把生成的 PDF 复制到 .tex 文件旁边", isOn: $copyPDF)
                Toggle("允许 shell-escape（minted 等宏包需要）", isOn: $shellEscape)
            }
            Section("TeX 发行版") {
                LabeledContent("当前使用", value: detected)
                HStack {
                    TextField("自定义 TeX 程序路径", text: $texPath, prompt: Text("留空则自动检测，例如 /Library/TeX/texbin"))
                        .onSubmit { refreshDetected() }
                    Button("选择…") { chooseTeXFolder() }
                }
                TextField("额外的 latexmk 参数", text: $extraArgs, prompt: Text("例如 -f"))
                HStack {
                    Text("缺少组件或找不到 TeX 时，可以在“通用 → 运行环境”里检测。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("去检测") {
                        SettingsWindowController.shared.show(tab: "通用")
                        EnvironmentChecker.shared.check()
                    }
                    .controlSize(.small)
                }
            }
        }
        .onChange(of: texPath) { _, _ in refreshDetected() }
        .onReceive(NotificationCenter.default.publisher(for: .texflowToolsChanged)) { _ in refreshDetected() }
    }

    private func chooseTeXFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择 TeX 程序所在的文件夹"
        panel.message = "选择包含 latexmk 的文件夹，例如 /Library/TeX/texbin"
        panel.prompt = "使用"
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = URL(fileURLWithPath: FileManager.default.fileExists(atPath: "/Library/TeX") ? "/Library/TeX" : "/usr/local")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        // 选中的是 latexmk 本身时，用它所在的文件夹
        texPath = isDir.boolValue ? url.path : url.deletingLastPathComponent().path
        refreshDetected()
    }

    private func refreshDetected() {
        TeXToolchain.resetCache()
        detected = TeXToolchain.binDirectory()?.path ?? "未找到"
    }
}

struct PreviewSettingsView: View {
    @AppStorage(SettingsKey.followCursor) private var followCursor = true
    @AppStorage(SettingsKey.pdfNightMode) private var nightMode = false

    var body: some View {
        SettingsPage {
            Section {
                Toggle("编译完成后自动滚动到光标所在位置", isOn: $followCursor)
                Text("只在你正在编辑器里修改正文、且那一处不在当前视野内时才滚动；修改导言区、接受 Codex 的修改，或者焦点在 PDF 上时，PDF 停在编译前的位置。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("夜间模式（反色显示 PDF）", isOn: $nightMode)
            }
            Section("源码与 PDF 互相定位") {
                Text("在编辑器中 ⌘+点击，或按 ⇧⌘J：在 PDF 中高亮对应位置。")
                Text("在 PDF 中 ⌘+点击：跳回源码中对应的行。")
            }
            .font(.system(size: 12))
        }
    }
}

struct ShortcutsView: View {
    private let groups: [(String, [(String, String)])] = [
        ("编译", [("编译", "⌘R"), ("停止编译", "⌘."), ("在 PDF 中定位光标", "⇧⌘J"), ("下一个 / 上一个问题", "⌘' / ⇧⌘'"),
                ("显示 / 隐藏日志", "⇧⌘Y"), ("清理辅助文件", "⇧⌘K")]),
        ("编辑", [("显示补全", "esc"), ("跳到下一个占位符", "⇥"), ("注释 / 取消注释", "⌘/"), ("增加 / 减少缩进", "⌘] / ⌘["),
                ("加粗 / 斜体 / 下划线", "⌘B / ⌘I / ⌘U"), ("跳转到行", "⌘L"), ("查找 / 替换", "⌘F / ⌥⌘F")]),
        ("导航", [("快速打开文件", "⇧⌘O"), ("在项目中搜索", "⇧⌘F"), ("文件 / 大纲 / 问题 / 搜索", "⌘1 – ⌘4"),
                ("下一个 / 上一个标签页", "⇧⌘] / ⇧⌘["), ("关闭标签页", "⌘W")]),
        ("视图", [("显示 / 隐藏侧边栏", "⌃⌘S"), ("显示 / 隐藏 PDF", "⌥⌘P"), ("放大 / 缩小字号", "⌘+ / ⌘-")]),
    ]

    var body: some View {
        SettingsPage {
            ForEach(groups, id: \.0) { group in
                Section(group.0) {
                    ForEach(group.1, id: \.0) { item in
                        LabeledContent(item.0) {
                            Text(item.1).font(.system(size: 12, design: .rounded)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }
}


struct CodexSettingsView: View {
    @AppStorage(SettingsKey.codexPath) private var path = ""
    @AppStorage(SettingsKey.codexModel) private var model = ""
    @AppStorage(SettingsKey.codexEffort) private var effort = ""
    @State private var detected = "正在查找…"
    @State private var login = "正在检查…"
    @State private var checking = false
    private let models = CodexModelStore.shared

    var body: some View {
        SettingsPage {
            codexSections
            Section("工作方式") {
                Text("Codex 在项目的副本（位于 ~/Library/Caches/TeXFlow/codex）中修改文件，不会直接改动你的项目。每一轮结束后，XYZ TeXFlow 列出所有改动，你逐处接受或拒绝，接受的改动才会写入项目，并且可以用 ⌘Z 撤销。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .texflowToolsChanged)) { _ in
            if !checking { refresh() }
        }
        .onChange(of: model) { _, _ in
            if !effort.isEmpty, !models.efforts(selected: model).contains(effort) { effort = "" }
        }
    }

    @ViewBuilder
    private var codexSections: some View {
            Section("Codex 命令行") {
                LabeledContent("当前使用", value: detected)
                LabeledContent("登录状态", value: login)
                HStack {
                    TextField("自定义 codex 路径", text: $path, prompt: Text("留空则自动查找（ChatGPT 桌面版自带的、npm 或 Homebrew 安装的）"))
                        .onSubmit { refresh() }
                    Button("选择…") { chooseCodex() }
                }
                HStack {
                    Spacer()
                    Button("重新检查") { refresh() }.disabled(checking)
                }
            }
            Section("模型") {
                if models.models.isEmpty {
                    TextField("模型", text: $model, prompt: Text("留空则使用 Codex 自己的设置（~/.codex/config.toml）"))
                } else {
                    Picker("模型", selection: $model) {
                        Text("跟随 Codex 设置（\(models.displayName(models.defaults.model))）").tag("")
                        Divider()
                        ForEach(models.models) { m in Text(m.displayName).tag(m.slug) }
                        if !model.isEmpty && models.model(model) == nil {
                            Text(model).tag(model)
                        }
                    }
                    if let info = models.effectiveModel(selected: model), !info.description.isEmpty {
                        Text(info.description)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Picker("推理强度", selection: $effort) {
                    Text("跟随 Codex 设置（\(CodexModelCatalog.effortTitle(models.defaults.effort ?? "默认"))）").tag("")
                    Divider()
                    ForEach(models.efforts(selected: model), id: \.self) { e in
                        Text(CodexModelCatalog.effortTitle(e)).tag(e)
                    }
                }
                Text("强度越高，修改越仔细，但等待时间越长。润色、改格式这类简单修改用「低」或「中」就够了。也可以在对话面板右上角随时切换。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
    }

    private func chooseCodex() {
        let panel = NSOpenPanel()
        panel.title = "选择 codex 命令行"
        panel.message = "选择名为 codex 的可执行文件，例如 /opt/homebrew/bin/codex"
        panel.prompt = "使用"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.treatsFilePackagesAsDirectories = true   // 允许选 ChatGPT.app 里面自带的 codex
        panel.directoryURL = URL(fileURLWithPath: FileManager.default.fileExists(atPath: "/opt/homebrew/bin") ? "/opt/homebrew/bin" : "/usr/local/bin")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        path = url.path
        refresh()
    }

    private func refresh() {
        checking = true
        detected = "正在查找…"
        login = "正在检查…"
        CodexRunner.resetCache()
        models.refresh(force: true)
        let custom = path
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> (String, String) in
                let setup = CodexRunner.resolveSetup(customPath: custom)
                guard let exe = setup.executable else { return ("未找到", "—") }
                return (exe.path, CodexRunner.loginStatus(executable: exe, environment: setup.environment))
            }.value
            detected = result.0
            login = result.1
            checking = false
        }
    }
}
