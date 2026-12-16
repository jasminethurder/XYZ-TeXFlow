import Foundation
import Observation
import SwiftUI
import TeXFlowCore

/// Codex 的额度（读自 ~/.codex/sessions 里最近一次记录的 rate_limits）
@Observable
@MainActor
final class CodexQuotaStore {
    static let shared = CodexQuotaStore()

    private(set) var limits: CodexRateLimits?
    @ObservationIgnored private var loading = false

    func refresh() {
        guard !loading else { return }
        loading = true
        Task {
            let r = await Task.detached(priority: .utility) { CodexQuotaReader.latest() }.value
            if r != limits { limits = r }
            loading = false
        }
    }
}

/// 输入框下方右侧的额度小条，点开看详情
struct CodexQuotaBadge: View {
    let store: CodexQuotaStore
    @State private var showing = false

    var body: some View {
        if let limits = store.limits, let main = limits.mostUsed {
            Button { showing.toggle() } label: {
                HStack(spacing: 4) {
                    QuotaBar(fraction: main.usedPercent / 100)
                        .frame(width: 30, height: 4)
                    Text("\(main.shortTitle)已用 \(Self.percent(main.usedPercent))")
                        .monospacedDigit()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(Self.summary(limits))
            .popover(isPresented: $showing, arrowEdge: .top) {
                CodexQuotaDetail(limits: limits) { store.refresh() }
            }
        }
    }

    static func percent(_ p: Double) -> String {
        p < 10 && p != p.rounded() ? String(format: "%.1f%%", p) : "\(Int(p.rounded()))%"
    }

    static func summary(_ l: CodexRateLimits) -> String {
        var parts = l.windows.map { w in
            "\(w.shortTitle)已用 \(percent(w.usedPercent))" + (w.resetsAt.map { "，\(resetText($0))" } ?? "")
        }
        if let t = l.observedAt { parts.append("更新于\(relative(t))") }
        return "Codex 额度：" + parts.joined(separator: "；")
    }

    static func resetText(_ d: Date, now: Date = Date()) -> String {
        let s = d.timeIntervalSince(now)
        if s <= 0 { return "已重置" }
        if s < 3600 { return "\(max(1, Int(s / 60))) 分钟后重置" }
        let cal = Calendar.current
        let time = d.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        if cal.isDateInToday(d) { return "今天 \(time) 重置" }
        if cal.isDateInTomorrow(d) { return "明天 \(time) 重置" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 HH:mm"
        return "\(f.string(from: d)) 重置"
    }

    static func relative(_ d: Date) -> String {
        if Date().timeIntervalSince(d) < 60 { return "刚刚" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.unitsStyle = .full
        return f.localizedString(for: d, relativeTo: Date())
    }
}

private struct QuotaBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(color).frame(width: max(2, g.size.width * min(max(fraction, 0), 1)))
            }
        }
    }

    private var color: Color {
        fraction >= 0.9 ? .red : fraction >= 0.7 ? .orange : .green
    }
}

private struct CodexQuotaDetail: View {
    let limits: CodexRateLimits
    let refresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Codex 额度").font(.system(size: 13, weight: .semibold))
                if let plan = limits.planTitle {
                    Text(plan)
                        .font(.system(size: 10.5, weight: .medium))
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                }
                Spacer()
            }
            ForEach(Array(limits.windows.enumerated()), id: \.offset) { _, w in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("\(w.title)额度").font(.system(size: 12))
                        Spacer()
                        Text("已用 \(CodexQuotaBadge.percent(w.usedPercent))")
                            .font(.system(size: 12).monospacedDigit())
                    }
                    QuotaBar(fraction: w.usedPercent / 100).frame(height: 6)
                    if let r = w.resetsAt {
                        Text(CodexQuotaBadge.resetText(r))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if limits.hasCredits || limits.unlimitedCredits, let b = limits.creditsBalance {
                HStack {
                    Text("额外点数").font(.system(size: 12))
                    Spacer()
                    Text(limits.unlimitedCredits ? "不限" : b.formatted(.number.precision(.fractionLength(0))))
                        .font(.system(size: 12).monospacedDigit())
                }
            }
            if let reached = limits.limitReached, !reached.isEmpty {
                Text("已达到额度上限，需要等到重置后才能继续使用。")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            }
            Divider()
            HStack(alignment: .firstTextBaseline) {
                Text(limits.observedAt.map { "数据来自最近一次使用 Codex 时（\(CodexQuotaBadge.relative($0))）" } ?? "数据来自最近一次使用 Codex 时")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Button("刷新", action: refresh).controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 270)
    }
}
