import AppKit
import TeXFlowCore

/// 找到并运行 `codex exec [resume <id>] --json …`
@MainActor
final class CodexRunner {
    struct Request {
        var executable: URL
        var environment: [String: String]
        var workingDirectory: URL
        var threadID: String?
        var prompt: String
        var model: String?
        var effort: String?
    }

    private var process: Process?
    private var cancelled = false
    var isRunning: Bool { process?.isRunning == true }

    func start(_ r: Request,
               onEvent: @escaping @MainActor (CodexEvent) -> Void,
               onExit: @escaping @MainActor (_ status: Int32, _ stderr: String, _ cancelled: Bool) -> Void) throws {
        let p = Process()
        p.executableURL = r.executable
        p.arguments = Self.arguments(for: r)
        p.currentDirectoryURL = r.workingDirectory
        p.environment = r.environment

        let input = Pipe(), output = Pipe(), errors = Pipe()
        p.standardInput = input
        p.standardOutput = output
        p.standardError = errors

        let stderrBuffer = TailBuffer(limit: 8000)
        errors.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { stderrBuffer.append(d) }
        }

        let group = DispatchGroup()
        group.enter()   // 标准输出读完
        group.enter()   // 进程结束
        p.terminationHandler = { _ in group.leave() }

        cancelled = false
        try p.run()
        process = p

        let reader = output.fileHandleForReading
        DispatchQueue.global(qos: .userInitiated).async {
            func emit(_ line: String) {
                guard let event = CodexEvent.parse(line) else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { onEvent(event) } }
            }
            var buffer = Data()
            while true {
                let chunk = reader.availableData
                if chunk.isEmpty { break }
                buffer.append(chunk)
                while let nl = buffer.firstIndex(of: 0x0A) {
                    let lineData = buffer[buffer.startIndex..<nl]
                    buffer.removeSubrange(buffer.startIndex...nl)
                    emit(String(decoding: lineData, as: UTF8.self))
                }
            }
            if !buffer.isEmpty { emit(String(decoding: buffer, as: UTF8.self)) }
            group.leave()
        }

        let promptData = Data(r.prompt.utf8)
        DispatchQueue.global(qos: .userInitiated).async {
            input.fileHandleForWriting.write(promptData)
            try? input.fileHandleForWriting.close()
        }

        group.notify(queue: .main) { [weak self] in
            MainActor.assumeIsolated {
                // 让剩余的 stderr 读完
                let tail = String(decoding: stderrBuffer.data, as: UTF8.self)
                let wasCancelled = self?.cancelled ?? false
                if self?.process === p { self?.process = nil }
                onExit(p.terminationStatus, tail, wasCancelled)
            }
        }
    }

    nonisolated static func arguments(for r: Request) -> [String] {
        var args = ["exec"]
        if let t = r.threadID, !t.isEmpty { args += ["resume", t] }
        args += ["--json", "--skip-git-repo-check",
                 "-c", "sandbox_mode=\"workspace-write\"",
                 "-c", "approval_policy=\"never\""]
        if let m = r.model, !m.isEmpty { args += ["-m", m] }
        if let e = r.effort, !e.isEmpty { args += ["-c", "model_reasoning_effort=\"\(e)\""] }
        args.append("-")   // 提示词从标准输入读取，避免被当成参数解析
        return args
    }

    func cancel() {
        guard let p = process, p.isRunning else { return }
        cancelled = true
        p.interrupt()   // 先像 Ctrl-C 一样让 Codex 自己收尾
        let pid = p.processIdentifier
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if p.isRunning && p.processIdentifier == pid { p.terminate() }
        }
    }

    // MARK: - 查找 Codex

    struct Setup: Sendable {
        var executable: URL?
        var environment: [String: String]
    }

    /// 按自定义路径缓存：设置里改了路径，下次就会重新查找
    nonisolated(unsafe) private static var cachedSetup: [String: Setup] = [:]
    nonisolated private static let setupLock = NSLock()

    nonisolated static func resetCache() {
        setupLock.lock(); cachedSetup.removeAll(); setupLock.unlock()
    }

    /// 在后台线程调用：找 codex 可执行文件，并准备好环境变量（含登录 shell 的 PATH，npm 安装的 codex 需要 node）
    nonisolated static func resolveSetup(customPath: String) -> Setup {
        let cacheKey = customPath
        setupLock.lock()
        if let c = cachedSetup[cacheKey] { setupLock.unlock(); return c }
        setupLock.unlock()

        let fm = FileManager.default
        let shellPath = LoginShell.path()
        var found: URL?
        let custom = (customPath as NSString).expandingTildeInPath
        if !custom.isEmpty, fm.isExecutableFile(atPath: custom) {
            found = URL(fileURLWithPath: custom)
        }
        if found == nil {
            found = candidatePaths(shellPATH: shellPath)
                .first(where: { fm.isExecutableFile(atPath: $0) })
                .map { URL(fileURLWithPath: $0) }
        }
        let setup = Setup(executable: found, environment: environment(for: found, shellPATH: shellPath))
        setupLock.lock(); cachedSetup[cacheKey] = setup; setupLock.unlock()
        return setup
    }

    /// 运行 codex 用的环境变量：codex 所在目录放在 PATH 最前面（用 nvm 等装的 node 和 codex 在同一个目录）
    nonisolated static func environment(for executable: URL?, shellPATH: String?) -> [String: String] {
        var env = TeXToolchain.environment()
        var parts: [String] = []
        if let exe = executable { parts.append(exe.deletingLastPathComponent().path) }
        if let sp = shellPATH { parts.append(sp) }
        if let existing = env["PATH"] { parts.append(existing) }
        var seen = Set<String>()
        env["PATH"] = parts.flatMap { $0.split(separator: ":").map(String.init) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .joined(separator: ":")
        env["NO_COLOR"] = "1"
        return env
    }

    /// 可能装有 codex 的位置，按优先顺序（不检查是否存在）
    nonisolated static func candidatePaths(shellPATH: String?) -> [String] {
        let home = NSHomeDirectory()
        var paths = [
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
            "\(home)/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
            "/Applications/Codex.app/Contents/Resources/codex",
            "\(home)/.local/bin/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "\(home)/.npm-global/bin/codex",
            "\(home)/.volta/bin/codex",
            "\(home)/Library/pnpm/codex",
            "\(home)/.bun/bin/codex",
            "\(home)/.cargo/bin/codex",
            "/opt/local/bin/codex",
        ]
        // nvm、fnm、mise、asdf 管理的各个 Node 版本（新版本优先）
        let managers: [(String, String)] = [
            ("\(home)/.nvm/versions/node", "bin"),
            ("\(home)/Library/Application Support/fnm/node-versions", "installation/bin"),
            ("\(home)/.local/share/fnm/node-versions", "installation/bin"),
            ("\(home)/.local/share/mise/installs/node", "bin"),
            ("\(home)/.asdf/installs/nodejs", "bin"),
        ]
        for (base, sub) in managers {
            guard let versions = try? FileManager.default.contentsOfDirectory(atPath: base) else { continue }
            let sorted = versions.filter { !$0.hasPrefix(".") }
                .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            paths += sorted.map { "\(base)/\($0)/\(sub)/codex" }
        }
        if let sp = shellPATH {
            paths += sp.split(separator: ":").map { "\($0)/codex" }
        }
        var seen = Set<String>()
        return paths.filter { seen.insert($0).inserted }
    }

    /// `codex login status` 的结果（设置页显示用）
    nonisolated static func loginStatus(executable: URL, environment: [String: String]) -> String {
        let p = Process()
        p.executableURL = executable
        p.arguments = ["login", "status"]
        p.environment = environment
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return "无法运行：\(error.localizedDescription)" }
        let deadline = Date().addingTimeInterval(8)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        if p.isRunning { p.terminate(); return "检查超时" }
        let s = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // 先判断“未登录”：不区分大小写时 "Not logged in" 也包含 "logged in"
        if s.localizedCaseInsensitiveContains("Not logged in") { return "未登录：请在终端运行 codex login，或在 ChatGPT 桌面版里登录 Codex" }
        if s.localizedCaseInsensitiveContains("Logged in using ChatGPT") { return "已登录（ChatGPT 账号）" }
        if s.localizedCaseInsensitiveContains("Logged in") { return "已登录" }
        return s.split(separator: "\n").first.map(String.init) ?? "未知"
    }
}

/// 只保留最后若干字节的缓冲区（线程安全）
final class TailBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()
    private let limit: Int
    init(limit: Int) { self.limit = limit }
    func append(_ d: Data) {
        lock.lock(); defer { lock.unlock() }
        storage.append(d)
        if storage.count > limit { storage.removeFirst(storage.count - limit) }
    }
    var data: Data {
        lock.lock(); defer { lock.unlock() }
        return storage
    }
}
