import SwiftUI
import TeXFlowCore

// MARK: - 标签栏

struct TabBarView: View {
    let workspace: Workspace

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(workspace.openTabs, id: \.self) { url in
                        TabItemView(url: url, workspace: workspace).id(url)
                    }
                }
                .padding(.horizontal, 8)
                .frame(maxHeight: .infinity)
            }
            .onChange(of: workspace.activeFileURL) { _, url in
                if let url { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(url) } }
            }
        }
        .frame(height: 34)
        .frame(maxWidth: .infinity)
    }
}

struct TabItemView: View {
    let url: URL
    let workspace: Workspace
    @State private var hovering = false
    @State private var hoveringClose = false

    private var isActive: Bool { workspace.activeFileURL == url }
    private var isDirty: Bool { workspace.dirtyFiles.contains(url) }

    private var title: String {
        let name = url.lastPathComponent
        let same = workspace.openTabs.filter { $0 != url && $0.lastPathComponent == name }
        if same.isEmpty { return name }
        return "\(name) — \(url.deletingLastPathComponent().lastPathComponent)"
    }

    var body: some View {
        let kind = FileKind(url: url, isDirectory: false)
        HStack(spacing: 6) {
            Image(systemName: kind.symbol)
                .font(.system(size: 10.5))
                .foregroundStyle(Color(nsColor: kind.tint))
            Text(title)
                .font(.system(size: 12, weight: isActive ? .medium : .regular))
                .foregroundStyle(isActive ? Color.primary : Color.secondary)
                .lineLimit(1)
            if !url.isDescendant(of: workspace.rootURL) && !FileManager.default.isWritableFile(atPath: url.path) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .help("只读：这是 TeX 发行版中的文件")
            }
            ZStack {
                if isDirty && !hovering {
                    Circle().fill(Color.secondary.opacity(0.8)).frame(width: 7, height: 7)
                } else if hovering || isActive {
                    Button {
                        workspace.closeTab(url)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                            .background(Circle().fill(Color.primary.opacity(hoveringClose ? 0.1 : 0)))
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveringClose = $0 }
                    .help("关闭标签页（⌘W）")
                }
            }
            .frame(width: 16, height: 16)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: 26)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isActive ? Color(nsColor: .controlBackgroundColor) : Color.primary.opacity(hovering ? 0.05 : 0))
                .shadow(color: .black.opacity(isActive ? 0.10 : 0), radius: 1.5, y: 0.5)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(isActive ? 0.7 : 0), lineWidth: 0.5)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { workspace.openFile(url) }
        .help(url.path(relativeTo: workspace.rootURL))
        .contextMenu {
            Button("关闭") { workspace.closeTab(url) }
            Button("关闭其他标签页") {
                for u in workspace.openTabs where u != url { workspace.closeTab(u) }
            }
            .disabled(workspace.openTabs.count < 2)
            Divider()
            if url.pathExtension.lowercased() == "tex" {
                Button("设为主文件") { workspace.setMainFile(url) }
                    .disabled(workspace.mainFileURL == url)
            }
            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }
}

// MARK: - 状态栏

struct StatusBarView: View {
    let workspace: Workspace
    @State private var showWordCount = false

    private var engineLabel: String {
        if workspace.engineChoice == .auto {
            if let e = workspace.lastEngine { return "自动 · \(e.displayName)" }
            return "自动"
        }
        return workspace.engineChoice.title
    }

    private var currentLineIssue: WorkspaceIssue? {
        guard let f = workspace.activeFileURL else { return nil }
        let line = workspace.cursorLine
        return workspace.issues.first { $0.line == line && $0.severity <= .warning && $0.fileURL == f }
    }

    private var modeLabel: String {
        switch workspace.autoCompileMode {
        case .off: return "手动编译"
        case .onSave: return "保存时编译"
        case .live: return "自动编译"
        }
    }

    private var positionText: String {
        "行 \(workspace.cursorLine)，列 \(workspace.cursorColumn)"
            + (workspace.selectionLength > 0 ? "（已选 \(workspace.selectionLength) 个字符）" : "")
    }

    var body: some View {
        // 编辑区较窄时自动换成紧凑布局，避免每一项都被截断成“…”
        ViewThatFits(in: .horizontal) {
            bar(compact: false)
            bar(compact: true)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 26)
        .frame(maxWidth: .infinity)
    }

    private func bar(compact: Bool) -> some View {
        HStack(spacing: compact ? 10 : 14) {
            if let issue = currentLineIssue {
                issueButton(issue)
            } else {
                Text(compact ? "\(workspace.cursorLine):\(workspace.cursorColumn)" : positionText)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .help(positionText)

                Button {
                    showWordCount.toggle()
                } label: {
                    Text(compact ? "\(workspace.wordCount.total.formatted()) 字" : "字数 \(workspace.wordCount.total.formatted())")
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .help("当前文件正文字数（不含命令、公式和注释），点击查看详情")
                .popover(isPresented: $showWordCount, arrowEdge: .top) {
                    WordCountPopover(result: workspace.wordCount, fileName: workspace.activeFileURL?.lastPathComponent ?? "")
                }

                Spacer(minLength: 8)

                if !compact, let main = workspace.mainFileURL {
                    Label(main.path(relativeTo: workspace.rootURL), systemImage: "house")
                        .labelStyle(.titleAndIcon)
                        .lineLimit(1)
                        .fixedSize()
                        .help("主文件（编译入口）。在文件列表中右键可以更改。")
                }
            }

            Menu {
                Picker("编译引擎", selection: Binding(get: { workspace.engineChoice }, set: { workspace.setEngine($0) })) {
                    ForEach(EngineChoice.allCases) { c in Text(c.title).tag(c) }
                }
                .pickerStyle(.inline)
            } label: {
                Text(compact ? compactEngineLabel : engineLabel)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("编译引擎：\(engineLabel)")

            Menu {
                Picker("编译时机", selection: Binding(get: { workspace.autoCompileMode }, set: { workspace.setAutoCompileMode($0) })) {
                    ForEach(AutoCompileMode.allCases) { m in Text(m.title).tag(m) }
                }
                .pickerStyle(.inline)
            } label: {
                Label(modeLabel, systemImage: workspace.autoCompileMode == .live ? "bolt.fill" : "bolt.slash")
                    .labelStyle(compact ? AnyLabelStyle(.iconOnly) : AnyLabelStyle(.titleAndIcon))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("编译时机：\(modeLabel)")
        }
    }

    private var compactEngineLabel: String {
        if workspace.engineChoice == .auto { return workspace.lastEngine?.displayName ?? "自动" }
        return workspace.engineChoice.title
    }

    private func issueButton(_ issue: WorkspaceIssue) -> some View {
        // 光标停在出错行：左侧整段用来显示错误说明（行尾放不下时也能看到）
        Button {
            workspace.sidebarTab = .issues
            workspace.revealSidebar?()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: issue.severity.symbolName)
                Text(issue.title)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .foregroundStyle(Color(nsColor: issue.severity.color))
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help([issue.title, issue.message, issue.detail].compactMap { $0 }.joined(separator: "\n\n"))
    }
}

/// 让 labelStyle 可以按条件切换
struct AnyLabelStyle: LabelStyle {
    private let make: (Configuration) -> AnyView
    init<S: LabelStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

struct WordCountPopover: View {
    let result: WordCountResult
    let fileName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("字数统计 · \(fileName)").font(.system(size: 12, weight: .semibold))
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                GridRow { Text("中文字符"); Text("\(result.cjkCharacters)").monospacedDigit() }
                GridRow { Text("英文单词"); Text("\(result.words)").monospacedDigit() }
                GridRow { Text("行内公式"); Text("\(result.inlineMath)").monospacedDigit() }
                GridRow { Text("行间公式"); Text("\(result.displayMath)").monospacedDigit() }
                Divider().gridCellColumns(2)
                GridRow { Text("合计").fontWeight(.semibold); Text("\(result.total)").monospacedDigit().fontWeight(.semibold) }
            }
            .font(.system(size: 12))
            Text("只统计 \\begin{document} 之后的正文，忽略命令、公式与注释。")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 240)
    }
}

// MARK: - 工具栏中间的编译状态

struct StatusPillView: View {
    let workspace: Workspace

    var body: some View {
        HStack(spacing: 7) {
            content
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(minWidth: 220, maxWidth: 420, minHeight: 26)
        .modifier(PillBackground())
        .contentShape(Rectangle())
        .onTapGesture { tapped() }
        .help(helpText)
    }

    @ViewBuilder
    private var content: some View {
        switch workspace.compileStatus {
        case .idle:
            Image(systemName: "doc.text").foregroundStyle(.secondary)
            Text(workspace.mainFileURL?.lastPathComponent ?? workspace.displayName)
                .foregroundStyle(.secondary)
        case .running(let start, let file):
            ProgressView().controlSize(.small).scaleEffect(0.75).frame(width: 14, height: 14)
            Text("正在编译 \(file)").foregroundStyle(.primary)
            TimelineView(.periodic(from: start, by: 0.1)) { ctx in
                Text(String(format: "%.1f 秒", max(0, ctx.date.timeIntervalSince(start))))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        case .succeeded(let duration, let warnings, _):
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text("编译成功").foregroundStyle(.primary)
            Text(String(format: "%.1f 秒", duration)).monospacedDigit().foregroundStyle(.secondary)
            if warnings > 0 {
                Text("· \(warnings) 个警告").foregroundStyle(.orange)
            }
        case .failed(_, let errors, let warnings, _):
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
            Text("编译失败").foregroundStyle(.primary)
            Text("· \(errors) 个错误").foregroundStyle(.red)
            if warnings > 0 { Text("· \(warnings) 个警告").foregroundStyle(.orange) }
        case .launchFailed:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            Text("无法启动编译").foregroundStyle(.primary)
        }
    }

    private var helpText: String {
        switch workspace.compileStatus {
        case .failed: return "点击跳到第一个错误"
        case .launchFailed(let m): return m
        default: return "点击显示/隐藏编译日志"
        }
    }

    private func tapped() {
        switch workspace.compileStatus {
        case .failed:
            workspace.goToNextIssue()
        case .launchFailed:
            workspace.showLog = true
        default:
            workspace.showLog.toggle()
        }
    }
}

private struct PillBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
        } else {
            content.background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.06)))
        }
    }
}

// MARK: - 提示气泡

struct ToastView: View {
    let workspace: Workspace

    var body: some View {
        if let message = workspace.flashMessage {
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .floatingCapsule()
                .fixedSize()
                .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }
}
