import AppKit
import Observation
import TeXFlowCore

// MARK: - 数据

enum ReviewStatus: String, Codable {
    case pending, accepted, rejected, conflict
}

struct HunkReview: Codable, Identifiable, Hashable {
    var id: Int
    var hunk: DiffHunk
    var status: ReviewStatus = .pending
    /// 改动前后各两行原文，显示时作为上下文
    var contextBefore: [String] = []
    var contextAfter: [String] = []
}

/// 一个文件的改动。修改的文件按处（hunk）决定；新建、删除、二进制文件整体决定（只有一个 hunk）。
struct FileReview: Codable, Identifiable {
    var path: String
    var kind: ShadowWorkspace.Change.Kind
    var baseText: String?
    var hunks: [HunkReview]
    var id: String { path }

    var added: Int { hunks.reduce(0) { $0 + $1.hunk.added } }
    var removed: Int { hunks.reduce(0) { $0 + $1.hunk.removed } }
    var pendingCount: Int { hunks.filter { $0.status == .pending }.count }
}

struct ChangeSet: Codable, Identifiable {
    var id = UUID()
    var files: [FileReview]
    var pendingCount: Int { files.reduce(0) { $0 + $1.pendingCount } }
    var hunkCount: Int { files.reduce(0) { $0 + $1.hunks.count } }
}

struct ChatActivity: Codable, Hashable {
    enum State: String, Codable { case running, done, failed }
    var itemID: String
    var symbol: String
    var title: String
    var isCommand: Bool
    var detail: String?
    var state: State
}

struct ChatEntry: Codable, Identifiable {
    enum Kind: Codable {
        case user(String)
        case assistant(String)
        case reasoning(String)
        case activity(ChatActivity)
        case review(ChangeSet)
        case error(String)
        case notice(String)
    }
    var id = UUID()
    var kind: Kind
}

private struct ChatArchive: Codable {
    var threadID: String?
    var entries: [ChatEntry]
    /// 已经把审阅结果告诉过 Codex 的那几轮（可选：兼容旧记录）
    var feedbackGiven: [UUID]?
    /// 上一轮用的模型和强度
    var lastRunLabel: String?
}

// MARK: - 对话

/// 一个项目的 Codex 对话：在项目副本中运行 Codex，并把改动交给用户逐处审阅。
@Observable
@MainActor
final class CodexChat {
    var entries: [ChatEntry] = []
    var isRunning = false
    var runStarted: Date?
    var statusText: String?
    var draft = ""
    var focusToken = 0
    /// nil：还没检查；false：没找到 Codex 命令行
    var codexFound: Bool?

    @ObservationIgnored weak var workspace: Workspace?
    @ObservationIgnored private let runner = CodexRunner()
    @ObservationIgnored private(set) var threadID: String?
    @ObservationIgnored private let shadow: ShadowWorkspace
    @ObservationIgnored private let archiveURL: URL
    @ObservationIgnored private var base: [String: String] = [:]
    @ObservationIgnored private var activityEntry: [String: UUID] = [:]
    @ObservationIgnored private var sawTurnEnd = false
    @ObservationIgnored private var reportedErrors = Set<String>()
    @ObservationIgnored private var feedbackGiven = Set<UUID>()
    @ObservationIgnored private var lastRunLabel: String?

    init(workspace: Workspace) {
        self.workspace = workspace
        let root = workspace.rootURL
        let key = Self.stableKey(root.path)
        let fm = FileManager.default
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        shadow = ShadowWorkspace(projectRoot: root,
                                 shadowRoot: caches.appendingPathComponent("TeXFlow/codex/\(key)/\(root.lastPathComponent)", isDirectory: true))
        let dir = support.appendingPathComponent("TeXFlow/codex", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        archiveURL = dir.appendingPathComponent("\(key).json")
        load()
    }

    var pendingCount: Int {
        entries.reduce(0) { n, e in
            if case .review(let s) = e.kind { return n + s.pendingCount }
            return n
        }
    }

    var shadowPath: String { shadow.shadowRoot.path }

    // MARK: 发送

    func send(_ text: String? = nil) {
        let message = (text ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, !isRunning, let ws = workspace else { return }

        if pendingCount > 0 {
            let alert = NSAlert()
            alert.messageText = "上一轮还有 \(pendingCount) 处改动没有处理"
            alert.informativeText = "继续对话前，需要先决定这些改动。"
            alert.addButton(withTitle: "全部接受后发送")
            alert.addButton(withTitle: "全部拒绝后发送")
            alert.addButton(withTitle: "取消")
            let r = alert.runModal()
            switch r {
            case .alertFirstButtonReturn: decideAll(accept: true)
            case .alertSecondButtonReturn: decideAll(accept: false)
            default: return
            }
        }

        if text == nil { draft = "" }
        entries.append(ChatEntry(kind: .user(message)))
        isRunning = true
        runStarted = Date()
        statusText = "正在准备项目副本…"
        sawTurnEnd = false
        reportedErrors.removeAll()
        activityEntry.removeAll()

        let context = ws.codexContext()
        let overrides = ws.codexOverrides()
        let feedback = reviewFeedback()
        let thread = threadID
        let firstTurn = thread == nil
        let shadow = self.shadow
        let customPath = UserDefaults.standard.string(forKey: SettingsKey.codexPath) ?? ""

        Task { [weak self] in
            let prepared: (CodexRunner.Setup, ShadowWorkspace.SyncResult)
            do {
                prepared = try await Task.detached(priority: .userInitiated) {
                    let setup = CodexRunner.resolveSetup(customPath: customPath)
                    let sync = try shadow.sync(overrides: overrides)
                    return (setup, sync)
                }.value
            } catch {
                self?.finish(error: "准备项目副本失败：\(error.localizedDescription)")
                return
            }
            guard let self else { return }
            let (setup, sync) = prepared
            guard let exe = setup.executable else {
                self.codexFound = false
                self.finish(error: "没有找到 Codex 命令行。XYZ TeXFlow 会自动使用 ChatGPT 桌面版自带的 Codex；也可以在“设置 → Codex”里指定路径。")
                return
            }
            self.codexFound = true
            self.base = sync.base
            let prompt = Self.composePrompt(message, context: context, feedback: feedback,
                                            synced: firstTurn ? [] : sync.updated, firstTurn: firstTurn,
                                            truncated: sync.truncated)
            let model = UserDefaults.standard.string(forKey: SettingsKey.codexModel) ?? ""
            let chosenEffort = UserDefaults.standard.string(forKey: SettingsKey.codexEffort) ?? ""
            let store = CodexModelStore.shared
            // 所选模型不支持的推理强度不传，让 Codex 用默认值
            let effort = CodexModelCatalog.effectiveEffort(chosenEffort, for: store.effectiveModel(selected: model)) ?? ""
            let label = store.label(model: model, effort: effort)
            if label != self.lastRunLabel {
                // 换了模型或强度时在对话里注明（放在用户消息上面）
                let note = ChatEntry(kind: .notice("使用 \(label)"))
                if let i = self.entries.lastIndex(where: { if case .user = $0.kind { return true } else { return false } }) {
                    self.entries.insert(note, at: i)
                } else {
                    self.entries.append(note)
                }
                self.lastRunLabel = label
            }
            self.statusText = "Codex 正在思考…"
            do {
                try self.runner.start(.init(executable: exe, environment: setup.environment,
                                            workingDirectory: shadow.shadowRoot, threadID: thread,
                                            prompt: prompt, model: model, effort: effort),
                                      onEvent: { [weak self] in self?.handle($0) },
                                      onExit: { [weak self] status, stderr, cancelled in
                                          self?.turnEnded(status: status, stderr: stderr, cancelled: cancelled)
                                      })
            } catch {
                self.finish(error: "无法启动 Codex：\(error.localizedDescription)")
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        statusText = "正在停止…"
        runner.cancel()
    }

    func newConversation() {
        guard !isRunning else { return }
        NSLog("TeXFlow: Codex 新对话（当前 %d 条记录）", entries.count)
        if !entries.isEmpty {
            let alert = NSAlert()
            alert.messageText = "开始新对话？"
            alert.informativeText = pendingCount > 0
                ? "还有 \(pendingCount) 处改动没有处理，开始新对话会把它们全部拒绝，并清除当前的对话记录。"
                : "当前的对话记录会被清除，Codex 也不再记得之前的内容。"
            alert.addButton(withTitle: "开始新对话")
            alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            // 留一份上一段对话的备份
            let backup = archiveURL.deletingPathExtension().appendingPathExtension("previous.json")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.copyItem(at: archiveURL, to: backup)
        }
        threadID = nil
        entries.removeAll()
        feedbackGiven.removeAll()
        lastRunLabel = nil
        save()
        focusToken += 1
    }

    func shutdown() {
        runner.cancel()
        save()
    }

    private func finish(error: String) {
        entries.append(ChatEntry(kind: .error(error)))
        isRunning = false
        runStarted = nil
        statusText = nil
        save()
    }

    // MARK: 事件

    private func handle(_ event: CodexEvent) {
        switch event {
        case .threadStarted(let id):
            guard !id.isEmpty else { break }
            threadID = id
        case .turnStarted:
            break
        case .itemStarted(let item), .itemUpdated(let item):
            update(item, completed: false)
        case .itemCompleted(let item):
            update(item, completed: true)
        case .turnCompleted:
            sawTurnEnd = true
        case .turnFailed(let message), .error(let message):
            sawTurnEnd = sawTurnEnd || { if case .turnFailed = event { return true } else { return false } }()
            reportError(message)
        case .unknown:
            break
        }
    }

    private func update(_ item: CodexItem, completed: Bool) {
        switch item.kind {
        case .agentMessage:
            guard completed, let t = item.text, !t.isEmpty else { return }
            entries.append(ChatEntry(kind: .assistant(t)))
            statusText = thinkingText
        case .reasoning:
            guard completed, let t = item.text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return }
            entries.append(ChatEntry(kind: .reasoning(t)))
        case .commandExecution:
            let cmd = item.displayCommand ?? "命令"
            var detail = item.output
            if let d = detail, d.count > 4000 {
                // 只保留最后一段输出，并从完整的一行开始
                var tail = Substring(d.suffix(4000))
                if let nl = tail.firstIndex(of: "\n") { tail = tail[tail.index(after: nl)...] }
                detail = "…（前面的输出已省略）\n" + tail
            }
            upsertActivity(ChatActivity(itemID: item.id, symbol: "terminal", title: cmd, isCommand: true,
                                        detail: detail?.isEmpty == true ? nil : detail,
                                        state: completed ? (item.isFailed ? .failed : .done) : .running))
            statusText = completed ? thinkingText : "正在运行 \(cmd)"
        case .fileChange:
            let names = item.changes.map { relativePath(of: $0.path) }
            let title = names.isEmpty ? "修改文件" : "修改 " + names.joined(separator: "、")
            upsertActivity(ChatActivity(itemID: item.id, symbol: "pencil", title: title, isCommand: false,
                                        detail: item.isFailed ? item.output : nil,
                                        state: completed ? (item.isFailed ? .failed : .done) : .running))
            statusText = completed ? thinkingText : "正在修改文件…"
        case .webSearch:
            upsertActivity(ChatActivity(itemID: item.id, symbol: "globe", title: "搜索：\(item.query ?? "")", isCommand: false, detail: nil,
                                        state: completed ? .done : .running))
        case .mcpToolCall:
            upsertActivity(ChatActivity(itemID: item.id, symbol: "wrench.and.screwdriver", title: "调用工具 \(item.tool ?? "")", isCommand: false, detail: nil,
                                        state: completed ? (item.isFailed ? .failed : .done) : .running))
        case .todoList:
            let detail = item.todos.map { ($0.completed ? "☑︎ " : "☐ ") + $0.text }.joined(separator: "\n")
            upsertActivity(ChatActivity(itemID: item.id, symbol: "checklist", title: "计划（\(item.todos.filter(\.completed).count)/\(item.todos.count)）",
                                        isCommand: false, detail: detail.isEmpty ? nil : detail, state: completed ? .done : .running))
        case .error:
            if let t = item.text { reportError(t) }
        case .other:
            break
        }
    }

    private var thinkingText: String { "Codex 正在思考…" }

    private func reportError(_ message: String) {
        guard reportedErrors.insert(message).inserted else { return }
        if let sw = CodexNotices.modelSwitch(message) {
            // 中途换模型只是提醒，不是错误
            let store = CodexModelStore.shared
            let text = sw.from.isEmpty
                ? "这段对话中途换了模型，Codex 提示效果可能会略受影响"
                : "这段对话之前用的是 \(store.displayName(sw.from))，中途换模型效果可能会略受影响"
            entries.append(ChatEntry(kind: .notice(text)))
            return
        }
        entries.append(ChatEntry(kind: .error(message)))
    }

    private func upsertActivity(_ a: ChatActivity) {
        if let id = activityEntry[a.itemID], let idx = entries.firstIndex(where: { $0.id == id }) {
            entries[idx].kind = .activity(a)
        } else {
            let e = ChatEntry(kind: .activity(a))
            activityEntry[a.itemID] = e.id
            entries.append(e)
        }
    }

    private func turnEnded(status: Int32, stderr: String, cancelled: Bool) {
        // 还在运行的步骤标记为结束
        for (i, e) in entries.enumerated() {
            if case .activity(var a) = e.kind, a.state == .running {
                a.state = cancelled ? .failed : .done
                entries[i].kind = .activity(a)
            }
        }
        if cancelled {
            entries.append(ChatEntry(kind: .notice("已停止")))
        } else if status != 0 && !sawTurnEnd {
            let msg = Self.cleanStderr(stderr)
            entries.append(ChatEntry(kind: .error(msg.isEmpty ? "Codex 异常退出（代码 \(status)）" : msg)))
        }
        statusText = "正在整理改动…"
        let shadow = self.shadow
        let base = self.base
        Task { [weak self] in
            let files = await Task.detached(priority: .userInitiated) { () -> [FileReview] in
                shadow.changes(since: base).map(Self.review(for:))
            }.value
            guard let self else { return }
            if !files.isEmpty {
                self.entries.append(ChatEntry(kind: .review(ChangeSet(files: files))))
            }
            self.isRunning = false
            self.runStarted = nil
            self.statusText = nil
            self.save()
        }
    }

    nonisolated private static func review(for change: ShadowWorkspace.Change) -> FileReview {
        switch change.kind {
        case .modified:
            let old = LineDiff.lines(change.oldText ?? "")
            let hunks = LineDiff.hunks(old: old, new: LineDiff.lines(change.newText ?? ""))
            return FileReview(path: change.path, kind: .modified, baseText: change.oldText,
                              hunks: hunks.enumerated().map { i, h in
                                  let a = max(0, h.oldStart - 2), b = min(old.count, h.oldStart + h.oldLines.count + 2)
                                  var after = Array(old[min(old.count, h.oldStart + h.oldLines.count)..<b])
                                  // 文件末尾的空行不显示
                                  if h.oldStart + h.oldLines.count + after.count == old.count, after.last == "" { after.removeLast() }
                                  return HunkReview(id: i, hunk: h, contextBefore: Array(old[a..<h.oldStart]), contextAfter: after)
                              })
        case .added:
            var lines = LineDiff.lines(change.newText ?? "")
            if lines.last == "" { lines.removeLast() }
            return FileReview(path: change.path, kind: .added, baseText: nil,
                              hunks: [HunkReview(id: 0, hunk: DiffHunk(oldStart: 0, oldLines: [], newStart: 0, newLines: lines))])
        case .deleted:
            var lines = LineDiff.lines(change.oldText ?? "")
            if lines.last == "" { lines.removeLast() }
            return FileReview(path: change.path, kind: .deleted, baseText: change.oldText,
                              hunks: [HunkReview(id: 0, hunk: DiffHunk(oldStart: 0, oldLines: lines, newStart: 0, newLines: []))])
        case .binary:
            return FileReview(path: change.path, kind: .binary, baseText: nil,
                              hunks: [HunkReview(id: 0, hunk: DiffHunk(oldStart: 0, oldLines: [], newStart: 0, newLines: []))])
        }
    }

    nonisolated private static func cleanStderr(_ s: String) -> String {
        s.split(separator: "\n")
            .map(String.init)
            .filter { line in
                let t = line.trimmingCharacters(in: .whitespaces)
                return !t.isEmpty && !t.hasPrefix("Reading additional input from stdin")
            }
            .suffix(6)
            .joined(separator: "\n")
    }

    // MARK: 审阅

    func decide(set setID: UUID, path: String, hunk hunkID: Int, accept: Bool, reveal: Bool = true) {
        guard let (ei, fi, hi) = locate(setID, path, hunkID) else { return }
        guard case .review(var set) = entries[ei].kind else { return }
        guard set.files[fi].hunks[hi].status == .pending || set.files[fi].hunks[hi].status == .conflict else { return }
        if accept {
            set.files[fi].hunks[hi].status = apply(file: set.files[fi], hunk: set.files[fi].hunks[hi], reveal: reveal)
        } else {
            set.files[fi].hunks[hi].status = .rejected
        }
        if set.files[fi].pendingCount == 0 { set.files[fi].baseText = nil }
        entries[ei].kind = .review(set)
        if accept { workspace?.codexDidApplyChanges() }
        save()
    }

    /// 某一轮（或全部）未处理的改动一起接受 / 拒绝
    func decideAll(set setID: UUID? = nil, accept: Bool) {
        var applied = false
        var conflicts = 0
        for ei in entries.indices {
            guard case .review(var set) = entries[ei].kind, setID == nil || set.id == setID else { continue }
            for fi in set.files.indices {
                for hi in set.files[fi].hunks.indices where set.files[fi].hunks[hi].status == .pending {
                    if accept {
                        let st = apply(file: set.files[fi], hunk: set.files[fi].hunks[hi], reveal: false)
                        set.files[fi].hunks[hi].status = st
                        if st == .accepted { applied = true } else { conflicts += 1 }
                    } else {
                        set.files[fi].hunks[hi].status = .rejected
                    }
                }
                if set.files[fi].pendingCount == 0 { set.files[fi].baseText = nil }
            }
            entries[ei].kind = .review(set)
        }
        if applied {
            workspace?.codexDidApplyChanges()
            workspace?.editorHost?.focusEditor()
        }
        if conflicts > 0 {
            workspace?.flash("\(conflicts) 处改动无法应用：对应的原文已被修改")
        }
        save()
    }

    /// 在编辑器中显示这处改动对应的位置
    func reveal(path: String, hunk: DiffHunk) {
        guard let ws = workspace else { return }
        let url = ws.rootURL.appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        var line = hunk.oldStart + 1
        if let cur = ws.currentText(of: url), !hunk.oldLines.isEmpty {
            let lines = LineDiff.lines(cur)
            if let r = HunkLocator.locate(hunk, base: [], in: lines, expectedStart: hunk.oldStart) { line = r.lowerBound + 1 }
        }
        ws.openFile(url, line: line, flash: true)
    }

    private func locate(_ setID: UUID, _ path: String, _ hunkID: Int) -> (Int, Int, Int)? {
        for (ei, e) in entries.enumerated() {
            guard case .review(let set) = e.kind, set.id == setID else { continue }
            guard let fi = set.files.firstIndex(where: { $0.path == path }),
                  let hi = set.files[fi].hunks.firstIndex(where: { $0.id == hunkID }) else { return nil }
            return (ei, fi, hi)
        }
        return nil
    }

    /// 把一处改动写回项目，返回结果状态
    private func apply(file: FileReview, hunk: HunkReview, reveal: Bool) -> ReviewStatus {
        guard let ws = workspace else { return .conflict }
        let fm = FileManager.default
        let url = ws.rootURL.appendingPathComponent(file.path)
        switch file.kind {
        case .modified:
            guard let current = ws.currentText(of: url) else { return .conflict }
            let baseLines = LineDiff.lines(file.baseText ?? "")
            let curLines = LineDiff.lines(current)
            let delta = file.hunks
                .filter { $0.status == .accepted && $0.hunk.oldStart < hunk.hunk.oldStart }
                .reduce(0) { $0 + $1.hunk.added - $1.hunk.removed }
            guard let range = HunkLocator.locate(hunk.hunk, base: baseLines, in: curLines,
                                                 expectedStart: hunk.hunk.oldStart + delta) else { return .conflict }
            let (nsRange, replacement) = TextPatch.replacement(in: current, lines: range, with: hunk.hunk.newLines)
            return ws.applyExternalEdit(to: url, range: nsRange, replacement: replacement, reveal: reveal) ? .accepted : .conflict
        case .added:
            guard !fm.fileExists(atPath: url.path) else { return .conflict }
            let src = shadow.shadowRoot.appendingPathComponent(file.path)
            do {
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.copyItem(at: src, to: url)
            } catch { return .conflict }
            ws.fileSystemDidChange()
            if reveal { ws.openFile(url) }
            return .accepted
        case .deleted:
            if !ws.closeDocumentForRemoval(url) { return .conflict }
            do { try fm.trashItem(at: url, resultingItemURL: nil) } catch { return .conflict }
            ws.fileSystemDidChange()
            return .accepted
        case .binary:
            let src = shadow.shadowRoot.appendingPathComponent(file.path)
            do {
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
                try fm.copyItem(at: src, to: url)
            } catch { return .conflict }
            ws.fileSystemDidChange()
            return .accepted
        }
    }

    /// 告诉 Codex 上一轮哪些改动被拒绝了
    private func reviewFeedback() -> String? {
        for e in entries.reversed() {
            guard case .review(let set) = e.kind else { continue }
            if feedbackGiven.contains(set.id) { return nil }
            feedbackGiven.insert(set.id)
            var accepted = 0
            var rejected: [String] = []
            var conflicts: [String] = []
            for f in set.files {
                for h in f.hunks {
                    let place = f.kind == .modified ? "\(f.path) 第 \(h.hunk.oldStart + 1) 行附近" : f.path
                    switch h.status {
                    case .accepted: accepted += 1
                    case .rejected, .pending: rejected.append(place)
                    case .conflict: conflicts.append(place)
                    }
                }
            }
            if rejected.isEmpty && conflicts.isEmpty { return nil }
            func list(_ a: [String]) -> String { a.prefix(8).joined(separator: "；") + (a.count > 8 ? " 等" : "") }
            var parts = ["上一轮你的改动中，用户接受了 \(accepted) 处"]
            if !rejected.isEmpty { parts.append("拒绝了 \(rejected.count) 处（\(list(rejected))）") }
            if !conflicts.isEmpty { parts.append("有 \(conflicts.count) 处因为用户已经改了原文而没有应用（\(list(conflicts))）") }
            return parts.joined(separator: "，") + "。没有应用的改动已经撤销，当前目录里是用户确认后的内容。"
        }
        return nil
    }

    private static let preamble = """
    你在 TeXFlow（一个 LaTeX 编辑器）里帮用户修改 LaTeX 项目。当前目录是这个项目的一份副本：请直接修改这里的文件。TeXFlow 会把你的改动按处展示给用户，用户逐处决定接受或拒绝，接受的部分才会写回原项目。
    要求：
    1. 需要修改时直接改文件，不要只在回复里贴代码。
    2. 只做用户要求的改动，保持原有的格式、缩进和换行方式，不要顺手改动无关内容。
    3. 保证 LaTeX 能够编译。除非用户要求，不必自己编译，TeXFlow 会在用户接受改动后编译。
    4. 回复用中文，简要说明改了哪里、为什么。
    """

    private static func composePrompt(_ message: String, context: Workspace.CodexContext, feedback: String?,
                                      synced: [String], firstTurn: Bool, truncated: Bool) -> String {
        var parts: [String] = []
        if firstTurn { parts.append(preamble) }
        var ctx: [String] = []
        if let f = context.activeFile { ctx.append("用户正在编辑：\(f)（光标在第 \(context.line) 行）") }
        if let s = context.selection, !s.isEmpty { ctx.append("用户选中的文字：\n<<<\n\(s)\n>>>") }
        if let e = context.errors, !e.isEmpty { ctx.append("最近一次编译的错误：\n\(e)") }
        if let fb = feedback { ctx.append(fb) }
        if !synced.isEmpty {
            let list = synced.prefix(10).joined(separator: "、") + (synced.count > 10 ? " 等" : "")
            ctx.append("这些文件在你上一轮之后被用户修改过，当前目录已同步为最新内容：\(list)")
        }
        if truncated { ctx.append("（项目文件太多，副本中只包含了一部分文件。）") }
        if !ctx.isEmpty { parts.append("[TeXFlow 提供的上下文]\n" + ctx.joined(separator: "\n")) }
        parts.append(parts.isEmpty ? message : "[用户的请求]\n" + message)
        return parts.joined(separator: "\n\n")
    }

    // MARK: 路径与链接

    /// 把 Codex 回复里副本的绝对路径换成项目内的相对路径
    func displayText(_ text: String) -> String {
        var t = text
        for p in [shadow.shadowRoot.path, "/private" + shadow.shadowRoot.path] {
            for variant in [p, p.replacingOccurrences(of: " ", with: "%20")] {
                t = t.replacingOccurrences(of: variant + "/", with: "")
                t = t.replacingOccurrences(of: variant, with: ".")
            }
        }
        return t
    }

    func relativePath(of path: String) -> String {
        let root = shadow.shadowRoot.path + "/"
        if path.hasPrefix(root) { return String(path.dropFirst(root.count)) }
        if path.hasPrefix("/private" + root) { return String(path.dropFirst(("/private" + root).count)) }
        return (path as NSString).lastPathComponent
    }

    static let linkScheme = "texflow-open"

    /// 把回复里指向副本文件的链接换成 TeXFlow 内部链接，并把副本路径显示成项目内的相对路径
    func renderMarkdown(_ text: String) -> String {
        var t = text
        if let re = try? NSRegularExpression(pattern: #"\[([^\]\n]*)\]\((<[^>\n]+>|[^)\s]+)\)"#) {
            let ns = t as NSString
            var out = ""
            var last = 0
            for m in re.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let label = ns.substring(with: m.range(at: 1))
                var target = ns.substring(with: m.range(at: 2))
                if target.hasPrefix("<") { target = String(target.dropFirst().dropLast()) }
                if let link = internalLink(for: target) {
                    out += "[\(label)](\(link))"
                } else {
                    out += ns.substring(with: m.range)
                }
                last = NSMaxRange(m.range)
            }
            out += ns.substring(from: last)
            t = out
        }
        return displayText(t)
    }

    private func internalLink(for target: String) -> String? {
        let lower = target.lowercased()
        if lower.hasPrefix("http:") || lower.hasPrefix("https:") || lower.hasPrefix("mailto:") { return nil }
        var path = target.removingPercentEncoding ?? target
        if path.hasPrefix("file://") { path = String(path.dropFirst(7)) }
        var line: Int?
        if let r = path.range(of: #"#L(\d+).*$"#, options: .regularExpression) {
            line = Int(path[r].dropFirst(2).prefix { $0.isNumber })
            path = String(path[..<r.lowerBound])
        }
        if let r = path.range(of: #":(\d+)(:\d+)?$"#, options: .regularExpression) {
            line = Int(path[r].dropFirst().prefix { $0.isNumber })
            path = String(path[..<r.lowerBound])
        }
        let rel = path.hasPrefix("/") ? relativePath(of: path) : (path.hasPrefix("./") ? String(path.dropFirst(2)) : path)
        var c = URLComponents()
        c.scheme = Self.linkScheme
        c.host = "file"
        c.queryItems = [URLQueryItem(name: "p", value: rel)] + (line.map { [URLQueryItem(name: "l", value: String($0))] } ?? [])
        return c.url?.absoluteString
    }

    /// 处理回复里的链接：项目内的文件在编辑器里打开
    func open(link url: URL) -> Bool {
        if url.scheme == Self.linkScheme {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard let p = items.first(where: { $0.name == "p" })?.value else { return true }
            let line = items.first(where: { $0.name == "l" })?.value.flatMap(Int.init)
            openProjectFile(p, line: line)
            return true
        }
        return false
    }

    func openProjectFile(_ path: String, line: Int? = nil) {
        guard let ws = workspace else { return }
        let target = ws.rootURL.appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: target.path) else {
            ws.flash("项目中没有 \(path)")
            return
        }
        ws.openFile(target, line: line, flash: line != nil)
    }

    /// 检测过运行环境后（可能刚装好 Codex，或换了路径）重新查找
    func recheckSetup() async {
        guard !isRunning else { return }
        codexFound = nil
        await checkSetup()
    }

    /// 面板出现时检查能否找到 Codex 命令行
    func checkSetup() async {
        guard codexFound == nil else { return }
        let custom = UserDefaults.standard.string(forKey: SettingsKey.codexPath) ?? ""
        let setup = await Task.detached(priority: .utility) {
            CodexRunner.resolveSetup(customPath: custom)
        }.value
        codexFound = setup.executable != nil
    }

    // MARK: 保存

    private func load() {
        guard let data = try? Data(contentsOf: archiveURL),
              let archive = try? JSONDecoder().decode(ChatArchive.self, from: data) else { return }
        threadID = archive.threadID
        entries = archive.entries
        lastRunLabel = archive.lastRunLabel
        if let given = archive.feedbackGiven {
            feedbackGiven = Set(given)
        } else {
            // 旧记录：除了最后一轮，之前的都当作已经反馈过
            let sets = entries.compactMap { e -> UUID? in if case .review(let s) = e.kind { return s.id } else { return nil } }
            feedbackGiven = Set(sets.dropLast())
        }
    }

    func save() {
        let archive = ChatArchive(threadID: threadID, entries: entries, feedbackGiven: Array(feedbackGiven),
                                  lastRunLabel: lastRunLabel)
        let url = archiveURL
        Task.detached(priority: .utility) {
            if let data = try? JSONEncoder().encode(archive) { try? data.write(to: url, options: .atomic) }
        }
    }

    private static func stableKey(_ s: String) -> String {
        var h: UInt64 = 1469598103934665603
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return String(h, radix: 36)
    }
}
