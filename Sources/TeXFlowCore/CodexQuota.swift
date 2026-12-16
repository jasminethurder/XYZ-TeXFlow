import Foundation

/// Codex 的一个额度窗口（例如“每周”“每 5 小时”）
public struct CodexRateWindow: Equatable, Sendable {
    public var usedPercent: Double
    public var windowMinutes: Int?
    public var resetsAt: Date?

    public init(usedPercent: Double, windowMinutes: Int? = nil, resetsAt: Date? = nil) {
        self.usedPercent = usedPercent
        self.windowMinutes = windowMinutes
        self.resetsAt = resetsAt
    }

    /// 用在“…已用”前面，例如“本周”“5 小时内”
    public var shortTitle: String {
        guard let m = windowMinutes, m > 0 else { return "" }
        switch m {
        case 10080: return "本周"
        case 1440: return "今天"
        case let x where x % 1440 == 0: return "\(x / 1440) 天内"
        case let x where x % 60 == 0: return "\(x / 60) 小时内"
        default: return "\(m) 分钟内"
        }
    }

    /// 例如“每周”“每 5 小时”
    public var title: String {
        guard let m = windowMinutes, m > 0 else { return "额度" }
        switch m {
        case 10080: return "每周"
        case 1440: return "每天"
        case let x where x % 1440 == 0: return "每 \(x / 1440) 天"
        case let x where x % 60 == 0: return "每 \(x / 60) 小时"
        default: return "每 \(m) 分钟"
        }
    }
}

/// Codex 记录在会话日志里的额度信息（~/.codex/sessions 下 token_count 事件中的 rate_limits）
public struct CodexRateLimits: Equatable, Sendable {
    public var planType: String?
    public var primary: CodexRateWindow?
    public var secondary: CodexRateWindow?
    public var creditsBalance: Double?
    public var hasCredits: Bool = false
    public var unlimitedCredits: Bool = false
    public var limitReached: String?
    /// 这份信息是什么时候记录的
    public var observedAt: Date?

    public init() {}

    /// 用得最多的那个窗口
    public var mostUsed: CodexRateWindow? {
        [primary, secondary].compactMap { $0 }.max { $0.usedPercent < $1.usedPercent }
    }

    public var windows: [CodexRateWindow] { [primary, secondary].compactMap { $0 } }

    public var planTitle: String? {
        guard let p = planType, !p.isEmpty else { return nil }
        switch p.lowercased() {
        case "free": return "Free"
        case "plus": return "Plus"
        case "pro": return "Pro"
        case "team": return "Team"
        case "business": return "Business"
        case "enterprise": return "Enterprise"
        case "edu": return "Edu"
        default: return p
        }
    }
}

public enum CodexQuotaReader {
    /// 解析一行会话日志；不是带额度信息的 token_count 事件就返回 nil
    public static func parse(line: String) -> CodexRateLimits? {
        guard line.contains("\"rate_limits\""),
              let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
        let payload = obj["payload"] as? [String: Any] ?? obj
        guard payload["type"] as? String == "token_count",
              let rl = payload["rate_limits"] as? [String: Any] else { return nil }
        var out = CodexRateLimits()
        out.observedAt = (obj["timestamp"] as? String).flatMap(parseDate)
        out.planType = rl["plan_type"] as? String
        out.primary = window(rl["primary"], observedAt: out.observedAt)
        out.secondary = window(rl["secondary"], observedAt: out.observedAt)
        if let c = rl["credits"] as? [String: Any] {
            out.hasCredits = c["has_credits"] as? Bool ?? false
            out.unlimitedCredits = c["unlimited"] as? Bool ?? false
            out.creditsBalance = number(c["balance"])
        }
        out.limitReached = rl["rate_limit_reached_type"] as? String
        guard out.primary != nil || out.secondary != nil || out.creditsBalance != nil else { return nil }
        return out
    }

    private static func window(_ any: Any?, observedAt: Date?) -> CodexRateWindow? {
        guard let w = any as? [String: Any], let used = number(w["used_percent"]) else { return nil }
        var resets: Date?
        if let at = number(w["resets_at"]) {
            resets = Date(timeIntervalSince1970: at)
        } else if let s = number(w["resets_in_seconds"]), let t = observedAt {
            resets = t.addingTimeInterval(s)
        }
        return CodexRateWindow(usedPercent: used, windowMinutes: number(w["window_minutes"]).map { Int($0) }, resetsAt: resets)
    }

    private static func number(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let s = any as? String { return Double(s) }
        return nil
    }

    private static func parseDate(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }

    /// 一个会话日志里最后记录的额度
    public static func latest(inRollout url: URL) -> CodexRateLimits? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        // 先只看文件末尾一段，找不到再读整个文件
        for chunk in [UInt64(512 * 1024), size] {
            let start = size > chunk ? size - chunk : 0
            try? handle.seek(toOffset: start)
            guard let data = try? handle.readToEnd(), let text = String(data: data, encoding: .utf8)
                    ?? String(data: data.dropFirst(min(4, data.count)), encoding: .utf8) else { continue }
            for line in text.split(separator: "\n").reversed() {
                if let r = parse(line: String(line)) { return r }
            }
            if start == 0 { break }
        }
        return nil
    }

    /// 所有会话里最新的一份额度信息（看最近修改的几个会话日志）
    public static func latest(home: URL = CodexModelCatalog.home(), maxFiles: Int = 6) -> CodexRateLimits? {
        let sessions = home.appendingPathComponent("sessions", isDirectory: true)
        guard let e = FileManager.default.enumerator(at: sessions, includingPropertiesForKeys: [.contentModificationDateKey],
                                                     options: [.skipsHiddenFiles]) else { return nil }
        var files: [(URL, Date)] = []
        for case let url as URL in e where url.lastPathComponent.hasPrefix("rollout-") && url.pathExtension == "jsonl" {
            let d = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            files.append((url, d))
        }
        let recent = files.sorted { $0.1 > $1.1 }.prefix(maxFiles)
        return recent.compactMap { latest(inRollout: $0.0) }
            .max { ($0.observedAt ?? .distantPast) < ($1.observedAt ?? .distantPast) }
    }
}
