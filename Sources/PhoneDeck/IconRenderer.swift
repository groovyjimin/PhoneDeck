import AppKit
import DeckCore

/// Turns button icons into PNG data URLs, because Safari cannot draw SF Symbols by name.
@MainActor
enum IconRenderer {
    private static var cache: [String: String] = [:]

    static func dataURL(for icon: DeckIcon, dark: Bool) -> String? {
        let key: String, image: NSImage?, tint: Bool
        switch icon {
        case .emoji: return nil
        case .symbol(let name):
            key = "s:\(dark):" + name
            if let hit = cache[key] { return hit }
            image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 80, weight: .medium))
            tint = true
        case .app(let path):
            key = "a:" + path
            if let hit = cache[key] { return hit }
            image = appIcon(path)
            tint = false
        case .drawing(let svg, let multicolor):
            key = "d:\(dark):" + svg
            if let hit = cache[key] { return hit }
            image = drawing(svg)
            tint = !multicolor
        }
        guard let image, let png = png(image, side: 256, tint: tint ? (dark ? .black : .white) : nil) else { return nil }
        let url = "data:image/png;base64," + png.base64EncodedString()
        cache[key] = url
        return url
    }

    /// Safari in /Applications is a link, whose icon would carry an alias arrow.
    static func appIcon(_ path: String) -> NSImage {
        NSWorkspace.shared.icon(forFile: URL(fileURLWithPath: path).resolvingSymlinksInPath().path)
    }

    private static let drawings = NSCache<NSString, NSImage>()
    static func drawing(_ svg: String) -> NSImage? {
        if let hit = drawings.object(forKey: svg as NSString) { return hit }
        guard let image = NSImage(data: Data(svg.utf8)) else { return nil }
        drawings.setObject(image, forKey: svg as NSString)
        return image
    }

    private static func png(_ image: NSImage, side: Int, tint: NSColor?) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        let full = CGFloat(side), scale = full / max(image.size.width, image.size.height, 1)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: (full - size.width) / 2, y: (full - size.height) / 2,
                              width: size.width, height: size.height))
        if let tint {
            // Recolour what was drawn, so cut-outs inside a symbol stay transparent.
            tint.set()
            NSRect(x: 0, y: 0, width: full, height: full).fill(using: .sourceIn)
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
