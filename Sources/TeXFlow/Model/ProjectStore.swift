import Foundation

/// 每个项目单独记住的状态（主文件、打开的标签页、光标位置、引擎等）。
struct ProjectState: Codable {
    var mainFile: String?
    var openTabs: [String] = []
    var activeFile: String?
    var engine: EngineChoice = .auto
    var cursor: [String: Int] = [:]
    var showPDF: Bool = true
    /// 新增字段必须是可选的，否则旧版本保存的状态会解码失败
    var showCodex: Bool?
}

struct RecentProject: Codable, Identifiable, Hashable {
    var path: String
    var lastOpened: Date
    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }
    var name: String { url.lastPathComponent }
}

enum ProjectStore {
    private static let statesKey = "projectStates"
    private static let recentsKey = "recentProjects"
    private static let openKey = "openProjects"

    /// 同一个文件夹的不同写法（/private/tmp 与 /tmp、末尾斜杠等）统一成一个键
    private static func key(_ root: URL) -> String { root.standardizedFileURL.path }

    static func state(for root: URL) -> ProjectState {
        let all = UserDefaults.standard.dictionary(forKey: statesKey) as? [String: Data] ?? [:]
        guard let data = all[key(root)], let s = try? JSONDecoder().decode(ProjectState.self, from: data) else {
            return ProjectState()
        }
        return s
    }

    static func save(_ state: ProjectState, for root: URL) {
        var all = UserDefaults.standard.dictionary(forKey: statesKey) as? [String: Data] ?? [:]
        if let data = try? JSONEncoder().encode(state) { all[key(root)] = data }
        // 控制数量
        if all.count > 200 {
            let recents = Set(recentProjects().map(\.path))
            all = all.filter { recents.contains($0.key) }
        }
        UserDefaults.standard.set(all, forKey: statesKey)
    }

    static func recentProjects() -> [RecentProject] {
        guard let data = UserDefaults.standard.data(forKey: recentsKey),
              let list = try? JSONDecoder().decode([RecentProject].self, from: data) else { return [] }
        return list.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func noteOpened(_ root: URL) {
        var list = recentProjects().filter { $0.path != root.path }
        list.insert(RecentProject(path: root.path, lastOpened: Date()), at: 0)
        if list.count > 15 { list = Array(list.prefix(15)) }
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: recentsKey) }
        NotificationCenter.default.post(name: .recentProjectsChanged, object: nil)
    }

    static func removeRecent(_ path: String) {
        let list = recentProjects().filter { $0.path != path }
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: recentsKey) }
        NotificationCenter.default.post(name: .recentProjectsChanged, object: nil)
    }

    static func clearRecents() {
        UserDefaults.standard.removeObject(forKey: recentsKey)
        NotificationCenter.default.post(name: .recentProjectsChanged, object: nil)
    }

    /// 退出时打开着的项目（下次启动恢复）
    static var openProjects: [String] {
        get { UserDefaults.standard.stringArray(forKey: openKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: openKey) }
    }
}

extension Notification.Name {
    static let recentProjectsChanged = Notification.Name("TeXFlowRecentProjectsChanged")
}

extension URL {
    /// 相对于 base 的路径（若不在 base 内则返回绝对路径）
    func path(relativeTo base: URL) -> String {
        let p = standardizedFileURL.path
        var b = base.standardizedFileURL.path
        if !b.hasSuffix("/") { b += "/" }
        if p.hasPrefix(b) { return String(p.dropFirst(b.count)) }
        return p
    }

    var abbreviatedPath: String {
        (path as NSString).abbreviatingWithTildeInPath
    }

    func isDescendant(of dir: URL) -> Bool {
        var d = dir.standardizedFileURL.path
        if !d.hasSuffix("/") { d += "/" }
        return standardizedFileURL.path.hasPrefix(d)
    }
}
