import AppKit
import UniformTypeIdentifiers
import TeXFlowCore

/// 管理所有项目窗口
@MainActor
final class WorkspaceManager {
    static let shared = WorkspaceManager()
    private(set) var controllers: [WorkspaceWindowController] = []
    var isTerminating = false

    func openProject(_ root: URL, file: URL? = nil) {
        let r = root.standardizedFileURL
        if let c = controllers.first(where: { $0.workspace.rootURL == r }) {
            c.window?.makeKeyAndOrderFront(nil)
            if let f = file { c.workspace.openFile(f) }
            return
        }
        let ws = Workspace(root: r)
        let c = WorkspaceWindowController(workspace: ws)
        c.onClose = { [weak self] closed in
            guard let self else { return }
            self.controllers.removeAll { $0 === closed }
            if !self.isTerminating {
                self.saveOpenProjects()
                if self.controllers.isEmpty {
                    DispatchQueue.main.async { WelcomeWindowController.shared.show() }
                }
            }
        }
        controllers.append(c)
        c.present()
        if let f = file?.standardizedFileURL, f != ws.activeFileURL { ws.openFile(f) }
        ProjectStore.noteOpened(r)
        saveOpenProjects()
        WelcomeWindowController.shared.close()
        NSDocumentController.shared.noteNewRecentDocumentURL(r)
    }

    /// 打开文件或文件夹
    func open(url: URL) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            let alert = NSAlert()
            alert.messageText = "找不到「\(url.lastPathComponent)」"
            alert.informativeText = "它可能已被移动或删除。"
            alert.runModal()
            ProjectStore.removeRecent(url.path)
            return
        }
        if isDir.boolValue {
            openProject(url)
            return
        }
        let file = url.standardizedFileURL
        if let c = controllers.first(where: { file.isDescendant(of: $0.workspace.rootURL) }) {
            c.window?.makeKeyAndOrderFront(nil)
            c.workspace.openFile(file)
            return
        }
        openProject(projectRoot(for: file), file: file)
    }

    /// 根据打开的 .tex 文件推断项目文件夹
    func projectRoot(for file: URL) -> URL {
        let dir = file.deletingLastPathComponent()
        if let text = try? SourceDocument.read(url: file).text {
            let magic = MagicComments.parse(text)
            if let root = magic.root, !root.isEmpty {
                let rootURL = URL(fileURLWithPath: root, relativeTo: dir).standardizedFileURL
                return rootURL.deletingLastPathComponent()
            }
            if Workspace.hasDocumentClass(text) { return dir }
        }
        // 例如 chapters/xxx.tex：上一级目录里有主文件
        let parent = dir.deletingLastPathComponent()
        if parent.path != dir.path, Self.directoryHasMainFile(parent), !Self.directoryHasMainFile(dir) {
            return parent
        }
        return dir
    }

    private static func directoryHasMainFile(_ dir: URL) -> Bool {
        guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return false }
        return items.contains { $0.pathExtension.lowercased() == "tex" && ProjectScanner.containsDocumentClass($0) }
    }

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "选择一个 .tex 文件或项目文件夹"
        panel.prompt = "打开"
        var types: [UTType] = [.folder]
        for ext in ["tex", "ltx", "bib", "sty", "cls"] {
            if let t = UTType(filenameExtension: ext) { types.append(t) }
        }
        panel.allowedContentTypes = types
        if let last = UserDefaults.standard.string(forKey: SettingsKey.lastProjectParent) {
            panel.directoryURL = URL(fileURLWithPath: last)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url: url)
    }

    func saveOpenProjects() {
        ProjectStore.openProjects = controllers.map { $0.workspace.rootURL.path }
    }

    func restoreOpenProjects() -> Bool {
        let paths = ProjectStore.openProjects
        var opened = false
        for p in paths where FileManager.default.fileExists(atPath: p) {
            openProject(URL(fileURLWithPath: p))
            opened = true
        }
        return opened
    }

    var activeWorkspace: Workspace? {
        if let key = NSApp.keyWindow, let c = controllers.first(where: { $0.window === key }) { return c.workspace }
        if let main = NSApp.mainWindow, let c = controllers.first(where: { $0.window === main }) { return c.workspace }
        return nil
    }
}
