import AppKit
import TeXFlowCore

/// 行号栏：显示行号、当前行与问题标记；点击或拖动可选中整行。
final class LineNumberRuler: NSRulerView {
    private weak var editor: LaTeXTextView?
    var theme: EditorTheme { didSet { needsDisplay = true } }
    var editorFontSize: CGFloat { didSet { if editorFontSize != oldValue { updateFont() } } }
    private var numberFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    private var activeFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    private var digits = 0
    private var anchorLine = 0

    init(scrollView: NSScrollView, textView: LaTeXTextView, theme: EditorTheme, fontSize: CGFloat) {
        self.editor = textView
        self.theme = theme
        self.editorFontSize = fontSize
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        reservedThicknessForMarkers = 0
        reservedThicknessForAccessoryView = 0
        clipsToBounds = true
        updateFont()
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }

    private func updateFont() {
        let size = max(9, (editorFontSize * 0.8).rounded())
        numberFont = .monospacedDigitSystemFont(ofSize: size, weight: .regular)
        activeFont = .monospacedDigitSystemFont(ofSize: size, weight: .semibold)
        digits = 0
        updateThickness()
        needsDisplay = true
    }

    func updateThickness() {
        let lines = editor?.highlighter?.lineCount ?? 1
        let d = max(3, String(lines).count)
        guard d != digits else { return }
        digits = d
        let w = ("8" as NSString).size(withAttributes: [.font: numberFont]).width
        ruleThickness = ceil(CGFloat(d) * w + 30)
    }

    override func draw(_ dirtyRect: NSRect) {
        theme.gutter.setFill()
        dirtyRect.fill()
        drawHashMarksAndLabels(in: dirtyRect)
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let tv = editor, let lm = tv.layoutManager, let tc = tv.textContainer,
              let storage = tv.textStorage, let h = tv.highlighter, h.lineCount > 0 else { return }
        let length = storage.length
        let origin = tv.textContainerOrigin
        var vis = tv.visibleRect
        vis.origin.x -= origin.x
        vis.origin.y -= origin.y
        let gr = lm.glyphRange(forBoundingRect: vis, in: tc)
        let cr = lm.characterRange(forGlyphRange: gr, actualGlyphRange: nil)

        let sel = tv.selectedRange()
        let selFirst = h.lineIndex(of: sel.location)
        var selLast = selFirst
        if sel.length > 0 {
            selLast = h.lineIndex(of: max(sel.location, NSMaxRange(sel) - 1))
        }
        let normal: [NSAttributedString.Key: Any] = [.font: numberFont, .foregroundColor: theme.lineNumber]
        let active: [NSAttributedString.Key: Any] = [.font: activeFont, .foregroundColor: theme.lineNumberActive]
        let right = bounds.width - 10

        var line = h.lineIndex(of: cr.location)
        let endLoc = NSMaxRange(cr)
        while line < h.lineCount {
            let start = h.lineStarts[line]
            if start > endLoc { break }
            var frag: NSRect
            if start >= length {
                frag = lm.extraLineFragmentRect
                if frag.isEmpty { break }
            } else {
                frag = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: start), effectiveRange: nil)
            }
            let y = convert(NSPoint(x: 0, y: frag.minY + origin.y), from: tv).y
            if y > rect.maxY { break }
            if y + frag.height >= rect.minY {
                let isActive = line >= selFirst && line <= selLast
                if isActive && sel.length == 0 && tv.highlightCurrentLine {
                    theme.currentLine.setFill()
                    NSRect(x: 0, y: y, width: bounds.width, height: frag.height).fill(using: .sourceOver)
                }
                let str = NSAttributedString(string: "\(line + 1)", attributes: isActive ? active : normal)
                let size = str.size()
                str.draw(at: NSPoint(x: right - size.width, y: y + (frag.height - size.height) / 2))
                if let mark = tv.issueMarks[line] {
                    let d: CGFloat = 7
                    let dot = NSRect(x: 6, y: y + (frag.height - d) / 2, width: d, height: d)
                    mark.severity.color.setFill()
                    NSBezierPath(ovalIn: dot).fill()
                }
            }
            if start >= length { break }
            line += 1
        }
    }

    // MARK: - 鼠标：选中整行

    private func lineIndex(for event: NSEvent) -> Int {
        guard let tv = editor, let h = tv.highlighter else { return 0 }
        var p = tv.convert(event.locationInWindow, from: nil)
        p.x = tv.textContainerOrigin.x + 2
        let idx = tv.characterIndexForInsertion(at: p)
        return h.lineIndex(of: idx)
    }

    private func selectLines(from a: Int, to b: Int) {
        guard let tv = editor, let h = tv.highlighter, let storage = tv.textStorage else { return }
        let lo = max(0, min(a, b))
        let hi = min(h.lineCount - 1, max(a, b))
        guard lo <= hi else { return }
        let start = h.lineStarts[lo]
        let end = hi + 1 < h.lineCount ? h.lineStarts[hi + 1] : storage.length
        tv.setSelectedRange(NSRange(location: start, length: max(0, end - start)))
    }

    override func mouseDown(with event: NSEvent) {
        guard let tv = editor else { return }
        tv.window?.makeFirstResponder(tv)
        let line = lineIndex(for: event)
        if event.modifierFlags.contains(.shift), let h = tv.highlighter {
            anchorLine = h.lineIndex(of: tv.selectedRange().location)
        } else {
            anchorLine = line
        }
        selectLines(from: anchorLine, to: line)
    }

    override func mouseDragged(with event: NSEvent) {
        selectLines(from: anchorLine, to: lineIndex(for: event))
        editor?.autoscroll(with: event)
    }
}
