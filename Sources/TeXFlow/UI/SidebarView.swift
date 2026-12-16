import SwiftUI
import TeXFlowCore

/// 左侧边栏：文件 / 大纲 / 问题 / 搜索
struct SidebarView: View {
    let workspace: Workspace

    var body: some View {
        VStack(spacing: 0) {
            SidebarTabStrip(workspace: workspace)
            Divider().opacity(0.6)
            Group {
                switch workspace.sidebarTab {
                case .files: FileTreeView(workspace: workspace)
                case .outline: OutlineListView(workspace: workspace)
                case .issues: IssuesListView(workspace: workspace)
                case .search: SearchPanelView(workspace: workspace)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct SidebarTabStrip: View {
    let workspace: Workspace

    private var issueCount: Int {
        workspace.issues.filter { $0.severity == .error || $0.severity == .warning }.count
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(SidebarTab.allCases) { tab in
                let selected = workspace.sidebarTab == tab
                Button {
                    workspace.sidebarTab = tab
                    if tab == .search { workspace.focusSearchToken += 1 }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 13, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                            .frame(width: 34, height: 26)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(selected ? Color.accentColor.opacity(0.14) : Color.clear))
                        if tab == .issues && issueCount > 0 {
                            let hasError = workspace.issues.contains { $0.severity == .error }
                            Text(issueCount > 99 ? "99+" : "\(issueCount)")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .frame(minWidth: 15, minHeight: 15)
                                .background(Capsule().fill(hasError ? Color.red : Color.orange))
                                .offset(x: 4, y: -3)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tab.title)
                .accessibilityLabel(tab.title)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 文件

struct FileTreeView: View {
    let workspace: Workspace
    @State private var selection: Set<URL> = []

    private func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }

    var body: some View {
        List(selection: $selection) {
            Section {
                OutlineGroup(workspace.fileTree, children: \.children) { node in
                    FileRow(node: node, workspace: workspace)
                }
            } header: {
                HStack {
                    Text(workspace.displayName).lineLimit(1)
                    Spacer()
                    Button { workspace.createFile(in: nil) } label: { Image(systemName: "doc.badge.plus") }
                        .buttonStyle(.plain).help("新建文件")
                    Button { workspace.createFolder(in: nil) } label: { Image(systemName: "folder.badge.plus") }
                        .buttonStyle(.plain).help("新建文件夹")
                }
            }
        }
        .listStyle(.sidebar)
        .contextMenu(forSelectionType: URL.self) { urls in
            menu(for: urls)
        } primaryAction: { urls in
            for u in urls where !isDirectory(u) { workspace.openFile(u) }
        }
        .onChange(of: selection) { _, new in
            guard new.count == 1, let u = new.first, !isDirectory(u), u != workspace.activeFileURL else { return }
            workspace.openFile(u)
        }
        .onChange(of: workspace.activeFileURL, initial: true) { _, active in
            if let active, selection != [active] { selection = [active] }
        }
    }

    @ViewBuilder
    private func menu(for urls: Set<URL>) -> some View {
        if urls.count == 1, let u = urls.first {
            let dir = isDirectory(u)
            if !dir {
                Button("打开") { workspace.openFile(u) }
                if u.pathExtension.lowercased() == "tex" {
                    Button("设为主文件") { workspace.setMainFile(u) }
                }
                Divider()
            }
            Button("新建文件…") { workspace.createFile(in: dir ? u : u.deletingLastPathComponent()) }
            Button("新建文件夹…") { workspace.createFolder(in: dir ? u : u.deletingLastPathComponent()) }
            Divider()
            Button("重命名…") { workspace.rename(u) }
            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
            Button("拷贝相对路径") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(u.path(relativeTo: workspace.rootURL), forType: .string)
            }
            Divider()
            Button("移到废纸篓", role: .destructive) { workspace.moveToTrash(u) }
        } else if urls.isEmpty {
            Button("新建文件…") { workspace.createFile(in: nil) }
            Button("新建文件夹…") { workspace.createFolder(in: nil) }
            Divider()
            Button("在访达中打开项目文件夹") { NSWorkspace.shared.open(workspace.rootURL) }
        }
    }
}

struct FileRow: View {
    let node: FileNode
    let workspace: Workspace

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: node.kind == .folder ? "folder.fill" : node.kind.symbol)
                .font(.system(size: 12))
                .foregroundStyle(Color(nsColor: node.kind.tint))
                .frame(width: 16)
            Text(node.name)
                .lineLimit(1)
                .truncationMode(.middle)
            if workspace.mainFileURL == node.url {
                Text("主文件")
                    .font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                    .foregroundStyle(Color.accentColor)
            }
            Spacer(minLength: 0)
            if workspace.dirtyFiles.contains(node.url) {
                Circle().fill(Color.secondary).frame(width: 6, height: 6)
            }
        }
        .onDrag { NSItemProvider(object: node.url as NSURL) }
    }
}

// MARK: - 大纲

struct OutlineListView: View {
    let workspace: Workspace

    var body: some View {
        if workspace.outline.isEmpty {
            SidebarEmptyView(symbol: "list.bullet.indent", title: "没有章节",
                             message: "使用 \\section、\\subsection 等命令后，文档结构会显示在这里。")
        } else {
            let current = workspace.currentOutlineItemID
            ScrollViewReader { proxy in
                List {
                    ForEach(workspace.outline) { item in
                        OutlineRow(item: item, isCurrent: item.id == current)
                            .padding(.leading, CGFloat(item.depth) * 12)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                workspace.openFile(item.fileURL, line: item.line, flash: true)
                                workspace.editorHost?.focusEditor()
                            }
                            .listRowBackground(item.id == current
                                ? RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.13)).padding(.horizontal, 8)
                                : nil)
                            .id(item.id)
                    }
                }
                .listStyle(.sidebar)
                .onChange(of: current) { _, id in
                    if let id { withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id) } }
                }
            }
        }
    }
}

struct OutlineRow: View {
    let item: OutlineItem
    let isCurrent: Bool

    private var symbol: String {
        switch item.kind {
        case .part: return "rectangle.stack"
        case .chapter: return "book.closed"
        case .section: return "number"
        case .subsection: return "textformat.size"
        case .subsubsection, .paragraph, .subparagraph: return "text.alignleft"
        case .frame: return "rectangle.on.rectangle"
        case .figure: return "photo"
        case .table: return "tablecells"
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 10.5))
                .foregroundStyle(item.kind.isFloat ? Color.secondary : Color.accentColor.opacity(0.85))
                .frame(width: 15)
            Text(item.title.isEmpty ? "（无标题）" : item.title)
                .font(.system(size: item.kind.isFloat ? 11.5 : 12.5,
                              weight: item.kind.level <= 1 ? .semibold : (isCurrent ? .medium : .regular)))
                .foregroundStyle(item.kind.isFloat ? Color.secondary : Color.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .help(item.title)
    }
}

// MARK: - 问题

struct IssuesListView: View {
    let workspace: Workspace
    @AppStorage("issues.showBadBoxes") private var showBadBoxes = false

    var body: some View {
        VStack(spacing: 0) {
            let visible = workspace.issues.filter { showBadBoxes || $0.severity != .badBox }
            if visible.isEmpty {
                if case .idle = workspace.compileStatus, workspace.issues.isEmpty, !workspace.loadedPreviousLog {
                    SidebarEmptyView(symbol: "checkmark.seal", title: "还没有编译", message: "按 ⌘R 编译后，错误和警告会显示在这里。")
                } else {
                    SidebarEmptyView(symbol: "checkmark.seal", title: "没有错误或警告",
                                     message: workspace.issues.isEmpty ? "文档编译得很干净。" : "只有排版盒子（Overfull/Underfull）提示。")
                }
            } else {
                List {
                    ForEach(IssueSeverity.allCases, id: \.self) { sev in
                        let items = visible.filter { $0.severity == sev }
                        if !items.isEmpty {
                            Section("\(sev.title)（\(items.count)）") {
                                ForEach(items) { issue in
                                    IssueRow(issue: issue, root: workspace.rootURL)
                                        .contentShape(Rectangle())
                                        .onTapGesture { workspace.goToIssue(issue) }
                                }
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
            }
            Divider()
            HStack {
                Toggle("显示排版盒子提示", isOn: $showBadBoxes)
                    .toggleStyle(.checkbox)
                Spacer()
                Button(workspace.showLog ? "隐藏日志" : "完整日志") { workspace.showLog.toggle() }
                    .buttonStyle(.link)
            }
            .font(.system(size: 11))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
    }
}

struct IssueRow: View {
    let issue: WorkspaceIssue
    let root: URL

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: issue.severity.symbolName)
                .font(.system(size: 11))
                .foregroundStyle(Color(nsColor: issue.severity.color))
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.title)
                    .font(.system(size: 12))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if issue.explanation != nil {
                    Text(issue.message)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let url = issue.fileURL {
                    Text(url.path(relativeTo: root) + (issue.line.map { ":\($0)" } ?? ""))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(.vertical, 2)
        .help([issue.message, issue.detail].compactMap { $0 }.joined(separator: "\n\n"))
    }
}

// MARK: - 搜索

struct SearchPanelView: View {
    @Bindable var workspace: Workspace
    @FocusState private var focused: Bool

    private var grouped: [(URL, [SearchResult])] {
        var order: [URL] = []
        var dict: [URL: [SearchResult]] = [:]
        for r in workspace.searchResults {
            if dict[r.fileURL] == nil { order.append(r.fileURL) }
            dict[r.fileURL, default: []].append(r)
        }
        return order.map { ($0, dict[$0] ?? []) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("在项目中搜索", text: $workspace.searchQuery)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { workspace.runSearch() }
                if !workspace.searchQuery.isEmpty {
                    Button { workspace.searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
                Toggle(isOn: $workspace.searchCaseSensitive) {
                    Text("Aa").font(.system(size: 11, weight: .semibold))
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help("区分大小写")
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
            .padding(10)

            if workspace.searchQuery.isEmpty {
                SidebarEmptyView(symbol: "magnifyingglass", title: "搜索整个项目", message: "在所有 .tex、.bib 等文本文件中查找。")
            } else if workspace.searchResults.isEmpty && !workspace.isSearching {
                SidebarEmptyView(symbol: "questionmark.circle", title: "没有找到结果", message: "换个关键词试试。")
            } else {
                HStack {
                    Text("\(workspace.searchResults.count) 个结果，\(grouped.count) 个文件")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if workspace.isSearching { ProgressView().controlSize(.mini) }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 4)
                List {
                    ForEach(grouped, id: \.0) { url, results in
                        Section(url.path(relativeTo: workspace.rootURL)) {
                            ForEach(results) { r in
                                SearchResultRow(result: r)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        workspace.openFile(r.fileURL, line: r.line, column: r.matchLocation + 1,
                                                           length: r.matchLength, flash: true)
                                    }
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
            }
        }
        .task(id: "\(workspace.searchQuery)|\(workspace.searchCaseSensitive)") {
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { workspace.runSearch() }
        }
        .onAppear { focused = true }
        .onChange(of: workspace.focusSearchToken) { _, _ in focused = true }
    }
}

struct SearchResultRow: View {
    let result: SearchResult

    var body: some View {
        let ns = result.lineText as NSString
        let loc = min(result.matchLocation, ns.length)
        let len = min(result.matchLength, ns.length - loc)
        let startCut = max(0, loc - 40)
        var before = ns.substring(with: NSRange(location: startCut, length: loc - startCut))
        if startCut == 0 { before = String(before.drop(while: { $0 == " " || $0 == "\t" })) } else { before = "…" + before }
        let match = ns.substring(with: NSRange(location: loc, length: len))
        let after = ns.substring(from: loc + len)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("\(result.line)")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(minWidth: 26, alignment: .trailing)
            (Text(before) + Text(match).bold().foregroundColor(.accentColor) + Text(after))
                .font(.system(size: 12))
                .lineLimit(1)
        }
    }
}

struct SidebarEmptyView: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
    }
}
