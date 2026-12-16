import Foundation

/// Codex 可用的一个模型（来自 ~/.codex/models_cache.json）
public struct CodexModelInfo: Equatable, Sendable, Identifiable {
    public let slug: String
    public let displayName: String
    public let description: String
    public let defaultEffort: String?
    public let efforts: [String]
    public let priority: Int
    public var id: String { slug }

    public init(slug: String, displayName: String, description: String = "", defaultEffort: String? = nil,
                efforts: [String] = [], priority: Int = 0) {
        self.slug = slug
        self.displayName = displayName
        self.description = description
        self.defaultEffort = defaultEffort
        self.efforts = efforts
        self.priority = priority
    }
}

/// Codex 自己的默认设置（~/.codex/config.toml 里的 model 和 model_reasoning_effort）
public struct CodexDefaults: Equatable, Sendable {
    public var model: String?
    public var effort: String?
    public init(model: String? = nil, effort: String? = nil) {
        self.model = model
        self.effort = effort
    }
}

public enum CodexModelCatalog {
    /// Codex 的数据目录：$CODEX_HOME，默认 ~/.codex
    public static func home(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let h = environment["CODEX_HOME"], !h.isEmpty {
            return URL(fileURLWithPath: (h as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
    }

    /// 解析模型缓存，只保留给用户选择的模型（visibility = list），按 Codex 的推荐顺序排列
    public static func parseModels(_ data: Data) -> [CodexModelInfo] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["models"] as? [[String: Any]] else { return [] }
        var out: [CodexModelInfo] = []
        for m in list {
            guard let slug = m["slug"] as? String, !slug.isEmpty else { continue }
            if let vis = m["visibility"] as? String, vis != "list" { continue }
            let efforts = (m["supported_reasoning_levels"] as? [[String: Any]] ?? []).compactMap { $0["effort"] as? String }
            out.append(CodexModelInfo(slug: slug,
                                      displayName: m["display_name"] as? String ?? slug,
                                      description: m["description"] as? String ?? "",
                                      defaultEffort: m["default_reasoning_level"] as? String,
                                      efforts: efforts,
                                      priority: m["priority"] as? Int ?? Int.max))
        }
        return out.enumerated()
            .sorted { ($0.element.priority, $0.offset) < ($1.element.priority, $1.offset) }
            .map(\.element)
    }

    /// 从 config.toml 中读出默认模型和推理强度（考虑 profile = "…" 指定的 [profiles.…]）
    public static func parseConfig(_ text: String) -> CodexDefaults {
        var tables: [String: [String: String]] = [:]
        var current = ""
        for raw in text.components(separatedBy: .newlines) {
            let line = stripComment(raw).trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("[") {
                // [table] 或 [[array]]
                current = line.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
                    .split(separator: ".").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) }
                    .joined(separator: ".")
                continue
            }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: CharacterSet(charactersIn: "\" ").union(.whitespaces))
            var value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if let f = value.first, f == "\"" || f == "'", value.count >= 2, value.last == f {
                value = String(value.dropFirst().dropLast())
            }
            tables[current, default: [:]][key] = value
        }
        let top = tables[""] ?? [:]
        var result = CodexDefaults(model: top["model"], effort: top["model_reasoning_effort"])
        if let p = top["profile"], let prof = tables["profiles.\(p)"] {
            if let m = prof["model"] { result.model = m }
            if let e = prof["model_reasoning_effort"] { result.effort = e }
        }
        return result
    }

    /// 去掉 # 之后的注释（引号里的 # 不算）
    static func stripComment(_ line: String) -> String {
        var quote: Character?
        for (i, c) in zip(line.indices, line) {
            if let q = quote {
                if c == q { quote = nil }
            } else if c == "\"" || c == "'" {
                quote = c
            } else if c == "#" {
                return String(line[..<i])
            }
        }
        return line
    }

    public static func load(home: URL = home()) -> (models: [CodexModelInfo], defaults: CodexDefaults) {
        let models = (try? Data(contentsOf: home.appendingPathComponent("models_cache.json"))).map(parseModels) ?? []
        let config = (try? String(contentsOf: home.appendingPathComponent("config.toml"), encoding: .utf8)).map(parseConfig) ?? CodexDefaults()
        return (models, config)
    }

    /// 推理强度的中文名
    public static func effortTitle(_ effort: String) -> String {
        switch effort {
        case "none": return "不推理"
        case "minimal": return "最低"
        case "low": return "低"
        case "medium": return "中"
        case "high": return "高"
        case "xhigh": return "超高"
        case "max": return "最高"
        case "ultra": return "极限"
        default: return effort
        }
    }

    /// 实际要传给 Codex 的推理强度：所选模型不支持时不传，让 Codex 用该模型的默认值
    public static func effectiveEffort(_ effort: String, for model: CodexModelInfo?) -> String? {
        guard !effort.isEmpty else { return nil }
        if let m = model, !m.efforts.isEmpty, !m.efforts.contains(effort) { return nil }
        return effort
    }
}
