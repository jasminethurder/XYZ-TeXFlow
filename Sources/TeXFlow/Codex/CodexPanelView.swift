import AppKit
import SwiftUI
import TeXFlowCore

/// 窗口右侧的 Codex 对话面板
struct CodexPanelView: View {
    let workspace: Workspace
    @Bindable var chat: CodexChat
    @AppStorage(SettingsKey.codexEffort) private var effort = ""
    @AppStorage(SettingsKey.codexModel) private var model = ""
    @State private var inputHeight: CGFloat = 20
    private let models = CodexModelStore.shared
    private let quota = CodexQuotaStore.shared

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if chat.entries.isEmpty && !chat.isRunning {
                emptyState
            } else {
                transcript
            }
            bottomBars
            inputArea
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.openURL, OpenURLAction { url in
            chat.open(link: url) ? .handled : .systemAction
        })
        .task { await chat.checkSetup() }
        .onReceive(NotificationCenter.default.publisher(for: .texflowToolsChanged)) { _ in
            Task { await chat.recheckSetup() }
        }
        .onAppear {
            models.refresh()
            quota.refresh()
        }
        .onChange(of: chat.isRunning) { _, running in
            // 每轮结束后额度会变
            if !running { quota.refresh() }
        }
        .onChange(of: model) { _, _ in
            // 新模型不支持当前的推理强度时，改为跟随默认
            if !effort.isEmpty, !models.efforts(selected: model).contains(effort) { effort = "" }
        }
    }

    // MARK: 顶部

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.system(size: 12))
                .foregroundStyle(.tint)
            Text("Codex")
                .font(.system(size: 12.5, weight: .semibold))
            Spacer(minLength: 4)
            codexMenu
            IconButton(symbol: "square.and.pencil", help: "开始新对话") { chat.newConversation() }
                .disabled(chat.isRunning)
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(height: 34)
    }

    private var codexMenu: some View {
            Menu {
                Picker("模型", selection: $model) {
                    Text("跟随 Codex 设置（\(models.displayName(models.defaults.model))）").tag("")
                    ForEach(models.models) { m in Text(m.displayName).tag(m.slug) }
                    if !model.isEmpty && models.model(model) == nil && !models.models.isEmpty {
                        Text(model).tag(model)
                    }
                }
                .pickerStyle(.inline)
                Picker("推理强度", selection: $effort) {
                    Text("跟随 Codex 设置（\(CodexModelCatalog.effortTitle(models.defaults.effort ?? "默认"))）").tag("")
                    ForEach(models.efforts(selected: model), id: \.self) { e in
                        Text(CodexModelCatalog.effortTitle(e)).tag(e)
                    }
                }
                .pickerStyle(.inline)
                Divider()
                Button("Codex 设置…") { SettingsWindowController.shared.show(tab: "Codex") }
            } label: {
                Text(models.label(model: model, effort: effort))
                    .font(.system(size: 11.5))
                    .lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("选择模型和推理强度（从下一条消息开始生效）。强度越高越仔细，但也越慢。")
    }

    // MARK: 对话

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(chat.entries) { entry in
                        EntryView(entry: entry, chat: chat)
                            .id(entry.id)
                    }
                    if chat.isRunning {
                        RunningRow(chat: chat)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(12)
            }
            .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: chat.entries.count) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: chat.isRunning) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    private var emptyState: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: "sparkles")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(.tint)
                    .padding(.top, 24)
                Text("让 Codex 帮你改论文")
                    .font(.system(size: 15, weight: .semibold))
                Text("Codex 在项目的副本里修改文件。每一处修改都会先列出来：绿色是新增，红色是删除。你可以逐处接受或拒绝，接受的修改才会写进你的文件。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if chat.codexFound == false {
                    CodexMissingView()
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("可以试试：")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    ForEach(Self.suggestions, id: \.self) { s in
                        Button {
                            chat.draft = s
                            chat.focusToken += 1
                        } label: {
                            Text(s)
                                .font(.system(size: 12))
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.primary.opacity(0.05)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
        }
    }

    private static let suggestions = [
        "润色我选中的段落，让表达更学术、更简洁",
        "检查当前文件的语法、拼写和标点错误",
        "把摘要压缩到 200 词以内",
        "把文中的表格改成 booktabs 风格",
    ]

    // MARK: 底部

    @ViewBuilder
    private var bottomBars: some View {
        if chat.pendingCount > 0 {
            Divider()
            HStack(spacing: 8) {
                Circle().fill(Color.orange).frame(width: 7, height: 7)
                Text("\(chat.pendingCount) 处改动待审阅")
                    .font(.system(size: 12, weight: .medium))
                Spacer(minLength: 4)
                Button("全部拒绝") { chat.decideAll(accept: false) }
                    .controlSize(.small)
                Button("全部接受") { chat.decideAll(accept: true) }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        } else if workspace.compileErrorCount > 0 && !chat.isRunning {
            Divider()
            HStack(spacing: 8) {
                Image(systemName: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .font(.system(size: 11))
                Text("编译有 \(workspace.compileErrorCount) 个错误")
                    .font(.system(size: 12))
                Spacer(minLength: 4)
                Button("让 Codex 修复") { chat.send("请修复最近一次编译中的错误。") }
                    .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
    }

    private var inputArea: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .bottom, spacing: 6) {
                ZStack(alignment: .topLeading) {
                    ChatInputField(text: $chat.draft, height: $inputHeight, focusToken: chat.focusToken) {
                        chat.send()
                    }
                    .frame(height: min(max(inputHeight, 20), 180))
                    if chat.draft.isEmpty {
                        Text("让 Codex 修改…（⏎ 发送，⇧⏎ 换行）")
                            .font(.system(size: 13))
                            .foregroundStyle(.tertiary)
                            .padding(.leading, 5)
                            .padding(.top, 2)
                            .allowsHitTesting(false)
                    }
                }
                if chat.isRunning {
                    Button { chat.stop() } label: {
                        Image(systemName: "stop.circle.fill").font(.system(size: 20))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("停止")
                } else {
                    let empty = chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    Button { chat.send() } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 20))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(empty ? Color.secondary.opacity(0.5) : Color.accentColor)
                    .disabled(empty)
                    .help("发送（⏎）")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.13), lineWidth: 0.5))
            contextLine
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 9)
    }

    /// 告诉用户这条消息会附带哪些上下文
    private var contextLine: some View {
        HStack(spacing: 4) {
            if let f = workspace.activeFileURL {
                Image(systemName: "doc.text").font(.system(size: 9.5))
                Text(f.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text("· 第 \(workspace.cursorLine) 行")
                if workspace.selectionLength > 0 {
                    Text("· 附带选中的 \(workspace.selectionLength) 个字符").foregroundStyle(Color.accentColor)
                }
            }
            Spacer(minLength: 6)
            CodexQuotaBadge(store: quota)
                .layoutPriority(1)
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }
}

// MARK: - 单条记录

private struct EntryView: View {
    let entry: ChatEntry
    let chat: CodexChat

    var body: some View {
        switch entry.kind {
        case .user(let text):
            HStack {
                Spacer(minLength: 36)
                Text(text)
                    .font(.system(size: 13))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14)))
            }
        case .assistant(let text):
            MarkdownView(text: chat.renderMarkdown(text))
        case .reasoning(let text):
            ExpandableRow(symbol: "brain", title: Self.firstLine(text), detail: chat.renderMarkdown(text),
                          monospaced: false, state: .done)
        case .activity(let a):
            ExpandableRow(symbol: a.symbol, title: a.title, detail: a.detail, monospaced: a.isCommand, state: a.state)
        case .review(let set):
            ReviewCardView(set: set, chat: chat)
        case .error(let message):
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.system(size: 11))
                    .padding(.top, 2)
                Text(message)
                    .font(.system(size: 12))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(9)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.red.opacity(0.08)))
        case .notice(let text):
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
    }

    static func firstLine(_ s: String) -> String {
        let line = s.split(separator: "\n").first.map(String.init) ?? s
        return line.replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
    }
}

/// Codex 的思考、运行的命令等：一行摘要，点击展开详情
private struct ExpandableRow: View {
    let symbol: String
    let title: String
    let detail: String?
    let monospaced: Bool
    let state: ChatActivity.State
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                if detail != nil { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .opacity(detail == nil ? 0 : 1)
                        .frame(width: 9)
                    Image(systemName: symbol)
                        .font(.system(size: 10.5))
                        .frame(width: 14)
                    Text(title)
                        .font(monospaced ? .system(size: 11, design: .monospaced) : .system(size: 11.5))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                    switch state {
                    case .running: ProgressView().controlSize(.mini)
                    case .done: EmptyView()
                    case .failed:
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.red.opacity(0.8)).font(.system(size: 10))
                    }
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded, let detail {
                Group {
                    if monospaced {
                        CodeOutputView(text: detail)
                    } else {
                        MarkdownView(text: detail, size: 11.5)
                            .foregroundStyle(.secondary)
                            .padding(8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.04)))
                .padding(.leading, 15)
            }
        }
    }
}

/// 内容不需要上下滚动时，把上下滚动交给外面的对话列表
private final class PassthroughScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        let vertical = abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX)
        if vertical, let doc = documentView, doc.frame.height <= contentSize.height + 1 {
            nextResponder?.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

/// 命令输出：等宽、可选中，超过 maxHeight 时在框内上下滚动，长行左右滚动
private struct CodeOutputView: NSViewRepresentable {
    let text: String
    var maxHeight: CGFloat = 240
    var fontSize: CGFloat = 10.5

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = PassthroughScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .none

        let tv = NSTextView(usingTextLayoutManager: false)
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = false
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 6, height: 7)
        tv.isHorizontallyResizable = true
        tv.isVerticallyResizable = true
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.autoresizingMask = []
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.lineFragmentPadding = 2
        scroll.documentView = tv
        setText(tv)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTextView, tv.string != text else { return }
        setText(tv)
    }

    private func setText(_ tv: NSTextView) {
        tv.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        tv.sizeToFit()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let tv = nsView.documentView as? NSTextView,
              let lm = tv.layoutManager, let tc = tv.textContainer else { return nil }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let width = proposal.width ?? (used.width + tv.textContainerInset.width * 2)
        var height = used.height + tv.textContainerInset.height * 2
        // 老式（常显）滚动条会占一行高度，给它留出位置
        if nsView.scrollerStyle == .legacy, used.width + tv.textContainerInset.width * 2 > width {
            height += NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
        }
        return CGSize(width: width, height: min(ceil(height), maxHeight))
    }
}

private struct RunningRow: View {
    let chat: CodexChat

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(chat.statusText ?? "Codex 正在工作…")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            if let start = chat.runStarted {
                TimelineView(.periodic(from: start, by: 1)) { ctx in
                    Text(Self.format(ctx.date.timeIntervalSince(start)))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    static func format(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        return s < 60 ? "\(s) 秒" : "\(s / 60) 分 \(s % 60) 秒"
    }
}

// MARK: - Markdown

/// Codex 回复的简单 Markdown 渲染：行内格式、链接、标题、列表和代码块
struct MarkdownView: View {
    let text: String
    var size: CGFloat = 13

    private enum Block { case text(String), code(String) }

    private var blocks: [Block] {
        var out: [Block] = []
        var buffer: [String] = []
        var inCode = false
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                let chunk = buffer.joined(separator: "\n")
                if inCode { out.append(.code(chunk)) } else if !chunk.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.text(chunk)) }
                buffer.removeAll()
                inCode.toggle()
                continue
            }
            buffer.append(line)
        }
        let rest = buffer.joined(separator: "\n")
        if inCode { out.append(.code(rest)) } else if !rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.text(rest)) }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                switch block {
                case .text(let s):
                    Text(Self.attributed(s))
                        .font(.system(size: size))
                        .lineSpacing(2)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .code(let s):
                    ScrollView(.horizontal) {
                        Text(s)
                            .font(.system(size: size - 1.5, design: .monospaced))
                            .textSelection(.enabled)
                            .fixedSize()
                            .padding(8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.05)))
                }
            }
        }
    }

    static func attributed(_ s: String) -> AttributedString {
        let lines = s.trimmingCharacters(in: .newlines).components(separatedBy: "\n").map { line -> String in
            let trimmed = line.drop { $0 == " " }
            let indent = line.count - trimmed.count
            if trimmed.hasPrefix("#") {
                let title = trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                return title.isEmpty ? line : "**\(title)**"
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                return String(repeating: "  ", count: indent / 2) + (indent >= 2 ? "◦ " : "• ") + trimmed.dropFirst(2)
            }
            return line
        }
        let md = keepLaTeXBackslashes(lines.joined(separator: "\n"))
        if let a = try? AttributedString(markdown: md, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return a
        }
        return AttributedString(s)
    }
}

/// Markdown 会把 \( \_ \{ 这类“反斜杠 + 标点”当作转义，LaTeX 里的反斜杠就丢了；在行内代码之外把它们写成 \\
private func keepLaTeXBackslashes(_ s: String) -> String {
    let chars = Array(s)
    var out = ""
    out.reserveCapacity(chars.count + 8)
    var inCode = false
    for (i, c) in chars.enumerated() {
        if c == "`" { inCode.toggle() }
        if c == "\\", !inCode, i + 1 < chars.count, let a = chars[i + 1].asciiValue,
           (33...47).contains(a) || (58...64).contains(a) || (91...96).contains(a) || (123...126).contains(a) {
            out.append("\\\\")   // 写成 \\，Markdown 显示为一个反斜杠
        } else {
            out.append(c)
        }
    }
    return out
}

// MARK: - 改动审阅

private struct ReviewCardView: View {
    let set: ChangeSet
    let chat: CodexChat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "plusminus.circle")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Text("修改了 \(set.files.count) 个文件")
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 4)
                if set.pendingCount > 0 {
                    Button("全部拒绝") { chat.decideAll(set: set.id, accept: false) }
                        .controlSize(.small)
                    Button("全部接受") { chat.decideAll(set: set.id, accept: true) }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                } else {
                    Text(summary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            ForEach(set.files) { file in
                Divider()
                FileReviewView(setID: set.id, file: file, chat: chat)
            }
        }
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var summary: String {
        let all = set.files.flatMap(\.hunks)
        let a = all.filter { $0.status == .accepted }.count
        let r = all.filter { $0.status == .rejected }.count
        let c = all.filter { $0.status == .conflict }.count
        var parts: [String] = []
        if a > 0 { parts.append("已接受 \(a)") }
        if r > 0 { parts.append("已拒绝 \(r)") }
        if c > 0 { parts.append("冲突 \(c)") }
        return parts.joined(separator: " · ")
    }
}

private struct FileReviewView: View {
    let setID: UUID
    let file: FileReview
    let chat: CodexChat
    @State private var collapsed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Button { collapsed.toggle() } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .rotationEffect(.degrees(collapsed ? 0 : 90))
                        .frame(width: 12, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                Button { chat.openProjectFile(file.path) } label: {
                    Text(file.path)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .buttonStyle(.plain)
                .help("在编辑器中打开")
                if let badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                Spacer(minLength: 4)
                if file.added > 0 { Text("+\(file.added)").foregroundStyle(DiffColors.addedText) }
                if file.removed > 0 { Text("−\(file.removed)").foregroundStyle(DiffColors.removedText) }
            }
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.035))

            if !collapsed {
                switch file.kind {
                case .modified:
                    ForEach(file.hunks) { h in
                        HunkView(setID: setID, path: file.path, review: h, chat: chat, title: "第 \(h.hunk.oldStart + 1) 行")
                    }
                case .added:
                    if let h = file.hunks.first {
                        HunkView(setID: setID, path: file.path, review: h, chat: chat, title: "新建文件", lineLimit: 40)
                    }
                case .deleted:
                    if let h = file.hunks.first {
                        HunkView(setID: setID, path: file.path, review: h, chat: chat, title: "删除文件（会移到废纸篓）", lineLimit: 12)
                    }
                case .binary:
                    if let h = file.hunks.first {
                        HunkView(setID: setID, path: file.path, review: h, chat: chat, title: "二进制文件（例如图片）有变化", showsDiff: false)
                    }
                }
            }
        }
    }

    private var badge: String? {
        switch file.kind {
        case .modified: return nil
        case .added: return "新文件"
        case .deleted: return "删除"
        case .binary: return "二进制"
        }
    }
}

private struct HunkView: View {
    let setID: UUID
    let path: String
    let review: HunkReview
    let chat: CodexChat
    var title: String
    var lineLimit: Int = 400
    var showsDiff = true
    @State private var expanded = false

    private var decided: Bool { review.status == .accepted || review.status == .rejected }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Button { chat.reveal(path: path, hunk: review.hunk) } label: {
                    Text(title)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("在编辑器中定位")
                statusLabel
                Spacer(minLength: 4)
                if review.status == .pending || review.status == .conflict {
                    Button { chat.decide(set: setID, path: path, hunk: review.id, accept: false) } label: {
                        Label("拒绝", systemImage: "xmark")
                    }
                    .controlSize(.small)
                    .help("拒绝这处修改")
                    Button { chat.decide(set: setID, path: path, hunk: review.id, accept: true) } label: {
                        Label(review.status == .conflict ? "重试" : "接受", systemImage: "checkmark")
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .tint(.green)
                    .help("接受这处修改，写入文件")
                } else if showsDiff {
                    Button(expanded ? "收起" : "查看") { expanded.toggle() }
                        .buttonStyle(.link)
                        .font(.system(size: 11))
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 5)

            if review.status == .conflict {
                Text("对应的原文已经改变，无法自动应用。可以拒绝，或者手动修改后重试。")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 5)
            }
            if showsDiff && (!decided || expanded) {
                DiffLinesView(hunk: review.hunk, before: review.contextBefore, after: review.contextAfter, lineLimit: lineLimit)
                    .opacity(decided ? 0.55 : 1)
                    .padding(.bottom, 6)
            }
        }
    }

    @ViewBuilder
    private var statusLabel: some View {
        switch review.status {
        case .pending:
            EmptyView()
        case .accepted:
            Label("已接受", systemImage: "checkmark.circle.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.green)
        case .rejected:
            Label("已拒绝", systemImage: "xmark.circle")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        case .conflict:
            Label("冲突", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.orange)
        }
    }
}

enum DiffColors {
    static let removedLine = Color.red.opacity(0.10)
    static let removedWord = Color.red.opacity(0.30)
    static let addedLine = Color.green.opacity(0.12)
    static let addedWord = Color.green.opacity(0.34)
    static let removedText = Color(nsColor: .systemRed)
    static let addedText = Color(nsColor: .systemGreen)
}

/// 一处改动的逐行对比：上下文（灰）、删除（红）、新增（绿），行内具体改动的字词颜色更深
private struct DiffLinesView: View {
    let hunk: DiffHunk
    let before: [String]
    let after: [String]
    var lineLimit = 400

    var body: some View {
        let r = DiffRenderCache.shared.render(hunk)
        let removed = Array(r.removed.prefix(lineLimit))
        let added = Array(r.added.prefix(lineLimit))
        let hidden = (r.removed.count - removed.count) + (r.added.count - added.count)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(before.enumerated()), id: \.offset) { i, line in
                DiffLineRow(number: hunk.oldStart - before.count + i + 1, sign: " ", text: AttributedString(DiffRenderCache.display(line)), background: .clear)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(removed.enumerated()), id: \.offset) { i, line in
                DiffLineRow(number: hunk.oldStart + i + 1, sign: "−", text: line, background: DiffColors.removedLine, signColor: DiffColors.removedText)
            }
            ForEach(Array(added.enumerated()), id: \.offset) { i, line in
                DiffLineRow(number: hunk.newStart + i + 1, sign: "+", text: line, background: DiffColors.addedLine, signColor: DiffColors.addedText)
            }
            if hidden > 0 {
                Text("… 还有 \(hidden) 行")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 52)
                    .padding(.vertical, 2)
            }
            ForEach(Array(after.enumerated()), id: \.offset) { i, line in
                DiffLineRow(number: hunk.oldStart + hunk.oldLines.count + i + 1, sign: " ", text: AttributedString(DiffRenderCache.display(line)), background: .clear)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 11.5, design: .monospaced))
    }
}

private struct DiffLineRow: View {
    let number: Int
    let sign: String
    let text: AttributedString
    let background: Color
    var signColor: Color = .secondary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("\(number)")
                .foregroundStyle(.tertiary)
                .font(.system(size: 10, design: .monospaced))
                .frame(width: 34, alignment: .trailing)
                .padding(.trailing, 5)
            Text(sign)
                .foregroundStyle(signColor)
                .frame(width: 12, alignment: .leading)
            Text(text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 1.5)
        .padding(.trailing, 8)
        .background(background)
    }
}

/// 行内高亮的计算结果缓存（同一处改动不必每次重绘都重新计算）
@MainActor
final class DiffRenderCache {
    static let shared = DiffRenderCache()
    struct Rendered {
        var removed: [AttributedString]
        var added: [AttributedString]
    }
    private var cache: [DiffHunk: Rendered] = [:]

    func render(_ h: DiffHunk) -> Rendered {
        if let r = cache[h] { return r }
        var removed = h.oldLines.map { AttributedString(Self.display($0)) }
        var added = h.newLines.map { AttributedString(Self.display($0)) }
        if h.oldLines.count <= 300 && h.newLines.count <= 300 {
            for (i, j) in InlineDiff.pairs(old: h.oldLines, new: h.newLines) {
                guard let c = InlineDiff.changes(old: h.oldLines[i], new: h.newLines[j]) else { continue }
                removed[i] = Self.highlight(h.oldLines[i], c.old, DiffColors.removedWord)
                added[j] = Self.highlight(h.newLines[j], c.new, DiffColors.addedWord)
            }
        }
        let r = Rendered(removed: removed, added: added)
        if cache.count > 400 { cache.removeAll() }
        cache[h] = r
        return r
    }

    nonisolated static func display(_ s: String) -> String {
        s.isEmpty ? " " : s.replacingOccurrences(of: "\t", with: "    ")
    }

    private static func highlight(_ s: String, _ ranges: [Range<String.Index>], _ color: Color) -> AttributedString {
        var out = AttributedString()
        var i = s.startIndex
        for r in ranges {
            if i < r.lowerBound { out += AttributedString(display(String(s[i..<r.lowerBound]))) }
            var seg = AttributedString(display(String(s[r])))
            seg.backgroundColor = color
            out += seg
            i = r.upperBound
        }
        if i < s.endIndex { out += AttributedString(display(String(s[i...]))) }
        if out.characters.isEmpty { out = AttributedString(" ") }
        return out
    }
}

private struct CodexMissingView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("没有找到 Codex 命令行", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
            Text("安装 ChatGPT 桌面版后 XYZ TeXFlow 会自动使用其中的 Codex；也可以用 npm i -g @openai/codex 安装，或者在设置里指定 codex 的路径。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Button("打开 Codex 设置") { SettingsWindowController.shared.show(tab: "Codex") }
                .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.orange.opacity(0.08)))
    }
}

// MARK: - 输入框

/// 多行输入框：⏎ 发送，⇧⏎ / ⌥⏎ 换行；输入法组字时的回车不会发送
struct ChatInputField: NSViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    var focusToken: Int
    var onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        let tv = scroll.documentView as! NSTextView
        tv.delegate = context.coordinator
        tv.font = .systemFont(ofSize: 13)
        tv.textColor = .labelColor
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.textContainerInset = NSSize(width: 0, height: 2)
        tv.textContainer?.lineFragmentPadding = 5
        tv.string = text
        context.coordinator.textView = tv
        context.coordinator.lastFocus = focusToken
        DispatchQueue.main.async { context.coordinator.recalculate() }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        c.parent = self
        guard let tv = c.textView else { return }
        if tv.string != text && !tv.hasMarkedText() {
            tv.string = text
            c.undo.removeAllActions()   // 程序设置的内容（例如发送后清空）不再能撤销回去
            c.recalculate()
        }
        if c.lastFocus != focusToken {
            c.lastFocus = focusToken
            DispatchQueue.main.async {
                tv.window?.makeFirstResponder(tv)
                tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ChatInputField
        weak var textView: NSTextView?
        var lastFocus = 0
        /// 输入框单独的撤销记录，不和编辑器、窗口混在一起
        let undo = UndoManager()

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        init(_ parent: ChatInputField) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = textView else { return }
            parent.text = tv.string
            recalculate()
        }

        func recalculate() {
            guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
            lm.ensureLayout(for: tc)
            let h = ceil(lm.usedRect(for: tc).height + tv.textContainerInset.height * 2)
            if abs(parent.height - h) > 0.5 {
                let binding = parent.$height
                DispatchQueue.main.async { binding.wrappedValue = h }
            }
        }

        func textView(_ tv: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertNewline(_:)) {
                let flags = NSApp.currentEvent?.modifierFlags ?? []
                if flags.contains(.shift) || flags.contains(.option) {
                    tv.insertNewlineIgnoringFieldEditor(nil)
                } else {
                    parent.onSubmit()
                }
                return true
            }
            return false
        }
    }
}
