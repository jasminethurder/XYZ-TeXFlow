import AppKit

/// 自动补全弹窗：不抢焦点的浮动面板，键盘操作由编辑器转发。
@MainActor
final class CompletionPanel: NSPanel, NSTableViewDataSource, NSTableViewDelegate {
    private let table = CompletionTableView()
    private let scroll = NSScrollView()
    private let effect = NSVisualEffectView()
    private let footer = NSTextField(labelWithString: "")
    private(set) var items: [CompletionItem] = []
    var onAccept: ((CompletionItem) -> Void)?

    static let rowHeight: CGFloat = 24
    static let width: CGFloat = 460

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 200),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        hasShadow = true
        backgroundColor = .clear
        isOpaque = false
        hidesOnDeactivate = true
        becomesKeyOnlyIfNeeded = true

        effect.material = .popover
        effect.state = .active
        effect.blendingMode = .behindWindow
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 9
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor.separatorColor.cgColor
        contentView = effect

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.backgroundColor = .clear
        table.style = .plain
        table.selectionHighlightStyle = .regular
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        table.refusesFirstResponder = true

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.contentInsets = NSEdgeInsets(top: 4, left: 0, bottom: 4, right: 0)
        scroll.automaticallyAdjustsContentInsets = false

        footer.font = .systemFont(ofSize: 10.5)
        footer.textColor = .tertiaryLabelColor
        footer.translatesAutoresizingMaskIntoConstraints = false
        footer.stringValue = "↑↓ 选择   ⏎/⇥ 插入   esc 关闭"

        effect.addSubview(scroll)
        effect.addSubview(footer)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: effect.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -2),
            footer.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 10),
            footer.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -5),
        ])
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    var selectedItem: CompletionItem? {
        let r = table.selectedRow
        return r >= 0 && r < items.count ? items[r] : nil
    }

    func setItems(_ newItems: [CompletionItem]) {
        items = newItems
        table.reloadData()
        if !items.isEmpty {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            table.scrollRowToVisible(0)
        }
        let visible = min(CGFloat(items.count), 9)
        let height = visible * Self.rowHeight + 8 + 20
        setContentSize(NSSize(width: Self.width, height: height))
    }

    func moveSelection(by delta: Int) {
        guard !items.isEmpty else { return }
        var r = table.selectedRow + delta
        if delta == Int.max { r = items.count - 1 }
        r = max(0, min(items.count - 1, r))
        table.selectRowIndexes(IndexSet(integer: r), byExtendingSelection: false)
        table.scrollRowToVisible(r)
    }

    @objc private func rowClicked() {
        if let item = selectedItem { onAccept?(item) }
    }

    // MARK: - 表格

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        CompletionRowView()
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = (tableView.makeView(withIdentifier: id, owner: nil) as? CompletionCellView) ?? CompletionCellView()
        cell.identifier = id
        cell.configure(items[row])
        return cell
    }
}

final class CompletionTableView: NSTableView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class CompletionRowView: NSTableRowView {
    override var isEmphasized: Bool {
        get { true }
        set {}
    }

    override func drawSelection(in dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 5, dy: 1)
        NSColor.controlAccentColor.withAlphaComponent(0.9).setFill()
        NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).fill()
    }
}

final class CompletionCellView: NSTableCellView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let glyph = NSTextField(labelWithString: "")
    private var tint: NSColor = .secondaryLabelColor

    init() {
        super.init(frame: .zero)
        for v in [icon, title, detail, glyph] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        title.font = .monospacedSystemFont(ofSize: 12.5, weight: .regular)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        title.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        detail.font = .systemFont(ofSize: 11.5)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        detail.alignment = .right
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        glyph.font = .systemFont(ofSize: 14)
        glyph.alignment = .center
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
            title.widthAnchor.constraint(lessThanOrEqualToConstant: 250),
            detail.leadingAnchor.constraint(greaterThanOrEqualTo: title.trailingAnchor, constant: 10),
            detail.trailingAnchor.constraint(equalTo: glyph.leadingAnchor, constant: -6),
            detail.centerYAnchor.constraint(equalTo: centerYAnchor),
            glyph.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            glyph.centerYAnchor.constraint(equalTo: centerYAnchor),
            glyph.widthAnchor.constraint(equalToConstant: 22),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ item: CompletionItem) {
        icon.image = NSImage(systemSymbolName: item.kind.symbol, accessibilityDescription: nil)
        tint = item.kind.tint
        icon.contentTintColor = backgroundStyle == .emphasized ? .white : tint
        title.stringValue = item.title
        detail.stringValue = item.detail
        glyph.stringValue = item.symbol ?? ""
    }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            let selected = backgroundStyle == .emphasized
            title.textColor = selected ? .white : .labelColor
            detail.textColor = selected ? NSColor.white.withAlphaComponent(0.85) : .secondaryLabelColor
            glyph.textColor = selected ? .white : .labelColor
            icon.contentTintColor = selected ? .white : tint
        }
    }
}
