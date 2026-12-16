import AppKit
import SwiftUI
import TeXFlowCore

private extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}

/// 设置里的主题选择：每个主题一张小卡片，用当前外观（浅色或深色）画一段示例代码。
struct ThemePicker: View {
    @Binding var selection: String
    @Environment(\.colorScheme) private var scheme

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(ThemePalette.all) { palette in
                ThemeCard(palette: palette, colors: palette.colors(dark: scheme == .dark),
                          isSelected: palette.id == selection)
                    .onTapGesture { selection = palette.id }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(palette.title)
                    .accessibilityAddTraits(palette.id == selection ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { selection = palette.id }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct ThemeCard: View {
    let palette: ThemePalette
    let colors: ThemeColors
    let isSelected: Bool
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            preview
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(palette.title)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                    Text(palette.detail)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor : Color(nsColor: .separatorColor).opacity(hovering ? 1 : 0.6),
                              lineWidth: isSelected ? 2 : 0.5)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help("\(palette.title)（\(palette.detail)）")
    }

    /// 三行示例：标题、引用和注释、公式
    private var preview: some View {
        let font = Font.system(size: 9.5, design: .monospaced)
        func t(_ s: String, _ hex: UInt32) -> Text { Text(s).foregroundStyle(Color(hex: hex)) }
        let c = colors
        return HStack(spacing: 0) {
            // 行号槽
            VStack(alignment: .trailing, spacing: 2) {
                ForEach(1..<4) { n in
                    Text("\(n)").foregroundStyle(Color(hex: n == 2 ? c.lineNumberActive : c.lineNumber))
                }
            }
            .font(.system(size: 8, design: .monospaced))
            .padding(.horizontal, 5)
            .frame(maxHeight: .infinity)
            .background(Color(hex: c.gutter))

            VStack(alignment: .leading, spacing: 2) {
                (t("\\section", c.section).bold() + t("{", c.brace) + t("引言", c.sectionTitle).bold() + t("}", c.brace))
                (t("\\cite", c.command) + t("{", c.brace) + t("knuth", c.reference) + t("}", c.brace) + t(" % 注", c.comment))
                    .padding(.vertical, 0.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(hex: c.currentLine))
                (t("$", c.mathDelimiter) + t("\\alpha", c.mathCommand) + t("+x", c.math) + t("^", c.special) + t("2", c.math) + t("$", c.mathDelimiter))
            }
            .font(font)
            .lineLimit(1)
            .padding(.leading, 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(height: 50)
        .background(Color(hex: c.background))
    }
}
