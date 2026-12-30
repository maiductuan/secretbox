// Draws the app icon (gold key on purple) into an .iconset folder for iconutil.
import AppKit

func rgb(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

// Drawn on a 1024x1024 canvas.
func draw() {
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(colors: [rgb(0x9B4DE0), rgb(0x4B45D6), rgb(0x231F6B)])!.draw(in: tile, angle: -65)

    // Soft glow behind the key
    rgb(0xFFFFFF).withAlphaComponent(0.10).setFill()
    NSBezierPath(ovalIn: NSRect(x: 232, y: 232, width: 560, height: 560)).fill()

    let turn = NSAffineTransform()
    turn.translateX(by: 512, yBy: 512)
    turn.rotate(byDegrees: 45)
    turn.concat()

    // Bow (left), shaft and two teeth
    let key = NSBezierPath()
    key.appendOval(in: NSRect(x: -300, y: -150, width: 300, height: 300))
    key.appendRoundedRect(NSRect(x: -40, y: -45, width: 350, height: 90), xRadius: 30, yRadius: 30)
    key.appendRoundedRect(NSRect(x: 145, y: -140, width: 65, height: 120), xRadius: 18, yRadius: 18)
    key.appendRoundedRect(NSRect(x: 245, y: -115, width: 65, height: 135), xRadius: 18, yRadius: 18)

    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 30
    shadow.shadowOffset = NSSize(width: 0, height: -18)
    shadow.set()
    rgb(0xFFC83D).setFill()
    key.fill()  // non-zero fill merges the overlapping parts
    NSGraphicsContext.restoreGraphicsState()

    // Hole in the bow
    rgb(0x3F36A8).setFill()
    NSBezierPath(ovalIn: NSRect(x: -225, y: -55, width: 110, height: 110)).fill()
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let s = NSAffineTransform()
        s.scale(by: CGFloat(px) / 1024)
        s.concat()
        draw()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        try rep.representation(using: .png, properties: [:])!
            .write(to: out.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
    }
}
