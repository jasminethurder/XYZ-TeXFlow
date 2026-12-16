import AppKit
import PDFKit

/// SyncTeX 定位时的临时高亮
final class SyncHighlightAnnotation: PDFAnnotation {
    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        context.saveGState()
        context.setBlendMode(.multiply)
        context.setFillColor(NSColor(srgbRed: 1.0, green: 0.84, blue: 0.18, alpha: 0.55).cgColor)
        let path = CGPath(roundedRect: bounds, cornerWidth: 2.5, cornerHeight: 2.5, transform: nil)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()
    }
}

/// 支持 ⌘+点击反向搜索的 PDF 视图
final class TeXPDFView: PDFView {
    /// (页索引, 页面坐标（以 mediaBox 左下角为原点）, 页面高度, 点击处的单词)
    var onInverseSync: ((Int, NSPoint, CGFloat, String?) -> Void)?
    var menuProvider: ((NSEvent) -> NSMenu?)?

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), inverseSync(at: event) { return }
        super.mouseDown(with: event)
    }

    @discardableResult
    func inverseSync(at event: NSEvent) -> Bool {
        guard let doc = document else { return false }
        let p = convert(event.locationInWindow, from: nil)
        guard let page = page(for: p, nearest: true) else { return false }
        let pp = convert(p, to: page)
        let mb = page.bounds(for: .mediaBox)
        var word = page.selectionForWord(at: pp)?.string?.trimmingCharacters(in: .whitespacesAndNewlines)
        if word?.isEmpty == true { word = nil }
        onInverseSync?(doc.index(for: page), NSPoint(x: pp.x - mb.minX, y: pp.y - mb.minY), mb.height, word)
        return true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        menuProvider?(event) ?? super.menu(for: event)
    }

    /// ⌘0：恢复为适合宽度
    @objc func resetZoom(_ sender: Any?) {
        autoScales = true
    }
}
