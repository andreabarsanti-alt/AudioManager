// Draws app/AppIcon.icns: a waveform cut in two. Run: swift scripts/make-icon.swift
import AppKit

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = s * 0.09, r = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    NSGradient(starting: NSColor(red: 0.52, green: 0.14, blue: 0.08, alpha: 1), ending: NSColor(red: 0.93, green: 0.44, blue: 0.20, alpha: 1))!
        .draw(in: NSBezierPath(roundedRect: r, xRadius: s * 0.2, yRadius: s * 0.2), angle: 90)
    // Two songs: the left one white, the right one pale, with the cut between them.
    let left: [CGFloat] = [0.16, 0.34, 0.52, 0.28], right: [CGFloat] = [0.24, 0.46, 0.32, 0.14]
    let w = s * 0.05, step = s * 0.082, gap = s * 0.062
    func bar(_ x: CGFloat, _ h: CGFloat, _ c: NSColor) {
        c.setFill()
        NSBezierPath(roundedRect: NSRect(x: x - w / 2, y: s / 2 - h * s / 2, width: w, height: h * s), xRadius: w / 2, yRadius: w / 2).fill()
    }
    for i in 0..<4 {
        bar(s / 2 - gap - w / 2 - CGFloat(3 - i) * step, left[i], .white)
        bar(s / 2 + gap + w / 2 + CGFloat(i) * step, right[i], NSColor(red: 1, green: 0.84, blue: 0.70, alpha: 1))
    }
    let cut = NSBezierPath()
    cut.move(to: NSPoint(x: s / 2, y: s * 0.2)); cut.line(to: NSPoint(x: s / 2, y: s * 0.8))
    cut.lineWidth = max(1, s * 0.014)
    if px >= 64 { cut.setLineDash([s * 0.035, s * 0.028], count: 2, phase: 0) }
    NSColor(white: 1, alpha: 0.85).setStroke(); cut.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AudioManager.iconset")
try? FileManager.default.removeItem(at: dir)
try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! draw(px).write(to: dir.appendingPathComponent("icon_\(name).png"))
}
let out = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../app/AppIcon.icns").standardizedFileURL
let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil"); p.arguments = ["-c", "icns", dir.path, "-o", out.path]
try! p.run(); p.waitUntilExit()
print("Wrote \(out.path)")
