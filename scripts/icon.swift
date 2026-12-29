// Draws the app icon: a glass vial, partly filled, with the teal slice that is safe to clean.
import AppKit
let out = CommandLine.arguments[1]
func color(_ v: UInt32, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a) }
func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(colors: [color(0x2C5A69), color(0x7FA9B4), color(0xE8C799)])!.draw(in: tile, angle: 90)
    func vial(_ d: CGFloat) -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 432 + d, y: 780)); p.line(to: NSPoint(x: 432 + d, y: 660))
        p.curve(to: NSPoint(x: 318 + d, y: 500), controlPoint1: NSPoint(x: 360 + d, y: 630), controlPoint2: NSPoint(x: 318 + d, y: 580))
        p.line(to: NSPoint(x: 318 + d, y: 312)); p.appendArc(withCenter: NSPoint(x: 408, y: 312), radius: 90 - d, startAngle: 180, endAngle: 270)
        p.line(to: NSPoint(x: 616, y: 222 + d)); p.appendArc(withCenter: NSPoint(x: 616, y: 312), radius: 90 - d, startAngle: 270, endAngle: 0)
        p.line(to: NSPoint(x: 706 - d, y: 500))
        p.curve(to: NSPoint(x: 592 - d, y: 660), controlPoint1: NSPoint(x: 706 - d, y: 580), controlPoint2: NSPoint(x: 664 - d, y: 630))
        p.line(to: NSPoint(x: 592 - d, y: 780)); p.close()
        return p
    }
    let glass = vial(0)
    color(0xFFFFFF, 0.3).set(); glass.fill()
    NSGraphicsContext.saveGraphicsState(); vial(34).addClip()
    color(0x17394A, 0.86).set(); NSRect(x: 300, y: 200, width: 430, height: 200).fill()
    color(0x3FD0B6).set(); NSRect(x: 300, y: 400, width: 430, height: 92).fill()
    NSGraphicsContext.restoreGraphicsState()
    color(0xFFFFFF, 0.95).set(); glass.lineWidth = 24; glass.lineJoinStyle = .round; glass.stroke()
    let lip = NSBezierPath(); lip.lineWidth = 46; lip.lineCapStyle = .round; lip.move(to: NSPoint(x: 408, y: 792)); lip.line(to: NSPoint(x: 616, y: 792)); lip.stroke()
    return rep.representation(using: .png, properties: [:])!
}
for s in [16, 32, 128, 256, 512] {
    try! draw(s).write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s).png"))
    try! draw(s * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(s)x\(s)@2x.png"))
}
