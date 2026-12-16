import AppKit
import SwiftUI
import TeXFlowCore

/// 欢迎、设置等普通窗口：⌘W 直接关闭
final class ClosableWindow: NSWindow {
    @objc func closeTabOrWindow(_ sender: Any?) { performClose(sender) }
}

// MARK: - 欢迎窗口

@MainActor
final class WelcomeWindowController: NSWindowController {
    static let shared = WelcomeWindowController()

    private init() {
        let window = ClosableWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 480),
                                    styleMask: [.titled, .closable, .fullSizeContentView],
                                    backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.title = "欢迎使用 XYZ TeXFlow"
        window.contentViewController = NSHostingController(rootView: WelcomeView())
        window.setContentSize(NSSize(width: 780, height: 480))
        window.center()
        super.init(window: window)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

struct WelcomeView: View {
    @State private var recents: [RecentProject] = ProjectStore.recentProjects()
    @State private var hovered: String?
    private let env = EnvironmentChecker.shared

    var body: some View {
        HStack(spacing: 0) {
            // 左侧
            VStack(spacing: 0) {
                Spacer().frame(height: 46)
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 112, height: 112)
                Text("XYZ TeXFlow")
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .padding(.top, 6)
                Text("简洁高效的 LaTeX 写作工具")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
                Spacer().frame(height: 30)
                VStack(spacing: 10) {
                    WelcomeButton(symbol: "plus.square.on.square", title: "新建项目…", shortcut: "⇧⌘N") {
                        NewProjectWindowController.show()
                    }
                    WelcomeButton(symbol: "folder", title: "打开文件或文件夹…", shortcut: "⌘O") {
                        WorkspaceManager.shared.showOpenPanel()
                    }
                }
                .padding(.horizontal, 40)
                Spacer()
                environmentStatus
                    .padding(.bottom, 16)
                    .padding(.horizontal, 20)
            }
            .frame(width: 340)

            Divider()

            // 右侧：最近项目
            VStack(alignment: .leading, spacing: 0) {
                Text("最近打开")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 18)
                    .padding(.top, 40)
                    .padding(.bottom, 8)
                if recents.isEmpty {
                    VStack(spacing: 8) {
                        Spacer()
                        Image(systemName: "clock")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(.tertiary)
                        Text("还没有最近打开的项目").foregroundStyle(.secondary)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(recents) { r in
                                RecentRow(project: r, hovered: hovered == r.path)
                                    .onHover { hovered = $0 ? r.path : (hovered == r.path ? nil : hovered) }
                                    .onTapGesture { WorkspaceManager.shared.open(url: URL(fileURLWithPath: r.path)) }
                                    .contextMenu {
                                        Button("打开") { WorkspaceManager.shared.open(url: URL(fileURLWithPath: r.path)) }
                                        Button("在访达中显示") {
                                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: r.path)])
                                        }
                                        Divider()
                                        Button("从列表中移除") {
                                            ProjectStore.removeRecent(r.path)
                                            recents = ProjectStore.recentProjects()
                                        }
                                    }
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 12)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.primary.opacity(0.025))
        }
        .frame(width: 780, height: 480)
        .onReceive(NotificationCenter.default.publisher(for: .recentProjectsChanged)) { _ in
            recents = ProjectStore.recentProjects()
        }
    }

    /// 左下角：TeX 和 Codex 是否就绪
    private var environmentStatus: some View {
        VStack(alignment: .leading, spacing: 4) {
            statusLine("TeX", env.tex, fallback: "正在检测 TeX…")
            statusLine("Codex", env.codex, fallback: "正在检测 Codex…")
            HStack(spacing: 10) {
                if env.tex?.level == .missing, let url = env.tex?.link {
                    Link("下载 MacTeX", destination: url)
                        .foregroundStyle(Color.accentColor)
                }
                Button(env.checking ? "正在检测…" : "检测环境…") {
                    SettingsWindowController.shared.show(tab: "通用")
                    env.check()
                }
                .buttonStyle(.link)
                .foregroundStyle(Color.accentColor)
                .disabled(env.checking)
            }
            .padding(.leading, 18)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { env.checkIfNeeded() }
    }

    private func statusLine(_ title: String, _ report: ToolReport?, fallback: String) -> some View {
        HStack(spacing: 5) {
            ToolStatusIcon(level: env.checking ? nil : report?.level, size: 11)
                .frame(width: 13)
            Text(report.map { "\(title)：\($0.headline)" } ?? fallback)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .help(report?.path ?? "")
    }
}

struct WelcomeButton: View {
    let symbol: String
    let title: String
    let shortcut: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 20)
                Text(title).font(.system(size: 13, weight: .medium))
                Spacer()
                Text(shortcut).font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.09 : 0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct RecentRow: View {
    let project: RecentProject
    let hovered: Bool

    var body: some View {
        let url = URL(fileURLWithPath: project.path)
        let exists = FileManager.default.fileExists(atPath: project.path)
        HStack(spacing: 10) {
            Image(systemName: "folder.fill")
                .font(.system(size: 20))
                .foregroundStyle(exists ? Color.accentColor.opacity(0.85) : Color.secondary.opacity(0.5))
            VStack(alignment: .leading, spacing: 2) {
                Text(url.lastPathComponent)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(exists ? Color.primary : Color.secondary)
                Text(url.deletingLastPathComponent().abbreviatedPath)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Text(project.lastOpened.formatted(.relative(presentation: .named)))
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(hovered ? Color.primary.opacity(0.07) : Color.clear))
        .contentShape(Rectangle())
    }
}

// MARK: - 新建项目

@MainActor
final class NewProjectWindowController: NSWindowController {
    private static var current: NewProjectWindowController?

    static func show() {
        if let c = current {
            c.window?.makeKeyAndOrderFront(nil)
            return
        }
        let c = NewProjectWindowController()
        current = c
        c.showWindow(nil)
        c.window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private init() {
        let window = ClosableWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 520),
                                    styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "新建项目"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.contentViewController = NSHostingController(rootView: NewProjectView(
            onCreate: { [weak self] template, name, parent in self?.create(template, name: name, parent: parent) },
            onCancel: { [weak self] in self?.window?.performClose(nil) }))
        window.center()
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            MainActor.assumeIsolated { NewProjectWindowController.current = nil }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func create(_ template: ProjectTemplate, name: String, parent: URL) {
        do {
            let root = try ProjectTemplates.create(template, name: name, in: parent)
            UserDefaults.standard.set(parent.path, forKey: SettingsKey.lastProjectParent)
            window?.close()
            let main = root.appendingPathComponent(template.mainFile)
            var state = ProjectStore.state(for: root)
            state.mainFile = template.mainFile
            state.openTabs = [template.mainFile]
            state.activeFile = template.mainFile
            ProjectStore.save(state, for: root)
            WorkspaceManager.shared.openProject(root, file: main)
        } catch {
            let alert = NSAlert()
            alert.messageText = "无法创建项目"
            alert.informativeText = error.localizedDescription
            if let w = window { alert.beginSheetModal(for: w) } else { alert.runModal() }
        }
    }
}

struct NewProjectView: View {
    let onCreate: (ProjectTemplate, String, URL) -> Void
    let onCancel: () -> Void
    @State private var selected: ProjectTemplate = ProjectTemplates.chinese
    @State private var name = "新项目"
    @State private var parent: URL = {
        if let p = UserDefaults.standard.string(forKey: SettingsKey.lastProjectParent),
           FileManager.default.fileExists(atPath: p) {
            return URL(fileURLWithPath: p)
        }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory())
    }()

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var nameValid: Bool { !trimmedName.isEmpty && !trimmedName.contains("/") && !trimmedName.hasPrefix(".") }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("选择模板").font(.system(size: 13, weight: .semibold))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(ProjectTemplates.all) { t in
                    TemplateCard(template: t, selected: t == selected)
                        .onTapGesture { selected = t }
                }
            }
            Divider()
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Text("项目名称").gridColumnAlignment(.trailing)
                    TextField("项目名称", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 320)
                }
                GridRow {
                    Text("位置")
                    HStack {
                        Text(parent.abbreviatedPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("选择…") { chooseParent() }
                    }
                }
                GridRow {
                    Text("")
                    Text("将创建文件夹：\(parent.appendingPathComponent(trimmedName).abbreviatedPath)")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .font(.system(size: 13))
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("取消", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("创建") { onCreate(selected, trimmedName, parent) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!nameValid)
            }
        }
        .padding(24)
        .frame(width: 640, height: 520)
    }

    private func chooseParent() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = parent
        panel.prompt = "选择"
        if panel.runModal() == .OK, let u = panel.url { parent = u }
    }
}

struct TemplateCard: View {
    let template: ProjectTemplate
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: template.symbol)
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(selected ? Color.white : Color.accentColor)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Color.accentColor : Color.accentColor.opacity(0.12)))
            VStack(alignment: .leading, spacing: 3) {
                Text(template.title).font(.system(size: 13, weight: .semibold))
                Text(template.subtitle).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(Color.primary.opacity(selected ? 0.07 : 0.03)))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
            .strokeBorder(selected ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: selected ? 2 : 0.5))
        .contentShape(Rectangle())
    }
}
