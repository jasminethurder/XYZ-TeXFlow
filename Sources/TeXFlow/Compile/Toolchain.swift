import Foundation
import TeXFlowCore

/// 定位 TeX 发行版（MacTeX / TeX Live / TinyTeX / Homebrew）。
enum TeXToolchain {
    private static var cachedBin: URL?
    private static var cachedFor: String?

    static func candidateDirectories() -> [String] {
        candidateDirectories(custom: AppSettings.shared.texPath)
    }

    /// 按优先顺序排列的候选目录：自定义路径、MacTeX、TeX Live、TinyTeX、Homebrew、MacPorts
    static func candidateDirectories(custom: String) -> [String] {
        var dirs: [String] = []
        let custom = custom.trimmingCharacters(in: .whitespaces)
        if !custom.isEmpty { dirs.append((custom as NSString).expandingTildeInPath) }
        dirs.append("/Library/TeX/texbin")
        // /usr/local/texlive/<year>/bin/universal-darwin
        if let years = try? FileManager.default.contentsOfDirectory(atPath: "/usr/local/texlive") {
            for y in years.sorted(by: >) where y.first?.isNumber == true {
                for arch in ["universal-darwin", "arm64-darwin", "x86_64-darwin", "x86_64-darwinlegacy"] {
                    dirs.append("/usr/local/texlive/\(y)/bin/\(arch)")
                }
            }
        }
        let home = NSHomeDirectory()
        dirs += [
            "\(home)/Library/TinyTeX/bin/universal-darwin",
            "\(home)/Library/TinyTeX/bin/x86_64-darwin",
            "\(home)/.TinyTeX/bin/universal-darwin",
            "/opt/homebrew/bin", "/usr/local/bin",
            "/opt/local/bin",   // MacPorts
        ]
        return dirs
    }

    /// 含有 latexmk 的目录
    static func binDirectory() -> URL? {
        let key = AppSettings.shared.texPath
        if let c = cachedBin, cachedFor == key { return c }
        for d in candidateDirectories() {
            let p = (d as NSString).appendingPathComponent("latexmk")
            if FileManager.default.isExecutableFile(atPath: p) {
                cachedBin = URL(fileURLWithPath: d, isDirectory: true)
                cachedFor = key
                return cachedBin
            }
        }
        return nil
    }

    static func resetCache() { cachedBin = nil; cachedFor = nil }

    static func executable(_ name: String) -> URL? {
        if let bin = binDirectory() {
            let u = bin.appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: u.path) { return u }
        }
        for d in candidateDirectories() {
            let p = (d as NSString).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
        }
        return nil
    }

    static func environment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        var parts: [String] = []
        if let b = binDirectory() { parts.append(b.path) }
        parts += ["/Library/TeX/texbin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        if let existing = env["PATH"] { parts.append(existing) }
        var seen = Set<String>()
        env["PATH"] = parts.filter { seen.insert($0).inserted }.joined(separator: ":")
        // 让日志不折行，便于解析
        env["max_print_line"] = "10000"
        env["error_line"] = "254"
        env["half_error_line"] = "238"
        if env["LANG"] == nil { env["LANG"] = "en_US.UTF-8" }
        return env
    }
}

/// 异步运行外部进程并流式读取输出。
final class ProcessRunner: @unchecked Sendable {
    let process = Process()
    private let pipe = Pipe()
    private let lock = NSLock()
    private var data = Data()
    private var exited = false
    private var eof = false
    private var finished = false
    private var continuation: CheckedContinuation<(Int32, Data), Never>?

    init(executable: URL, arguments: [String], cwd: URL?, environment: [String: String]?) {
        process.executableURL = executable
        process.arguments = arguments
        if let cwd { process.currentDirectoryURL = cwd }
        if let environment { process.environment = environment }
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
    }

    func run(onOutput: ((Data) -> Void)? = nil) async -> (status: Int32, output: Data) {
        await withCheckedContinuation { (cont: CheckedContinuation<(Int32, Data), Never>) in
            lock.lock()
            continuation = cont
            lock.unlock()
            pipe.fileHandleForReading.readabilityHandler = { [self] h in
                let chunk = h.availableData
                if chunk.isEmpty {
                    h.readabilityHandler = nil
                    lock.lock(); eof = true; lock.unlock()
                    tryFinish()
                } else {
                    lock.lock(); data.append(chunk); lock.unlock()
                    onOutput?(chunk)
                }
            }
            process.terminationHandler = { [self] _ in
                lock.lock(); exited = true; lock.unlock()
                tryFinish()
                // 若有子进程仍占用管道，1 秒后不再等待
                DispatchQueue.global().asyncAfter(deadline: .now() + 1.0) { [self] in
                    lock.lock(); eof = true; lock.unlock()
                    tryFinish()
                }
            }
            do {
                try process.run()
            } catch {
                pipe.fileHandleForReading.readabilityHandler = nil
                lock.lock()
                finished = true
                let c = continuation
                continuation = nil
                lock.unlock()
                let msg = "无法启动 \(process.executableURL?.path ?? "")：\(error.localizedDescription)\n"
                c?.resume(returning: (-1, Data(msg.utf8)))
            }
        }
    }

    private func tryFinish() {
        lock.lock()
        guard exited, eof, !finished, let c = continuation else { lock.unlock(); return }
        finished = true
        continuation = nil
        let d = data
        let status = process.terminationStatus
        lock.unlock()
        pipe.fileHandleForReading.readabilityHandler = nil
        process.terminationHandler = nil
        c.resume(returning: (status, d))
    }

    /// 结束整个进程树（latexmk 会派生 pdflatex/bibtex 等子进程）
    func terminateTree() {
        guard process.isRunning else { return }
        var all: [pid_t] = []
        var queue: [pid_t] = [process.processIdentifier]
        while let p = queue.popLast() {
            let kids = Self.childPIDs(of: p)
            all.append(contentsOf: kids)
            queue.append(contentsOf: kids)
        }
        for pid in all.reversed() { kill(pid, SIGTERM) }
        process.terminate()
    }

    static func childPIDs(of pid: pid_t) -> [pid_t] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        p.arguments = ["-P", String(pid)]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { pid_t($0) }
    }
}

struct CompileRequest {
    var root: URL
    var engine: TeXEngine
    var hideAux: Bool
    var copyPDF: Bool
    var shellEscape: Bool
    var extraArgs: [String]
}

struct CompileResult {
    var exitCode: Int32
    var duration: TimeInterval
    var output: String
    var issues: [LogIssue]
    var pdfURL: URL
    var pdfExists: Bool
    var pdfUpdated: Bool
    var cancelled: Bool
    var launchError: String?
    var workingDirectory: URL
}

/// 用 latexmk 编译文档。
@MainActor
final class CompileService {
    private(set) var isRunning = false
    private var runner: ProcessRunner?
    private var cancelled = false

    static func buildDirectory(for root: URL, hideAux: Bool) -> URL {
        let cwd = root.deletingLastPathComponent()
        return hideAux ? cwd.appendingPathComponent(".texflow", isDirectory: true) : cwd
    }

    func run(_ req: CompileRequest, onOutput: @escaping @Sendable (String) -> Void) async -> CompileResult {
        let cwd = req.root.deletingLastPathComponent()
        let job = req.root.deletingPathExtension().lastPathComponent
        let outDir = Self.buildDirectory(for: req.root, hideAux: req.hideAux)
        let pdfURL = outDir.appendingPathComponent(job + ".pdf")

        guard let latexmk = TeXToolchain.executable("latexmk") else {
            let msg = "未找到 latexmk。请安装 MacTeX（https://tug.org/mactex/），或在「设置 → 编译」中指定 TeX 程序所在目录。"
            return CompileResult(exitCode: -1, duration: 0, output: msg, issues: [], pdfURL: pdfURL,
                                 pdfExists: FileManager.default.fileExists(atPath: pdfURL.path), pdfUpdated: false,
                                 cancelled: false, launchError: msg, workingDirectory: cwd)
        }

        if req.hideAux {
            try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
            let ignore = outDir.appendingPathComponent(".gitignore")
            if !FileManager.default.fileExists(atPath: ignore.path) {
                try? "*\n".write(to: ignore, atomically: true, encoding: .utf8)
            }
        }

        var args = [req.engine.latexmkFlag, "-synctex=1", "-interaction=nonstopmode", "-file-line-error"]
        if req.hideAux { args.append("-outdir=.texflow") }
        if req.shellEscape { args.append("-shell-escape") }
        args += req.extraArgs
        args.append(req.root.lastPathComponent)

        let before = Self.modDate(pdfURL)
        let start = Date()
        isRunning = true
        cancelled = false
        let r = ProcessRunner(executable: latexmk, arguments: args, cwd: cwd, environment: TeXToolchain.environment())
        runner = r
        onOutput("$ cd \(cwd.abbreviatedPath)\n$ latexmk \(args.joined(separator: " "))\n\n")
        let (status, data) = await r.run { chunk in onOutput(String(decoding: chunk, as: UTF8.self)) }
        runner = nil
        isRunning = false
        let duration = Date().timeIntervalSince(start)
        let wasCancelled = cancelled

        let logURL = outDir.appendingPathComponent(job + ".log")
        let blgURL = outDir.appendingPathComponent(job + ".blg")
        let rootPDF = cwd.appendingPathComponent(job + ".pdf")
        let copy = req.hideAux && req.copyPDF
        let after = Self.modDate(pdfURL)
        let updated = after != nil && after != before

        let issues: [LogIssue] = await Task.detached {
            var list: [LogIssue] = []
            if let d = try? Data(contentsOf: logURL) {
                list += LaTeXLogParser.parse(String(decoding: d, as: UTF8.self))
            }
            if let d = try? Data(contentsOf: blgURL) {
                list += BibLogParser.parse(String(decoding: d, as: UTF8.self))
            }
            if updated && copy {
                let fm = FileManager.default
                let tmp = rootPDF.deletingLastPathComponent().appendingPathComponent(".\(job).pdf.texflow-tmp")
                try? fm.removeItem(at: tmp)
                if (try? fm.copyItem(at: pdfURL, to: tmp)) != nil {
                    _ = try? fm.replaceItemAt(rootPDF, withItemAt: tmp)
                    if fm.fileExists(atPath: tmp.path) {
                        try? fm.removeItem(at: rootPDF)
                        try? fm.moveItem(at: tmp, to: rootPDF)
                    }
                }
            }
            return list
        }.value

        var launchError: String?
        if status == -1 { launchError = String(decoding: data, as: UTF8.self) }

        return CompileResult(exitCode: status, duration: duration, output: String(decoding: data, as: UTF8.self),
                             issues: issues, pdfURL: pdfURL, pdfExists: after != nil, pdfUpdated: updated,
                             cancelled: wasCancelled, launchError: launchError, workingDirectory: cwd)
    }

    func cancel() {
        guard let r = runner else { return }
        cancelled = true
        DispatchQueue.global().async { r.terminateTree() }
    }

    static func modDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
    }
}

/// 调用 synctex 命令行工具实现正向/反向搜索。
enum SyncTeXService {
    static func forward(pdf: URL, source: URL, line: Int, column: Int) async -> [SyncTeXBox] {
        guard let exe = TeXToolchain.executable("synctex") else { return [] }
        let r = ProcessRunner(executable: exe,
                              arguments: ["view", "-i", "\(line):\(max(column, 0)):\(source.path)", "-o", pdf.path],
                              cwd: pdf.deletingLastPathComponent(), environment: TeXToolchain.environment())
        let (_, data) = await r.run()
        return SyncTeXOutputParser.parseView(String(decoding: data, as: UTF8.self))
    }

    static func inverse(pdf: URL, page: Int, x: Double, y: Double) async -> SyncTeXSourceLocation? {
        guard let exe = TeXToolchain.executable("synctex") else { return nil }
        let r = ProcessRunner(executable: exe,
                              arguments: ["edit", "-o", "\(page):\(x):\(y):\(pdf.path)"],
                              cwd: pdf.deletingLastPathComponent(), environment: TeXToolchain.environment())
        let (_, data) = await r.run()
        return SyncTeXOutputParser.parseEdit(String(decoding: data, as: UTF8.self))
    }
}
