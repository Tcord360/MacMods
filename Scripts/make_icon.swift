// Draws the MacMod's app icon and writes an .iconset folder. Usage: swift make_icon.swift <out.iconset>
import AppKit

let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let inset = s * 0.1
    let body = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let bg = NSBezierPath(roundedRect: body, xRadius: s * 0.18, yRadius: s * 0.18)
    NSGradient(colors: [NSColor(red: 0.36, green: 0.42, blue: 1.0, alpha: 1),
                        NSColor(red: 0.55, green: 0.22, blue: 0.86, alpha: 1)])!.draw(in: bg, angle: -70)

    // Four soft tiles, one per tool, with a wrench & screwdriver on top.
    let pad = body.width * 0.12
    let gap = body.width * 0.06
    let tile = (body.width - pad * 2 - gap) / 2
    for r in 0..<2 {
        for c in 0..<2 {
            let rect = NSRect(x: body.minX + pad + CGFloat(c) * (tile + gap),
                              y: body.minY + pad + CGFloat(r) * (tile + gap), width: tile, height: tile)
            let p = NSBezierPath(roundedRect: rect, xRadius: tile * 0.26, yRadius: tile * 0.26)
            NSColor(white: 1, alpha: 0.13).setFill()
            p.fill()
        }
    }
    let config = NSImage.SymbolConfiguration(pointSize: s * 0.42, weight: .semibold)
        .applying(.init(paletteColors: [.white]))
    if let symbol = NSImage(systemSymbolName: "wrench.and.screwdriver.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(config) {
        let size = symbol.size
        let rect = NSRect(x: body.midX - size.width / 2, y: body.midY - size.height / 2,
                          width: size.width, height: size.height)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(white: 0, alpha: 0.25)
        shadow.shadowBlurRadius = s * 0.02
        shadow.shadowOffset = NSSize(width: 0, height: -s * 0.01)
        shadow.set()
        symbol.draw(in: rect)
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! render(size).write(to: URL(fileURLWithPath: "\(out)/icon_\(size)x\(size).png"))
    try! render(size * 2).write(to: URL(fileURLWithPath: "\(out)/icon_\(size)x\(size)@2x.png"))
}
