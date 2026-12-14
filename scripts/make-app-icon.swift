// Draws the app icon and writes two forms of it, which scripts/build-app.sh puts in the bundle:
//
// - assets/AppIcon.icon, the layered form macOS 26 and later expect. macOS shapes it, lights it and
//   makes its dark and tinted versions itself; an icon in the older form it shows boxed on a grey
//   tile. Xcode's actool compiles it.
// - assets/AppIcon.icns, the finished picture, for macOS 14 and 15 and for builds without Xcode.
//
//   swift scripts/make-app-icon.swift
//
// Everything is vector, drawn once per size rather than scaled from one bitmap, so the small sizes
// stay sharp. The design: a squircle in the purple of the Smart Scan screen, a white planet with a
// ring around it for the space on your Mac, and a sparkle for a clean one.
import AppKit
import CoreGraphics
import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments.first.map {
    URL(fileURLWithPath: $0).deletingLastPathComponent().deletingLastPathComponent().path
} ?? ".")

// The whole drawing is described on a 1024 grid, y upward, and scaled from there.
let grid: CGFloat = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
}

func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations)!
}

/// Apple's icon outline is a superellipse, not a rounded rectangle: the corners flow into the sides
/// instead of meeting an arc. An exponent of 5 matches it closely.
func squircle(center: CGPoint, radius: CGFloat, exponent: CGFloat = 5, steps: Int = 1440) -> CGPath {
    let path = CGMutablePath()
    for step in 0...steps {
        let t = CGFloat(step) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let point = CGPoint(x: center.x + radius * copysign(pow(abs(c), 2 / exponent), c),
                            y: center.y + radius * copysign(pow(abs(s), 2 / exponent), s))
        step == 0 ? path.move(to: point) : path.addLine(to: point)
    }
    path.closeSubpath()
    return path
}

/// A tilted ellipse, or the part of it from angle `from` to `to` in its own frame: a circle's curves,
/// stretched and turned, so the outline stays smooth. A polygon of short lines leaves seams across
/// the stroke. The lower half (π to 2π) is the near side of the ring, in front of the planet.
func orbit(center: CGPoint, rx: CGFloat, ry: CGFloat, tilt: CGFloat, from: CGFloat = 0, to: CGFloat = 2 * .pi) -> CGPath {
    let frame = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: tilt).scaledBy(x: rx, y: ry)
    let path = CGMutablePath()
    if to - from >= 2 * .pi {
        path.addEllipse(in: CGRect(x: -1, y: -1, width: 2, height: 2), transform: frame)
    } else {
        path.addArc(center: .zero, radius: 1, startAngle: from, endAngle: to, clockwise: false, transform: frame)
    }
    return path
}

/// Draws `body` with a shadow cast by all of it at once. Core Graphics shadows a long stroke piece
/// by piece otherwise, and the pieces show as seams.
func withShadow(_ ctx: CGContext, offset: CGFloat, blur: CGFloat, color shadow: CGColor, _ body: () -> Void) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -offset), blur: blur, color: shadow)
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    body()
    ctx.endTransparencyLayer()
    ctx.restoreGState()
}

/// A four-pointed sparkle whose sides curve inward, like the SF Symbol the app uses for Smart Scan.
func sparkle(center c: CGPoint, radius r: CGFloat) -> CGPath {
    let pinch = r * 0.16
    let path = CGMutablePath()
    path.move(to: CGPoint(x: c.x, y: c.y + r))
    path.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + pinch, y: c.y + pinch))
    path.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x + pinch, y: c.y - pinch))
    path.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - pinch, y: c.y - pinch))
    path.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x - pinch, y: c.y + pinch))
    path.closeSubpath()
    return path
}

func draw(into ctx: CGContext, pixels: CGFloat) {
    ctx.scaleBy(x: pixels / grid, y: pixels / grid)
    ctx.setLineCap(.round)

    // The body sits inside the grid the way macOS expects, leaving room for its shadow.
    let body = squircle(center: CGPoint(x: 512, y: 522), radius: 412)

    // Shadow first, cast by a flat fill that the gradient then covers.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 26, color: color(0x000000, 0.32))
    ctx.addPath(body)
    ctx.setFillColor(color(0x5B43C9))
    ctx.fillPath()
    ctx.restoreGState()

    // Body: the Smart Scan purple, lit from the top.
    ctx.saveGState()
    ctx.addPath(body)
    ctx.clip()
    ctx.drawLinearGradient(gradient(bodyColors.map { color($0) }, [0, 0.5, 1]),
                           start: CGPoint(x: 360, y: 934), end: CGPoint(x: 664, y: 110),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    // A soft light near the top, so the face is not flat.
    ctx.drawRadialGradient(gradient([color(0xFFFFFF, 0.30), color(0xFFFFFF, 0)], [0, 1]),
                           startCenter: CGPoint(x: 512, y: 920), startRadius: 0,
                           endCenter: CGPoint(x: 512, y: 920), endRadius: 640, options: [])
    // The lit edge along the rim.
    ctx.addPath(body)
    ctx.setStrokeColor(color(0xFFFFFF, 0.22))
    ctx.setLineWidth(8)
    ctx.strokePath()
    ctx.restoreGState()

    drawForeground(into: ctx, pixels: pixels)
}

/// The colors of the body, lightest first, top left to bottom right.
let bodyColors: [UInt32] = [0x9C82FF, 0x6E52E2, 0x2F2183]

/// The planet, its ring and the sparkles, on the same grid as the body, which spans 824 of it.
func drawForeground(into ctx: CGContext, pixels: CGFloat) {
    let planet = CGPoint(x: 494, y: 486)
    let radius: CGFloat = 196
    // At Finder's smallest sizes the ring needs about a pixel of width, and the planet a deeper
    // lavender so the white ring still shows against it.
    let small = pixels <= 32
    let ring = (rx: CGFloat(352), ry: CGFloat(106), tilt: CGFloat(0.36), width: max(30, 1.1 * grid / pixels))

    let disc = CGPath(ellipseIn: CGRect(x: planet.x - radius, y: planet.y - radius, width: radius * 2, height: radius * 2), transform: nil)

    // The planet's shadow first, so it falls on the purple but not on the ring, which passes
    // behind the planet. On the white ring the blur's outer edge would show as a line.
    withShadow(ctx, offset: 16, blur: 36, color: color(0x1A0E5E, 0.50)) {
        ctx.addPath(disc)
        ctx.setFillColor(color(0xD9D0FF))
        ctx.fillPath()
    }

    // The whole ring. The planet then hides the far side of it.
    withShadow(ctx, offset: 8, blur: 16, color: color(0x1A0E5E, 0.40)) {
        ctx.addPath(orbit(center: planet, rx: ring.rx, ry: ring.ry, tilt: ring.tilt))
        ctx.setStrokeColor(color(0xFFFFFF))
        ctx.setLineWidth(ring.width)
        ctx.strokePath()
    }

    // The planet: white glass, lit from the top left.
    ctx.saveGState()
    ctx.addPath(disc)
    ctx.clip()
    let shades = small ? [color(0xE6DFFF), color(0xB9A9FF), color(0x8C75F0)] : [color(0xFFFFFF), color(0xEEE9FF), color(0xB3A2FF)]
    ctx.drawRadialGradient(gradient(shades, [0, 0.45, 1]),
                           startCenter: CGPoint(x: planet.x - 70, y: planet.y + 84), startRadius: 0,
                           endCenter: planet, endRadius: radius, options: [.drawsAfterEndLocation])

    // The near side of the ring again, over the planet only, so it passes in front. Its ends lie
    // outside the planet, where the ring is already drawn, so no seam shows.
    withShadow(ctx, offset: 8, blur: 14, color: color(0x24157A, 0.45)) {
        ctx.addPath(orbit(center: planet, rx: ring.rx, ry: ring.ry, tilt: ring.tilt, from: .pi, to: 2 * .pi))
        ctx.setStrokeColor(color(0xFFFFFF))
        ctx.setLineWidth(ring.width)
        ctx.strokePath()
    }
    ctx.restoreGState()

    // Sparkles: a large one up right, and a small one, each only where there are pixels enough for it.
    guard pixels >= 32 else { return }
    withShadow(ctx, offset: 4, blur: 12, color: color(0x24157A, 0.35)) {
        ctx.addPath(sparkle(center: CGPoint(x: 748, y: 762), radius: 90))
        if pixels >= 64 { ctx.addPath(sparkle(center: CGPoint(x: 258, y: 772), radius: 40)) }
        ctx.setFillColor(color(0xFFFFFF))
        ctx.fillPath()
    }
}

func render(pixels: Int, _ drawing: (CGContext) -> Void) -> Data {
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setAllowsAntialiasing(true)
    ctx.interpolationQuality = .high
    drawing(ctx)
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

func render(pixels: Int) -> Data {
    render(pixels: pixels) { draw(into: $0, pixels: CGFloat(pixels)) }
}

// MARK: The layered icon

/// "srgb:0.61176,0.50980,1.00000,1.00000", the way icon.json writes a color.
func iconColor(_ hex: UInt32) -> String {
    let parts = [(hex >> 16) & 0xFF, (hex >> 8) & 0xFF, hex & 0xFF].map { String(format: "%.5f", Double($0) / 255) }
    return "srgb:" + parts.joined(separator: ",") + ",1.00000"
}

let layered = root.appendingPathComponent("assets/AppIcon.icon")
try? FileManager.default.removeItem(at: layered)
try FileManager.default.createDirectory(at: layered.appendingPathComponent("Assets"), withIntermediateDirectories: true)
// macOS draws the body itself, edge to edge of the canvas, so the foreground grows from the 824 the
// body spans in the picture to the whole 1024.
try render(pixels: 1024) { ctx in
    ctx.translateBy(x: 512, y: 512)
    ctx.scaleBy(x: 512 / 412, y: 512 / 412)
    ctx.translateBy(x: -512, y: -522)
    drawForeground(into: ctx, pixels: 1024)
}.write(to: layered.appendingPathComponent("Assets/Foreground.png"))
let manifest: [String: Any] = [
    "fill": [
        "linear-gradient": [iconColor(bodyColors[0]), iconColor(bodyColors[2])],
        // Top left to bottom right; y grows downward here. Decimals so the file reads 0.35, not 0.34999….
        "orientation": ["start": ["x": NSDecimalNumber(string: "0.35"), "y": 0], "stop": ["x": NSDecimalNumber(string: "0.65"), "y": 1]],
    ],
    "groups": [[
        "layers": [["image-name": "Foreground.png", "name": "Foreground"]],
        "shadow": ["kind": "neutral", "opacity": 0.5],
        "translucency": ["enabled": false, "value": 0.5],
    ]],
    "supported-platforms": ["squares": "shared"],
]
try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
    .write(to: layered.appendingPathComponent("icon.json"))
print("wrote \(layered.path)")

// MARK: The finished picture

let iconset = root.appendingPathComponent("dist/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

for base in [16, 32, 128, 256, 512] {
    try render(pixels: base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(pixels: base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
// iconutil packs the sizes into the single file a bundle carries.
let icns = root.appendingPathComponent("assets/AppIcon.icns")
try FileManager.default.createDirectory(at: icns.deletingLastPathComponent(), withIntermediateDirectories: true)
let convert = Process()
convert.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
convert.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
try convert.run()
convert.waitUntilExit()
guard convert.terminationStatus == 0 else {
    FileHandle.standardError.write(Data("iconutil failed\n".utf8))
    exit(1)
}
print("wrote \(icns.path)")
