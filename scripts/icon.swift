// 绘制应用图标：swift scripts/icon.swift <输出.iconset>，再用 iconutil 转成 icns
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024
    NSAffineTransform(transform: AffineTransform(scale: s)).concat()
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: NSColor(srgbRed: 0.07, green: 0.67, blue: 0.55, alpha: 1),
               ending: NSColor(srgbRed: 0.01, green: 0.43, blue: 0.36, alpha: 1))!.draw(in: tile, angle: -90)
    NSColor.white.setFill()
    for i in 0..<5 {
        let blade = NSBezierPath()
        blade.move(to: NSPoint(x: 22, y: 60))
        blade.curve(to: NSPoint(x: 178, y: 262), controlPoint1: NSPoint(x: 30, y: 170), controlPoint2: NSPoint(x: 90, y: 250))
        blade.curve(to: NSPoint(x: -70, y: 268), controlPoint1: NSPoint(x: 110, y: 322), controlPoint2: NSPoint(x: -10, y: 326))
        blade.curve(to: NSPoint(x: -40, y: 50), controlPoint1: NSPoint(x: -120, y: 200), controlPoint2: NSPoint(x: -90, y: 110))
        blade.close()
        var t = AffineTransform(translationByX: 512, byY: 512)
        t.rotate(byDegrees: CGFloat(i) * 72)
        blade.transform(using: t)
        blade.fill()
    }
    NSBezierPath(ovalIn: NSRect(x: 452, y: 452, width: 120, height: 120)).fill()
    NSColor(srgbRed: 0.02, green: 0.55, blue: 0.45, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: 482, y: 482, width: 60, height: 60)).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
