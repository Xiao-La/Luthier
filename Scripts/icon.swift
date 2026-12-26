// Draws the app icon: an open book whose fold is a lute string, with one word highlighted.
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
func color(_ h: Int, _ a: CGFloat = 1) -> NSColor { NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }

func draw(_ px: Int, full: Bool = false) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    // iOS cuts the corners itself.
    let tile = full ? NSBezierPath(rect: NSRect(x: 0, y: 0, width: 1024, height: 1024)) : NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: color(0xFBF5E8), ending: color(0xEBDDC0))!.draw(in: tile, angle: -90)
    if full { let t = NSAffineTransform(); t.translateX(by: 512, yBy: 512); t.scale(by: 1.16); t.translateX(by: -512, yBy: -512); t.concat() }
    // A lute's body: a pear with the neck going up.
    let body = NSBezierPath()
    body.move(to: NSPoint(x: 512, y: 700))
    body.curve(to: NSPoint(x: 706, y: 390), controlPoint1: NSPoint(x: 560, y: 610), controlPoint2: NSPoint(x: 706, y: 540))
    body.curve(to: NSPoint(x: 512, y: 212), controlPoint1: NSPoint(x: 706, y: 280), controlPoint2: NSPoint(x: 620, y: 212))
    body.curve(to: NSPoint(x: 318, y: 390), controlPoint1: NSPoint(x: 404, y: 212), controlPoint2: NSPoint(x: 318, y: 280))
    body.curve(to: NSPoint(x: 512, y: 700), controlPoint1: NSPoint(x: 318, y: 540), controlPoint2: NSPoint(x: 464, y: 610))
    color(0x3F3527).setFill(); body.fill()
    NSBezierPath(roundedRect: NSRect(x: 484, y: 640, width: 56, height: 180), xRadius: 14, yRadius: 14).fill()
    for y in [742, 782] { NSBezierPath(roundedRect: NSRect(x: 440, y: y, width: 144, height: 18), xRadius: 9, yRadius: 9).fill() }
    // Lines of text where the strings would be, one word highlighted.
    func line(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ c: NSColor) { c.setFill(); NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: 26), xRadius: 13, yRadius: 13).fill() }
    let paper = color(0xFBF5E8, 0.92)
    line(442, 500, 140, paper)
    line(404, 432, 84, paper); line(506, 432, 114, color(0x9DF0EE))
    line(394, 364, 236, paper)
    line(424, 296, 150, paper)
    NSGraphicsContext.current!.flushGraphics()
    if full {
        // The App Store wants no transparency at all.
        let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.draw(rep.cgImage!, in: CGRect(x: 0, y: 0, width: px, height: px))
        return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
    }
    return rep.representation(using: .png, properties: [:])!
}
if CommandLine.arguments.count > 2 { try draw(1024, full: true).write(to: folder.appending(path: "AppIcon.png")); exit(0) }
for s in [16, 32, 128, 256, 512] {
    try draw(s).write(to: folder.appending(path: "icon_\(s)x\(s).png"))
    try draw(s * 2).write(to: folder.appending(path: "icon_\(s)x\(s)@2x.png"))
}
