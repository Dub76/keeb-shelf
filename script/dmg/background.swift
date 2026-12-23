// Draws the background of the DMG window: swift script/dmg/background.swift script/dmg/background.tiff
import AppKit

// Everything important stays in the upper 410 points: Finder may cover the rest with its path and status bar.
let size = NSSize(width: 600, height: 500)

func color(_ hex: Int, _ alpha: Double = 1) -> NSColor {
    NSColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha)
}

func box(_ rect: NSRect, _ radius: Double, _ top: Int, _ bottom: Int) {
    NSGradient(starting: color(top), ending: color(bottom))!.draw(in: NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius), angle: 90)
}

func withShadow(_ blur: Double, _ offset: Double, _ alpha: Double, _ body: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowBlurRadius = blur
    shadow.shadowOffset = NSSize(width: 0, height: -offset)
    shadow.shadowColor = color(0x1E2A22, alpha)
    shadow.set()
    body()
    NSGraphicsContext.restoreGraphicsState()
}

func text(_ string: String, y: Double, font: NSFont, _ ink: Int) {
    let line = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color(ink)])
    line.draw(at: NSPoint(x: (size.width - line.size().width) / 2, y: y))
}

/// A keyboard with the key layout of the app icon, standing at `bottom`.
func keyboard(x: Double, bottom: Double, width: Double, body: (Int, Int), key: (Int, Int), accent: (Int, Int)) {
    let unit = width / 720
    let top = bottom - 364 * unit
    withShadow(10, 3, 0.4) { box(NSRect(x: x, y: top, width: width, height: 364 * unit), 48 * unit, body.0, body.1) }
    let rows: [[(Double, Double)]] = [
        [(40, 108), (172, 108), (304, 108), (436, 108), (568, 112)],
        [(40, 142), (206, 142), (372, 142), (538, 142)],
        [(40, 108), (172, 376), (572, 108)],
    ]
    for (row, keys) in rows.enumerated() {
        for (index, (left, keyWidth)) in keys.enumerated() {
            let isAccent = row == 0 && index == 0
            let rect = NSRect(x: x + left * unit, y: top + (38 + Double(row) * 104) * unit, width: keyWidth * unit, height: 86 * unit)
            let colors = isAccent ? accent : key
            box(rect, 18 * unit, colors.1, colors.1)
            box(NSRect(x: rect.minX + 6 * unit, y: rect.minY + 3 * unit, width: rect.width - 12 * unit, height: rect.height - 20 * unit), 14 * unit, colors.0, colors.0)
        }
    }
}

/// Glowing neon tubes. All glows come first, so that none tints a neighboring tube.
/// The glow is made of wide faint strokes, because a shadow blur would differ between the 1x and 2x image.
func neon(_ tubes: [(path: NSBezierPath, hex: Int, width: Double)]) {
    for tube in tubes {
        tube.path.lineCapStyle = .round
        tube.path.lineJoinStyle = .round
        color(tube.hex, 0.03).setStroke()
        for glow in stride(from: 26.0, through: 4, by: -2) {
            tube.path.lineWidth = tube.width + glow
            tube.path.stroke()
        }
    }
    for tube in tubes {
        color(tube.hex).setStroke()
        tube.path.lineWidth = tube.width
        tube.path.stroke()
    }
}

/// One of the nested tubes: in from the right as the shelf, around the left side, then behind the app towards the folder.
func tube(_ offset: Double) -> NSBezierPath {
    let left = 45 - offset, shelf = 361 + offset, top = 185 - offset, radius = 50 + offset
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 620, y: shelf))
    path.appendArc(from: NSPoint(x: left, y: shelf), to: NSPoint(x: left, y: top), radius: radius)
    path.appendArc(from: NSPoint(x: left, y: top), to: NSPoint(x: 336, y: top), radius: radius)
    path.line(to: NSPoint(x: 336 - abs(offset), y: top))
    return path
}

func draw() {
    // Dark wall with a soft green light behind the icons.
    box(NSRect(origin: .zero, size: size), 0, 0x14201A, 0x1B2A22)
    NSGraphicsContext.saveGraphicsState()
    let flatten = NSAffineTransform()
    flatten.translateX(by: 300, yBy: 190)
    flatten.scaleX(by: 330, yBy: 135)
    flatten.concat()
    NSGradient(starting: color(0x7FE3AE, 0.38), ending: color(0x7FE3AE, 0))!
        .draw(fromCenter: .zero, radius: 0, toCenter: .zero, radius: 1, options: [])
    NSGraphicsContext.restoreGraphicsState()

    text("Keeb Shelf installieren", y: 26, font: .systemFont(ofSize: 26, weight: .bold), 0xF2F7F3)
    text("App auf den Ordner „Applications“ ziehen", y: 59, font: .systemFont(ofSize: 13, weight: .medium), 0xB9CDBF)

    // The tubes are shelf and arrow in one.
    let arrowHead = NSBezierPath()
    arrowHead.move(to: NSPoint(x: 329, y: 157))
    arrowHead.line(to: NSPoint(x: 357, y: 185))
    arrowHead.line(to: NSPoint(x: 329, y: 213))
    let tubes = [(0xF2786B, 16.0), (0xFFB13B, 8), (0x3DB46F, 0), (0x5B8FD6, -8), (0x8F7BE0, -16)]
    neon(tubes.map { (tube($0.1), $0.0, 4) } + [(arrowHead, 0xFFB13B, 6)])

    // Light plates, because Finder writes the icon names in black on a picture. Centered on the icons in settings.py.
    for x in [160.0, 440] {
        box(NSRect(x: x - 54, y: 249, width: 108, height: 20), 5, 0xE9F1EA, 0xE9F1EA)
    }

    keyboard(x: 94, bottom: 343, width: 128, body: (0xF4EBDD, 0xD9CBB6), key: (0x4A6FA5, 0x34527F), accent: (0xF2786B, 0xC95548))
    keyboard(x: 236, bottom: 343, width: 128, body: (0x2B2D2C, 0x161817), key: (0x3DB46F, 0x24814B), accent: (0xFFB13B, 0xD0851A))
    keyboard(x: 378, bottom: 343, width: 128, body: (0x5B4B8A, 0x40336A), key: (0xF3E9FA, 0xCDBCDD), accent: (0x5FD3C6, 0x37A398))

    text("Beim ersten Start blockiert? Systemeinstellungen → Datenschutz & Sicherheit → „Trotzdem öffnen“", y: 388, font: .systemFont(ofSize: 11, weight: .medium), 0xD3E0D7)
}

// One image for normal and one for Retina displays.
let images = [1, 2].map { scale in
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale, bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    image.size = size
    // Top-left origin, like the icon positions in settings.py.
    let context = NSGraphicsContext(bitmapImageRep: image)!.cgContext
    context.translateBy(x: 0, y: size.height)
    context.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    draw()
    return image
}
let tiff = NSBitmapImageRep.tiffRepresentationOfImageReps(in: images, using: .lzw, factor: 0)!
try tiff.write(to: URL(filePath: CommandLine.arguments[1]))
