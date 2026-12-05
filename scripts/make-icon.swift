// Renders the app icon into an .iconset folder: swift scripts/make-icon.swift <out.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let inset = s * 0.1
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let path = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)

    NSGraphicsContext.current?.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = s * 0.025
    shadow.shadowOffset = NSSize(width: 0, height: -s * 0.01)
    shadow.set()
    NSColor(calibratedRed: 0.10, green: 0.10, blue: 0.12, alpha: 1).setFill()
    path.fill()
    NSGraphicsContext.current?.restoreGraphicsState()

    NSGradient(colors: [NSColor(calibratedRed: 0.17, green: 0.17, blue: 0.21, alpha: 1),
                        NSColor(calibratedRed: 0.07, green: 0.07, blue: 0.09, alpha: 1)])!
        .draw(in: path, angle: -90)

    let font = NSFont(name: "Georgia-Bold", size: s * 0.46) ?? .boldSystemFont(ofSize: s * 0.46)
    let accent = NSColor(calibratedRed: 1.0, green: 0.62, blue: 0.30, alpha: 1)
    let attr = NSMutableAttributedString(string: "Aa", attributes: [.font: font, .foregroundColor: NSColor.white])
    attr.addAttribute(.foregroundColor, value: accent, range: NSRange(location: 1, length: 1))
    let size = attr.size()
    attr.draw(at: NSPoint(x: (s - size.width) / 2, y: (s - size.height) / 2 + s * 0.02))

    // Baseline rule, like a type specimen.
    let rule = NSBezierPath()
    rule.move(to: NSPoint(x: rect.minX + rect.width * 0.18, y: s * 0.32))
    rule.line(to: NSPoint(x: rect.maxX - rect.width * 0.18, y: s * 0.32))
    rule.lineWidth = max(1, s * 0.008)
    NSColor.white.withAlphaComponent(0.18).setStroke()
    rule.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
