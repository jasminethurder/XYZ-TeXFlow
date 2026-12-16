// 生成 TeXFlow 的应用图标：swift scripts/make_icon.swift <输出目录>
import AppKit
import CoreGraphics

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let size: CGFloat = 1024

func makeIcon() -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.clear(CGRect(x: 0, y: 0, width: size, height: size))

    // 图标主体（Apple 图标网格：824 × 824，圆角约 185）
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let path = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // 阴影
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.28).cgColor)
    cg.addPath(path)
    cg.setFillColor(NSColor.black.cgColor)
    cg.fillPath()
    cg.restoreGState()

    // 渐变背景：青蓝 → 靛蓝
    cg.saveGState()
    cg.addPath(path)
    cg.clip()
    let colors = [
        NSColor(srgbRed: 0.10, green: 0.62, blue: 0.80, alpha: 1).cgColor,
        NSColor(srgbRed: 0.17, green: 0.38, blue: 0.86, alpha: 1).cgColor,
        NSColor(srgbRed: 0.33, green: 0.22, blue: 0.75, alpha: 1).cgColor,
    ] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.55, 1])!
    cg.drawLinearGradient(gradient, start: CGPoint(x: body.minX, y: body.maxY), end: CGPoint(x: body.maxX, y: body.minY), options: [])

    // 顶部高光
    let shine = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                           colors: [NSColor.white.withAlphaComponent(0.22).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray,
                           locations: [0, 1])!
    cg.drawLinearGradient(shine, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.midY), options: [])

    // 流动的曲线
    for (i, alpha) in [(0, 0.20), (1, 0.13), (2, 0.08)] {
        let wave = CGMutablePath()
        let baseY = body.minY + 230 - CGFloat(i) * 52
        wave.move(to: CGPoint(x: body.minX - 20, y: baseY))
        wave.addCurve(to: CGPoint(x: body.maxX + 20, y: baseY + 40),
                      control1: CGPoint(x: body.minX + 260, y: baseY + 170),
                      control2: CGPoint(x: body.minX + 520, y: baseY - 150))
        cg.addPath(wave)
        cg.setStrokeColor(NSColor.white.withAlphaComponent(alpha).cgColor)
        cg.setLineWidth(34 - CGFloat(i) * 8)
        cg.setLineCap(.round)
        cg.strokePath()
    }
    cg.restoreGState()

    // 「TeX」字标（E 下沉，致敬 Knuth 的经典写法）
    let serif = NSFont.systemFont(ofSize: 300, weight: .semibold).fontDescriptor.withDesign(.serif)
        .flatMap { NSFont(descriptor: $0, size: 300) } ?? NSFont(name: "Times New Roman Bold", size: 300)!
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
    shadow.shadowOffset = NSSize(width: 0, height: -8)
    shadow.shadowBlurRadius = 18
    let attrs: [NSAttributedString.Key: Any] = [.font: serif, .foregroundColor: NSColor.white, .shadow: shadow]
    let t = NSAttributedString(string: "T", attributes: attrs)
    let e = NSAttributedString(string: "E", attributes: attrs)
    let x = NSAttributedString(string: "X", attributes: attrs)
    let tw = t.size().width, ew = e.size().width, xw = x.size().width
    let kernTE: CGFloat = -0.17 * 300
    let kernEX: CGFloat = -0.12 * 300
    let total = tw + kernTE + ew + kernEX + xw
    var cursor = (size - total) / 2
    let baseline: CGFloat = 430
    t.draw(at: NSPoint(x: cursor, y: baseline))
    cursor += tw + kernTE
    e.draw(at: NSPoint(x: cursor, y: baseline - 0.215 * 300))
    cursor += ew + kernEX
    x.draw(at: NSPoint(x: cursor, y: baseline))

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let rep = makeIcon()
let iconset = URL(fileURLWithPath: outDir).appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
let png = rep.representation(using: .png, properties: [:])!
let master = URL(fileURLWithPath: outDir).appendingPathComponent("AppIcon-1024.png")
try! png.write(to: master)

func resized(_ px: Int) -> Data {
    let img = NSImage(size: NSSize(width: px, height: px))
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    NSGraphicsContext.current?.imageInterpolation = .high
    rep.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()
    _ = img
    return r.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try! resized(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try! resized(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
print(iconset.path)
