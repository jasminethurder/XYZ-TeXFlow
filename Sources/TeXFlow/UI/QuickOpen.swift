import AppKit
import SwiftUI
import TeXFlowCore

/// 可以成为主窗口焦点的无边框面板
final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// ⇧⌘O 快速打开项目中的文件（模糊匹配）
@MainActor
final class QuickOpenController: NSObject, NSWindowDelegate {
    private static var current: QuickOpenController?
    private let panel: KeyablePanel
    private weak var parentWindow: NSWindow?

    static func show(for workspace: Workspace) {
        current?.close()
        let c = QuickOpenController(workspace: workspace)
        current = c
        c.present()
    }

    private init(workspace: Workspace) {
        panel = KeyablePanel(contentRect: NSRect(x: 0, y: 0, width: 580, height: 380),
                             styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
        parentWindow = workspace.window
        super.init()
        let root = workspace.rootURL
        let files = ProjectScanner.flatten(workspace.fileTree)
            .filter { !$0.isDirectory }
            .map { QuickOpenFile(url: $0.url, path: $0.url.path(relativeTo: root), kind: $0.kind) }
            .sorted { a, b in
                let ra = a.kind == .tex ? 0 : (a.kind.isEditable ? 1 : 2)
                let rb = b.kind == .tex ? 0 : (b.kind.isEditable ? 1 : 2)
                return ra != rb ? ra < rb : a.path.localizedStandardCompare(b.path) == .orderedAscending
            }
        let view = QuickOpenView(files: files, onOpen: { [weak self, weak workspace] url in
            self?.close()
            workspace?.openFile(url)
            workspace?.editorHost?.focusEditor()
        }, onCancel: { [weak self] in self?.close() })
        let host = NSHostingView(rootView: view)
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = true
        panel.isMovableByWindowBackground = false
        panel.delegate = self
    }

    private func present() {
        if let w = parentWindow {
            let f = w.frame
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.maxY - size.height - 110))
            w.addChildWindow(panel, ordered: .above)
        } else {
            panel.center()
        }
        panel.makeKeyAndOrderFront(nil)
    }

    private var becameKey = false

    func windowDidBecomeKey(_ notification: Notification) {
        becameKey = true
    }

    func windowDidResignKey(_ notification: Notification) {
        // 只有真正拿到过键盘焦点后再失去（点了别处）才关闭
        guard becameKey else { return }
        close()
    }

    func close() {
        panel.delegate = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        if Self.current === self { Self.current = nil }
    }
}

struct QuickOpenFile: Identifiable {
    let url: URL
    let path: String
    let kind: FileKind
    var id: URL { url }
}

struct QuickOpenView: View {
    let files: [QuickOpenFile]
    let onOpen: (URL) -> Void
    let onCancel: () -> Void
    @State private var query = ""
    @State private var selected = 0
    @FocusState private var focused: Bool

    private var results: [QuickOpenFile] {
        if query.isEmpty { return Array(files.prefix(60)) }
        let q = query.replacingOccurrences(of: " ", with: "")
        var scored: [(Int, QuickOpenFile)] = []
        for f in files {
            if let s = FuzzyMatcher.score(f.path, query: q) {
                var bonus = 0
                if let nameScore = FuzzyMatcher.score(f.url.lastPathComponent, query: q) { bonus = nameScore / 2 + 50 }
                if f.kind == .tex { bonus += 10 }
                scored.append((s + bonus, f))
            }
        }
        return scored.sorted { $0.0 > $1.0 }.prefix(60).map(\.1)
    }

    var body: some View {
        let items = results
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                TextField("快速打开文件…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .focused($focused)
                    .onSubmit {
                        if selected < items.count { onOpen(items[selected].url) }
                    }
                    .onKeyPress(.downArrow) {
                        selected = min(selected + 1, max(0, items.count - 1))
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        selected = max(selected - 1, 0)
                        return .handled
                    }
                    .onExitCommand { onCancel() }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            Divider()
            if items.isEmpty {
                Text("没有匹配的文件")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { idx, f in
                                QuickOpenRow(file: f, selected: idx == selected)
                                    .id(idx)
                                    .contentShape(Rectangle())
                                    .onTapGesture { onOpen(f.url) }
                            }
                        }
                        .padding(6)
                    }
                    .onChange(of: selected) { _, s in proxy.scrollTo(s) }
                }
            }
        }
        .frame(width: 580, height: 380)
        .floatingCard(cornerRadius: 14)
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in selected = 0 }
    }
}

struct QuickOpenRow: View {
    let file: QuickOpenFile
    let selected: Bool

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: file.kind.symbol)
                .font(.system(size: 13))
                .foregroundStyle(selected ? Color.white : Color(nsColor: file.kind.tint))
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(file.url.lastPathComponent)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? Color.white : Color.primary)
                let dir = (file.path as NSString).deletingLastPathComponent
                if !dir.isEmpty {
                    Text(dir)
                        .font(.system(size: 11))
                        .foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? Color.accentColor : Color.clear))
    }
}
