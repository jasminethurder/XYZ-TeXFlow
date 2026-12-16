import AppKit
import SwiftUI
import TeXFlowCore

/// 检查更新与一键更新：更新信息（update.json）和更新包（XYZ-TeXFlow.zip）发布在 GitHub Releases 上，
/// 更新包带有作者的 Ed25519 签名，用 Info.plist 里的公钥验证通过才会安装
@MainActor
@Observable
final class Updater {
    static let shared = Updater()

    enum Phase: Equatable {
        case idle
        case checking
        case upToDate
        case available(UpdateManifest)
        case downloading(UpdateManifest, Double)
        /// 已下载并验证好，等退出时安装
        case ready(UpdateManifest)
        case installing(UpdateManifest)
        case failed(String)
    }

    private(set) var phase: Phase = .idle

    @ObservationIgnored private var staged: URL?
    @ObservationIgnored private var stagingRoot: URL?
    @ObservationIgnored private var relaunchAfterInstall = false
    @ObservationIgnored private var downloadTask: URLSessionDownloadTask?
    @ObservationIgnored private var progressObservation: NSKeyValueObservation?

    // MARK: - 配置

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static var currentBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }

    private static func infoString(_ key: String) -> String? {
        guard let s = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              !s.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return s
    }

    /// 例如 https://github.com/<作者>/XYZ-TeXFlow/releases/latest/download/update.json
    static var feedURL: URL? {
        let override = UserDefaults.standard.string(forKey: SettingsKey.updateFeedOverride) ?? ""
        if !override.isEmpty { return URL(string: override) }
        guard let repo = infoString("TFUpdateRepository") else { return nil }
        return URL(string: "https://github.com/\(repo)/releases/latest/download/update.json")
    }

    static var releasesPage: URL? {
        guard let repo = infoString("TFUpdateRepository") else { return nil }
        return URL(string: "https://github.com/\(repo)/releases/latest")
    }

    var isBusy: Bool {
        switch phase {
        case .checking, .downloading, .installing: return true
        default: return false
        }
    }

    // MARK: - 检查

    /// 启动后调用：开启了自动检查、且距上次检查超过 20 小时才检查；没有新版本时不打扰
    func checkOnLaunchIfNeeded() {
        let d = UserDefaults.standard
        guard d.bool(forKey: SettingsKey.updateAutoCheck) else { return }
        let last = d.double(forKey: SettingsKey.updateLastCheck)
        guard Date().timeIntervalSince1970 - last > 20 * 3600 else { return }
        Task { await check(userInitiated: false) }
    }

    func check(userInitiated: Bool) async {
        if isBusy || phase.isReady {
            if userInitiated { UpdateWindowController.shared.show() }
            return
        }
        guard let feed = Self.feedURL else {
            if userInitiated {
                phase = .failed("这个版本的 XYZ TeXFlow 没有设置更新地址。")
                UpdateWindowController.shared.show()
            }
            return
        }
        if userInitiated {
            phase = .checking
            UpdateWindowController.shared.show()
        }
        do {
            var req = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 20)
            req.setValue("TeXFlow/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: req)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: SettingsKey.updateLastCheck)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            if status == 404 {
                // 还没有发布过带更新信息的版本
                phase = userInitiated ? .upToDate : .idle
                return
            }
            guard (200..<300).contains(status) else { throw UpdateError("服务器返回了错误（HTTP \(status)）。") }
            guard let manifest = try? UpdateManifest.decode(data) else { throw UpdateError("更新信息的格式不对。") }
            guard AppVersion.isNewer(manifest.version, than: Self.currentVersion) else {
                phase = userInitiated ? .upToDate : .idle
                return
            }
            if !userInitiated,
               UserDefaults.standard.string(forKey: SettingsKey.updateSkippedVersion) == manifest.version {
                phase = .idle
                return
            }
            phase = .available(manifest)
            UpdateWindowController.shared.show()
        } catch {
            phase = userInitiated ? .failed("检查更新失败：\(Self.describe(error))") : .idle
        }
    }

    func skip(_ m: UpdateManifest) {
        UserDefaults.standard.set(m.version, forKey: SettingsKey.updateSkippedVersion)
        phase = .idle
        UpdateWindowController.shared.close()
    }

    func later() {
        if case .available = phase { phase = .idle }
        UpdateWindowController.shared.close()
    }

    func dismiss() {
        switch phase {
        case .upToDate, .failed, .checking: phase = .idle
        default: break
        }
        UpdateWindowController.shared.close()
    }

    // MARK: - 下载与验证

    func startUpdate() {
        guard case .available(let m) = phase else { return }
        if let reason = Self.installBlocker() { phase = .failed(reason); return }
        if let min = m.minimumSystemVersion, !Self.systemIsAtLeast(min) {
            phase = .failed("XYZ TeXFlow \(m.version) 需要 macOS \(min) 或更高版本。")
            return
        }
        guard let key = Self.infoString("TFUpdatePublicKey") else {
            phase = .failed("这个版本的 XYZ TeXFlow 没有内置签名公钥，不能自动更新。请到下载页面手动下载新版本。")
            return
        }
        phase = .downloading(m, 0)
        var req = URLRequest(url: m.url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 60)
        req.setValue("TeXFlow/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        let task = URLSession.shared.downloadTask(with: req) { [weak self] tmp, response, error in
            // 临时文件在这个回调返回后就会被删除，先挪走
            let result: Result<URL, Error>
            if let error {
                result = .failure(error)
            } else if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
                result = .failure(UpdateError("服务器返回了错误（HTTP \(status)）。"))
            } else if let tmp {
                let dest = FileManager.default.temporaryDirectory
                    .appendingPathComponent("TeXFlow-update-\(UUID().uuidString).zip")
                do {
                    try FileManager.default.moveItem(at: tmp, to: dest)
                    result = .success(dest)
                } catch {
                    result = .failure(error)
                }
            } else {
                result = .failure(UpdateError("没有收到更新包。"))
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.downloadFinished(result, manifest: m, publicKey: key) }
            }
        }
        progressObservation = task.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
            let f = progress.fractionCompleted
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, case .downloading(let current, _) = self.phase else { return }
                    self.phase = .downloading(current, f)
                }
            }
        }
        downloadTask = task
        task.resume()
    }

    func cancelDownload() {
        downloadTask?.cancel()
    }

    private func downloadFinished(_ result: Result<URL, Error>, manifest m: UpdateManifest, publicKey: String) {
        progressObservation = nil
        downloadTask = nil
        let zip: URL
        switch result {
        case .failure(let e as URLError) where e.code == .cancelled:
            phase = .available(m)
            return
        case .failure(let e):
            phase = .failed("下载失败：\(Self.describe(e))")
            return
        case .success(let url):
            zip = url
        }
        let target = Bundle.main.bundleURL
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        let current = Self.currentVersion
        Task {
            let prepared = await Task.detached(priority: .userInitiated) {
                Self.prepare(zip: zip, manifest: m, publicKey: publicKey, target: target,
                             bundleID: bundleID, currentVersion: current)
            }.value
            try? FileManager.default.removeItem(at: zip)
            switch prepared {
            case .success(let (app, root)):
                staged = app
                stagingRoot = root
                installNow(m)
            case .failure(let e):
                phase = .failed(e.message)
            }
        }
    }

    /// 在后台线程：验证签名、解压到和 TeXFlow 同一磁盘的临时文件夹、检查解压出来的程序
    nonisolated private static func prepare(zip: URL, manifest m: UpdateManifest, publicKey: String, target: URL,
                                            bundleID: String, currentVersion: String) -> Result<(URL, URL), UpdateError> {
        guard let data = try? Data(contentsOf: zip, options: .mappedIfSafe) else {
            return .failure(UpdateError("读取下载的更新包失败。"))
        }
        if let size = m.size, size != data.count {
            return .failure(UpdateError("更新包没有下载完整，请再试一次。"))
        }
        guard UpdateSignature.isValid(m.signature, for: data, publicKey: publicKey) else {
            return .failure(UpdateError("更新包的签名验证没有通过，已停止安装。可能是下载出错，也可能是文件被改动过。"))
        }

        let fm = FileManager.default
        let root: URL
        if let r = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true) {
            root = r
        } else {
            root = fm.temporaryDirectory.appendingPathComponent("TeXFlow-update-\(UUID().uuidString)", isDirectory: true)
            try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        }
        func fail(_ message: String) -> Result<(URL, URL), UpdateError> {
            try? fm.removeItem(at: root)
            return .failure(UpdateError(message))
        }
        guard let unzip = ToolProbe.run("/usr/bin/ditto", ["-x", "-k", zip.path, root.path], timeout: 120),
              unzip.status == 0 else { return fail("解压更新包失败。") }
        guard let app = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil))?
                .first(where: { $0.pathExtension == "app" }),
              let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) else {
            return fail("更新包里没有找到 XYZ TeXFlow。")
        }
        guard info["CFBundleIdentifier"] as? String == bundleID else {
            return fail("更新包里的程序不是 XYZ TeXFlow。")
        }
        let version = info["CFBundleShortVersionString"] as? String ?? "0"
        guard AppVersion.isNewer(version, than: currentVersion) else {
            return fail("更新包里的版本（\(version)）并不比现在的（\(currentVersion)）新。")
        }
        guard let verify = ToolProbe.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path], timeout: 60),
              verify.status == 0 else {
            return fail("更新包里的程序不完整（代码签名检查没有通过）。")
        }
        return .success((app, root))
    }

    // MARK: - 安装

    /// 退出 TeXFlow（会先询问未保存的文件），退出时换成新版本并重新打开
    func installNow(_ m: UpdateManifest? = nil) {
        guard staged != nil else { return }
        let manifest: UpdateManifest
        if let m { manifest = m } else if case .ready(let r) = phase { manifest = r } else { return }
        phase = .installing(manifest)
        relaunchAfterInstall = true
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    /// 用户在“是否保存”里点了取消：新版本留着，下次退出时安装
    func terminationCancelled() {
        guard staged != nil, case .installing(let m) = phase else { return }
        relaunchAfterInstall = false
        phase = .ready(m)
        UpdateWindowController.shared.show()
    }

    /// 由 AppDelegate.applicationShouldTerminate 调用。没有待安装的更新、或安装成功时返回 true
    func performPendingInstall() -> Bool {
        guard let app = staged else { return true }
        let target = Bundle.main.bundleURL
        let manifest: UpdateManifest? = {
            switch phase {
            case .installing(let m), .ready(let m): return m
            default: return nil
            }
        }()
        do {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: app, backupItemName: nil,
                                                      options: [.usingNewMetadataOnly])
        } catch {
            staged = nil
            cleanUpStaging()
            relaunchAfterInstall = false
            phase = .failed("安装 XYZ TeXFlow \(manifest?.version ?? "") 失败：\(error.localizedDescription)")
            UpdateWindowController.shared.show()
            return false
        }
        staged = nil
        cleanUpStaging()
        // 新版本的 .app 换了名字时（例如 TeXFlow.app → XYZ TeXFlow.app），顺便改成新名字；
        // 改不了（同名文件已存在等）就保留原来的名字，不影响使用
        var installed = target
        let renamed = target.deletingLastPathComponent().appendingPathComponent(app.lastPathComponent)
        if renamed.lastPathComponent != target.lastPathComponent,
           !FileManager.default.fileExists(atPath: renamed.path),
           (try? FileManager.default.moveItem(at: target, to: renamed)) != nil {
            installed = renamed
        }
        if relaunchAfterInstall { Self.relaunch(installed) }
        return true
    }

    private func cleanUpStaging() {
        if let root = stagingRoot { try? FileManager.default.removeItem(at: root) }
        stagingRoot = nil
    }

    /// 等当前进程退出后重新打开（最多等 30 秒，超时就不打开）
    private static func relaunch(_ app: URL) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = "i=0; while kill -0 \(pid) 2>/dev/null && [ $i -lt 300 ]; do sleep 0.1; i=$((i+1)); done; "
            + "kill -0 \(pid) 2>/dev/null || /usr/bin/open \"$0\""
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, app.path]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }

    /// 不能自动替换自己的情况
    private static func installBlocker() -> String? {
        let target = Bundle.main.bundleURL
        guard target.pathExtension == "app" else { return "只有打包好的 .app 才能自动更新。" }
        if target.path.contains("/AppTranslocation/") {
            return "XYZ TeXFlow 现在是直接从“下载”等文件夹里打开的，系统不允许它更新自己。请先退出 XYZ TeXFlow，把它拖进“应用程序”文件夹，再从那里打开。"
        }
        let fm = FileManager.default
        if !fm.isWritableFile(atPath: target.deletingLastPathComponent().path) || !fm.isWritableFile(atPath: target.path) {
            return "没有权限替换 \(target.path)。请到下载页面手动下载新版本。"
        }
        return nil
    }

    private static func systemIsAtLeast(_ version: String) -> Bool {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let current = "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
        return !AppVersion.isNewer(version, than: current)
    }

    private static func describe(_ error: Error) -> String {
        if let e = error as? UpdateError { return e.message }
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet, .networkConnectionLost: return "没有连接到网络。"
            case .timedOut: return "连接超时，请稍后再试。"
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed: return "连不上 GitHub，请检查网络后再试。"
            default: break
            }
        }
        return error.localizedDescription
    }
}

private extension Updater.Phase {
    var isReady: Bool { if case .ready = self { return true } else { return false } }
}

struct UpdateError: Error, Sendable {
    let message: String
    init(_ message: String) { self.message = message }
}

// MARK: - 窗口

@MainActor
final class UpdateWindowController: NSWindowController {
    static let shared = UpdateWindowController()

    private init() {
        let host = NSHostingController(rootView: UpdateView())
        host.sizingOptions = [.preferredContentSize]
        let window = ClosableWindow(contentViewController: host)
        window.styleMask = [.titled, .closable]
        window.title = "软件更新"
        window.isReleasedWhenClosed = false
        super.init(window: window)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show() {
        if window?.isVisible != true { window?.center() }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

struct UpdateView: View {
    private let updater = Updater.shared
    @AppStorage(SettingsKey.updateAutoCheck) private var autoCheck = true

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 10) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var content: some View {
        switch updater.phase {
        case .idle, .checking:
            Text("正在检查更新…").font(.headline)
            ProgressView().progressViewStyle(.linear)
            HStack {
                Spacer()
                Button("取消") { updater.dismiss() }
            }
        case .upToDate:
            Text("XYZ TeXFlow 已是最新版本").font(.headline)
            secondary("当前版本 \(Updater.currentVersion)。")
            Toggle("自动检查更新", isOn: $autoCheck)
            HStack {
                Spacer()
                Button("好") { updater.dismiss() }.keyboardShortcut(.defaultAction)
            }
        case .available(let m):
            Text("XYZ TeXFlow \(m.version) 可用").font(.headline)
            secondary("你现在用的是 \(Updater.currentVersion)。点“立即更新”后，XYZ TeXFlow 会下载新版本、自动替换并重新打开，打开着的项目会自动恢复。")
            notes(m)
            Toggle("自动检查更新", isOn: $autoCheck)
            HStack {
                Button("跳过这个版本") { updater.skip(m) }
                Spacer()
                Button("以后再说") { updater.later() }
                Button("立即更新") { updater.startUpdate() }.keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        case .downloading(let m, let fraction):
            Text("正在下载 XYZ TeXFlow \(m.version)…").font(.headline)
            ProgressView(value: fraction)
            if let size = m.size {
                secondary("\(Self.megabytes(Double(size) * fraction)) / \(Self.megabytes(Double(size)))")
            }
            HStack {
                Spacer()
                Button("取消") { updater.cancelDownload() }
            }
        case .ready(let m):
            Text("XYZ TeXFlow \(m.version) 已经下载好了").font(.headline)
            secondary("退出 XYZ TeXFlow 时会自动换成新版本。也可以现在就安装并重新打开。")
            HStack {
                Spacer()
                Button("稍后") { UpdateWindowController.shared.close() }
                Button("安装并重新打开") { updater.installNow() }.keyboardShortcut(.defaultAction)
            }
        case .installing(let m):
            Text("正在安装 XYZ TeXFlow \(m.version)…").font(.headline)
            ProgressView().progressViewStyle(.linear)
            secondary("XYZ TeXFlow 会自动退出并重新打开。")
        case .failed(let message):
            Text("无法完成更新").font(.headline)
            secondary(message).textSelection(.enabled)
            HStack {
                if let page = Updater.releasesPage {
                    Button("打开下载页面") { NSWorkspace.shared.open(page) }
                }
                Spacer()
                Button("好") { updater.dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    @ViewBuilder
    private func notes(_ m: UpdateManifest) -> some View {
        let text = ReleaseNotes.plainText(m.notes ?? "")
        if !text.isEmpty {
            ScrollView {
                Text(ReleaseNotes.attributed(text))
                    .font(.system(size: 12))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(10)
            }
            .frame(maxHeight: 200)
            .fixedSize(horizontal: false, vertical: true)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
        }
    }

    private func secondary(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private static func megabytes(_ bytes: Double) -> String {
        String(format: "%.1f MB", bytes / 1_048_576)
    }
}

extension ReleaseNotes {
    /// 行内的粗体、链接等按 Markdown 显示
    static func attributed(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}
