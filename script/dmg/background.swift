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

/// A keyboard with the key layout of the app icon, standing on the shelf at `bottom`.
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

func draw() {
    // Wall. Light, because Finder writes the icon names in black on a picture.
    box(NSRect(origin: .zero, size: size), 0, 0xF1F6EF, 0xC9DDCF)
    NSGradient(starting: color(0xFFFFFF, 0.8), ending: color(0xFFFFFF, 0))!
        .draw(fromCenter: NSPoint(x: 300, y: 150), radius: 0, toCenter: NSPoint(x: 300, y: 150), radius: 330, options: [])

    text("Keeb Shelf installieren", y: 28, font: .systemFont(ofSize: 24, weight: .bold), 0x1D4A33)
    text("App auf den Ordner „Applications“ ziehen", y: 60, font: .systemFont(ofSize: 13, weight: .medium), 0x3D5E4B)

    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 262, y: 182))
    arrow.line(to: NSPoint(x: 336, y: 182))
    arrow.move(to: NSPoint(x: 316, y: 162))
    arrow.line(to: NSPoint(x: 338, y: 182))
    arrow.line(to: NSPoint(x: 316, y: 202))
    arrow.lineWidth = 7
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    color(0x2F9D5F).setStroke()
    arrow.stroke()

    // Shelf with its shadow on the wall, then the keyboards on top.
    withShadow(18, 10, 0.35) { box(NSRect(x: 24, y: 362, width: 552, height: 15), 3, 0xB98352, 0x8F5F38) }
    box(NSRect(x: 24, y: 362, width: 552, height: 4), 2, 0xDDAE7C, 0xC99663)
    keyboard(x: 48, bottom: 362, width: 146, body: (0xF4EBDD, 0xD9CBB6), key: (0x4A6FA5, 0x34527F), accent: (0xF2786B, 0xC95548))
    keyboard(x: 220, bottom: 362, width: 160, body: (0x2B2D2C, 0x161817), key: (0x3DB46F, 0x24814B), accent: (0xFFB13B, 0xD0851A))
    keyboard(x: 406, bottom: 362, width: 146, body: (0x5B4B8A, 0x40336A), key: (0xF3E9FA, 0xCDBCDD), accent: (0x5FD3C6, 0x37A398))

    text("Beim ersten Start blockiert? Systemeinstellungen → Datenschutz & Sicherheit → „Trotzdem öffnen“", y: 390, font: .systemFont(ofSize: 11, weight: .medium), 0x2F4D3C)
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
