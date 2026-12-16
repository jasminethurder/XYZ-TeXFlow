import Foundation
import Observation
import TeXFlowCore

/// Codex 可选的模型和默认设置（读自 ~/.codex），面板和设置页共用
@Observable
@MainActor
final class CodexModelStore {
    static let shared = CodexModelStore()

    private(set) var models: [CodexModelInfo] = []
    private(set) var defaults = CodexDefaults()
    @ObservationIgnored private var lastLoad: Date?

    /// 重新读取（最多每 10 秒一次，除非 force）
    func refresh(force: Bool = false) {
        if !force, let t = lastLoad, Date().timeIntervalSince(t) < 10 { return }
        lastLoad = Date()
        Task {
            let loaded = await Task.detached(priority: .utility) { CodexModelCatalog.load() }.value
            if loaded.models != models { models = loaded.models }
            if loaded.defaults != defaults { defaults = loaded.defaults }
        }
    }

    func model(_ slug: String?) -> CodexModelInfo? {
        guard let slug, !slug.isEmpty else { return nil }
        return models.first { $0.slug == slug }
    }

    func displayName(_ slug: String?) -> String {
        guard let slug, !slug.isEmpty else { return "默认模型" }
        return model(slug)?.displayName ?? slug
    }

    /// 实际会用到的模型：用户选的，否则 Codex 默认的
    func effectiveModel(selected: String) -> CodexModelInfo? {
        model(selected.isEmpty ? defaults.model : selected)
    }

    /// 这个模型支持的推理强度
    func efforts(selected: String) -> [String] {
        let list = effectiveModel(selected: selected)?.efforts ?? []
        return list.isEmpty ? ["low", "medium", "high", "xhigh"] : list
    }

    /// 实际会用到的推理强度（显示用）
    func effectiveEffort(model selected: String, effort: String) -> String? {
        let info = effectiveModel(selected: selected)
        if let e = CodexModelCatalog.effectiveEffort(effort, for: info) { return e }
        if let d = defaults.effort, info.map({ $0.efforts.isEmpty || $0.efforts.contains(d) }) ?? true { return d }
        return info?.defaultEffort
    }

    /// 例如“GPT-6.2-Sol · 低”
    func label(model selected: String, effort: String) -> String {
        let name = displayName(selected.isEmpty ? defaults.model : selected)
        guard let e = effectiveEffort(model: selected, effort: effort) else { return name }
        return "\(name) · \(CodexModelCatalog.effortTitle(e))"
    }
}
