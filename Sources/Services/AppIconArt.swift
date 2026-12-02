import AppKit
import CoreText

/// The Cadence icon: a progress ring with a check in it, on a tile that runs from blue to green.
/// The Dock icon is drawn from this at launch; the icon files in the asset catalogs are exported from here too
/// (debug flag -exportIcons). (`family` is kept for callers; the icon has no lettering.)
enum AppIconArt {
    static let blue = NSColor(srgbRed: 0.16, green: 0.45, blue: 0.95, alpha: 1)
    static let teal = NSColor(srgbRed: 0.10, green: 0.62, blue: 0.78, alpha: 1)
    static let green = NSColor(srgbRed: 0.20, green: 0.78, blue: 0.46, alpha: 1)
    static let dot = NSColor(srgbRed: 1.0, green: 0.86, blue: 0.45, alpha: 1)

    enum Shape { case mac, square, rounded }

    static func bitmap(size: Int, shape: Shape, family: String = AppFont.family) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw(in: CGFloat(size), shape: shape)
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    static func image(size: Int = 512, family: String = AppFont.family) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size))
        img.addRepresentation(bitmap(size: size, shape: .mac))
        return img
    }

    private static func draw(in size: CGFloat, shape: Shape) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let k = size / 1024
        // macOS icons sit inside the canvas with room for a shadow; iPhone icons fill it (iOS rounds the corners).
        let inset: CGFloat = shape == .mac ? 100 * k : 0
        let radius: CGFloat = shape == .mac ? 185 * k : shape == .rounded ? 180 * k : 0
        let box = CGRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
        let path = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
        if shape == .mac {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -12 * k), blur: 30 * k, color: NSColor.black.withAlphaComponent(0.35).cgColor)
            ctx.addPath(path); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
            ctx.restoreGState()
        }
        // The tile: blue at the top left to green at the bottom right, with a soft highlight in the top half.
        ctx.saveGState()
        ctx.addPath(path); ctx.clip()
        let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [blue.cgColor, teal.cgColor, green.cgColor] as CFArray, locations: [0, 0.5, 1])!
        ctx.drawLinearGradient(grad, start: CGPoint(x: box.minX, y: box.maxY), end: CGPoint(x: box.maxX, y: box.minY), options: [])
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.08).cgColor)
        ctx.fillEllipse(in: CGRect(x: box.minX - box.width * 0.2, y: box.midY, width: box.width * 1.4, height: box.height))
        ctx.restoreGState()

        let c = CGPoint(x: size / 2, y: size / 2)
        let r = box.width * (shape == .mac ? 0.29 : 0.27)
        let lw = box.width * (shape == .mac ? 0.075 : 0.07)
        // The track, then a progress arc of three quarters with round caps.
        ctx.setLineCap(.round)
        ctx.setLineWidth(lw)
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.28).cgColor)
        ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.addArc(center: c, radius: r, startAngle: .pi / 2, endAngle: .pi / 2 - 1.5 * .pi, clockwise: true)
        ctx.strokePath()
        // A dot at the end of the arc, like the tip of a clock hand.
        let end = CGPoint(x: c.x + r * cos(.pi / 2 - 1.5 * .pi), y: c.y + r * sin(.pi / 2 - 1.5 * .pi))
        ctx.setFillColor(dot.cgColor)
        ctx.fillEllipse(in: CGRect(x: end.x - lw * 0.75, y: end.y - lw * 0.75, width: lw * 1.5, height: lw * 1.5))
        // The check in the middle.
        ctx.setLineJoin(.round)
        ctx.setLineWidth(lw * 0.95)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.move(to: CGPoint(x: c.x - r * 0.45, y: c.y + r * 0.02))
        ctx.addLine(to: CGPoint(x: c.x - r * 0.1, y: c.y - r * 0.33))
        ctx.addLine(to: CGPoint(x: c.x + r * 0.5, y: c.y + r * 0.35))
        ctx.strokePath()
    }

    /// The icon for use inside the app (sidebar): the tile edge to edge, without the Dock version's margin,
    /// outline and shadow.
    static func badge(points: Int, family: String = AppFont.family) -> NSImage {
        let img = NSImage(size: NSSize(width: points, height: points))
        img.addRepresentation(bitmap(size: points * 2, shape: .rounded, family: family))
        return img
    }

    /// Writes the icon files the asset catalogs and the website use (debug flag `-exportIcons <dir>`).
    static func export(to dir: URL, family: String) throws {
        func png(_ size: Int, _ shape: Shape, _ name: String) throws {
            try bitmap(size: size, shape: shape, family: family).representation(using: .png, properties: [:])!
                .write(to: dir.appendingPathComponent(name))
        }
        try png(1024, .mac, "mac-1024.png")
        try png(1024, .square, "ios-1024.png")
        try png(1024, .rounded, "web-1024.png")
    }

    /// The Dock icon while Cadence runs.
    @MainActor static func applyToDock() { NSApp.applicationIconImage = image() }
}
