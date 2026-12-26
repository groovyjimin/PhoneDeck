import AppKit
// usage: make-icon.swift <output.png> <side> <rounded: 0|1>
let a = CommandLine.arguments, side = Int(a[2])!, s = CGFloat(side)
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let inset = a[3] == "1" ? s * 0.1 : 0, box = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
NSColor(red: 0.09, green: 0.10, blue: 0.12, alpha: 1).setFill()
NSBezierPath(roundedRect: box, xRadius: inset * 1.8, yRadius: inset * 1.8).fill()
let c: [(CGFloat, CGFloat, CGFloat)] = [(0.84,0.27,0.42),(0.30,0.33,0.39),(0.18,0.44,0.87),(0.30,0.33,0.39),(0.12,0.54,0.44),
    (0.30,0.33,0.39),(0.42,0.31,0.77),(0.30,0.33,0.39),(0.72,0.47,0.12)]
let m = box.width * 0.17, gap = box.width * 0.05, k = (box.width - 2 * m - 2 * gap) / 3
for i in 0..<9 {
    NSColor(red: c[i].0, green: c[i].1, blue: c[i].2, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: box.minX + m + CGFloat(i % 3) * (k + gap), y: box.maxY - m - k - CGFloat(i / 3) * (k + gap),
                                     width: k, height: k), xRadius: k * 0.24, yRadius: k * 0.24).fill()
}
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[1]))
