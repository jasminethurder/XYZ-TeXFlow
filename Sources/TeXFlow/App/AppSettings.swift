import AppKit
import TeXFlowCore

enum AutoCompileMode: String, CaseIterable, Identifiable {
    case off, onSave, live
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "手动（⌘R）"
        case .onSave: return "保存时编译"
        case .live: return "停止输入后自动编译"
        }
    }
}

enum EngineChoice: String, CaseIterable, Identifiable, Codable {
    case auto, pdflatex, xelatex, lualatex
    var id: String { rawValue }
    var engine: TeXEngine? { TeXEngine(rawValue: rawValue) }
    var title: String {
        switch self {
        case .auto: return "自动检测"
        case .pdflatex: return "pdfLaTeX"
        case .xelatex: return "XeLaTeX"
        case .lualatex: return "LuaLaTeX"
        }
    }
}

/// 界面外观：跟随系统，或固定用浅色 / 深色
enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    /// 应用到整个程序；编辑器主题的颜色是动态的，会跟着切换成浅色或深色那一套
    @MainActor static func applyCurrent() {
        let a = AppSettings.shared.appearance.nsAppearance
        if NSApp.appearance != a { NSApp.appearance = a }
    }
}

enum SettingsKey {
    static let fontName = "editor.fontName"
    static let fontSize = "editor.fontSize"
    static let lineHeight = "editor.lineHeight"
    static let tabWidth = "editor.tabWidth"
    static let softWrap = "editor.softWrap"
    static let showLineNumbers = "editor.lineNumbers"
    static let highlightCurrentLine = "editor.highlightLine"
    static let autoPair = "editor.autoPair"
    static let spellCheck = "editor.spellCheck"
    static let inlineIssues = "editor.inlineIssues"
    static let theme = "editor.theme"
    static let autoCompletion = "editor.autoCompletion"

    static let compileMode = "compile.mode"
    static let compileDelay = "compile.delay"
    static let defaultEngine = "compile.engine"
    static let hideAux = "compile.hideAux"
    static let copyPDF = "compile.copyPDF"
    static let shellEscape = "compile.shellEscape"
    static let texPath = "compile.texPath"
    static let extraArgs = "compile.extraArgs"

    static let followCursor = "preview.followCursor"
    static let pdfNightMode = "preview.nightMode"

    static let codexPath = "codex.path"
    static let codexModel = "codex.model"
    static let codexEffort = "codex.effort"

    static let appearance = "general.appearance"
    static let restoreProjects = "general.restore"
    static let lastProjectParent = "general.lastParent"

    static let updateAutoCheck = "update.autoCheck"
    static let updateLastCheck = "update.lastCheck"
    static let updateSkippedVersion = "update.skippedVersion"
    /// 只用于测试：换一个检查更新的地址（更新包仍然必须用内置公钥验证通过）
    static let updateFeedOverride = "update.feedURL"
}

/// 全局偏好设置（UserDefaults）。
final class AppSettings {
    static let shared = AppSettings()
    let defaults = UserDefaults.standard

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            SettingsKey.fontName: "",
            SettingsKey.fontSize: 14.0,
            SettingsKey.lineHeight: 1.35,
            SettingsKey.tabWidth: 2,
            SettingsKey.softWrap: true,
            SettingsKey.showLineNumbers: true,
            SettingsKey.highlightCurrentLine: true,
            SettingsKey.autoPair: true,
            SettingsKey.spellCheck: false,
            SettingsKey.inlineIssues: true,
            SettingsKey.theme: "default",
            SettingsKey.autoCompletion: true,
            SettingsKey.compileMode: AutoCompileMode.live.rawValue,
            SettingsKey.compileDelay: 1.0,
            SettingsKey.defaultEngine: EngineChoice.auto.rawValue,
            SettingsKey.hideAux: true,
            SettingsKey.copyPDF: true,
            SettingsKey.shellEscape: false,
            SettingsKey.texPath: "",
            SettingsKey.extraArgs: "",
            SettingsKey.followCursor: true,
            SettingsKey.pdfNightMode: false,
            SettingsKey.appearance: AppAppearance.system.rawValue,
            SettingsKey.restoreProjects: true,
            SettingsKey.updateAutoCheck: true,
        ])
    }

    var fontName: String { defaults.string(forKey: SettingsKey.fontName) ?? "" }
    var fontSize: CGFloat { CGFloat(max(9, min(40, defaults.double(forKey: SettingsKey.fontSize)))) }
    var lineHeight: CGFloat { CGFloat(max(1.0, min(2.2, defaults.double(forKey: SettingsKey.lineHeight)))) }
    var tabWidth: Int { max(1, min(8, defaults.integer(forKey: SettingsKey.tabWidth))) }
    var indentUnit: String { String(repeating: " ", count: tabWidth) }
    var softWrap: Bool { defaults.bool(forKey: SettingsKey.softWrap) }
    var showLineNumbers: Bool { defaults.bool(forKey: SettingsKey.showLineNumbers) }
    var highlightCurrentLine: Bool { defaults.bool(forKey: SettingsKey.highlightCurrentLine) }
    var autoPair: Bool { defaults.bool(forKey: SettingsKey.autoPair) }
    var spellCheck: Bool { defaults.bool(forKey: SettingsKey.spellCheck) }
    var inlineIssues: Bool { defaults.bool(forKey: SettingsKey.inlineIssues) }
    var themeName: String { defaults.string(forKey: SettingsKey.theme) ?? "default" }
    var autoCompletion: Bool { defaults.bool(forKey: SettingsKey.autoCompletion) }

    var compileMode: AutoCompileMode {
        get { AutoCompileMode(rawValue: defaults.string(forKey: SettingsKey.compileMode) ?? "") ?? .live }
        set { defaults.set(newValue.rawValue, forKey: SettingsKey.compileMode) }
    }
    var compileDelay: TimeInterval { max(0.3, min(10, defaults.double(forKey: SettingsKey.compileDelay))) }
    var defaultEngine: EngineChoice { EngineChoice(rawValue: defaults.string(forKey: SettingsKey.defaultEngine) ?? "") ?? .auto }
    var hideAux: Bool { defaults.bool(forKey: SettingsKey.hideAux) }
    var copyPDF: Bool { defaults.bool(forKey: SettingsKey.copyPDF) }
    var shellEscape: Bool { defaults.bool(forKey: SettingsKey.shellEscape) }
    var texPath: String { defaults.string(forKey: SettingsKey.texPath) ?? "" }
    var extraArgs: [String] {
        (defaults.string(forKey: SettingsKey.extraArgs) ?? "").split(separator: " ").map(String.init).filter { !$0.isEmpty }
    }
    var followCursor: Bool {
        get { defaults.bool(forKey: SettingsKey.followCursor) }
        set { defaults.set(newValue, forKey: SettingsKey.followCursor) }
    }
    var pdfNightMode: Bool {
        get { defaults.bool(forKey: SettingsKey.pdfNightMode) }
        set { defaults.set(newValue, forKey: SettingsKey.pdfNightMode) }
    }
    var restoreProjects: Bool { defaults.bool(forKey: SettingsKey.restoreProjects) }
    var appearance: AppAppearance {
        AppAppearance(rawValue: defaults.string(forKey: SettingsKey.appearance) ?? "") ?? .system
    }

    func adjustFontSize(by delta: CGFloat) {
        let s = max(9, min(40, fontSize + delta))
        defaults.set(Double(s), forKey: SettingsKey.fontSize)
    }

    func resetFontSize() {
        defaults.set(14.0, forKey: SettingsKey.fontSize)
    }

    func editorFont(size: CGFloat? = nil, weight: NSFont.Weight = .regular) -> NSFont {
        let s = size ?? fontSize
        if !fontName.isEmpty, let f = NSFont(name: fontName, size: s) {
            if weight == .regular { return f }
            return NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask)
        }
        return NSFont.monospacedSystemFont(ofSize: s, weight: weight)
    }

    /// 影响编辑器外观的设置签名；变化时才需要重新应用。
    var editorSignature: String {
        "\(fontName)|\(fontSize)|\(lineHeight)|\(tabWidth)|\(softWrap)|\(showLineNumbers)|\(highlightCurrentLine)|\(spellCheck)|\(inlineIssues)|\(themeName)"
    }
}

extension Notification.Name {
    static let editorSettingsChanged = Notification.Name("TeXFlowEditorSettingsChanged")
}

/// 监听 UserDefaults 变化，只在编辑器相关设置改变时广播。
final class SettingsObserver {
    static let shared = SettingsObserver()
    private var lastSignature = AppSettings.shared.editorSignature
    private var token: NSObjectProtocol?

    func start() {
        token = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            MainActor.assumeIsolated { AppAppearance.applyCurrent() }
            let sig = AppSettings.shared.editorSignature
            if sig != self.lastSignature {
                self.lastSignature = sig
                NotificationCenter.default.post(name: .editorSettingsChanged, object: nil)
            }
        }
    }
}
