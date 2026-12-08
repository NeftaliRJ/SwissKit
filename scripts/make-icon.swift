// Renders the app icon (1024×1024 PNG) with Core Graphics, following the macOS icon grid:
// a continuous-corner squircle holding a fan of photo cards and an "edit" sparkle.
import AppKit

let S: CGFloat = 1024
let out = CommandLine.arguments[1]
let space = CGColorSpace(name: CGColorSpace.displayP3)!
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

// Work in top-left coordinates, like a design tool.
ctx.translateBy(x: 0, y: S)
ctx.scaleBy(x: 1, y: -1)

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat(hex >> 16 & 0xFF) / 255, CGFloat(hex >> 8 & 0xFF) / 255,
                                            CGFloat(hex & 0xFF) / 255, a])!
}

func gradient(_ colors: [CGColor], _ locations: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locations)!
}

/// Superellipse ("squircle"), the shape macOS uses for app icons.
func squircle(_ r: CGRect, n: CGFloat = 5) -> CGPath {
    let p = CGMutablePath()
    let (cx, cy, a, b) = (r.midX, r.midY, r.width / 2, r.height / 2)
    for i in 0...720 {
        let t = CGFloat(i) / 720 * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = cx + a * copysign(pow(abs(c), 2 / n), c)
        let y = cy + b * copysign(pow(abs(s), 2 / n), s)
        i == 0 ? p.move(to: CGPoint(x: x, y: y)) : p.addLine(to: CGPoint(x: x, y: y))
    }
    p.closeSubpath()
    return p
}

func roundedRect(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

// MARK: Body

let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = squircle(body)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 12), blur: 28, color: rgb(0x000000, 0.35))
ctx.addPath(bodyPath)
ctx.setFillColor(rgb(0x3B2FD0))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(bodyPath)
ctx.clip()
// Deep indigo → violet, diagonal.
ctx.drawLinearGradient(gradient([rgb(0x4F7BFF), rgb(0x5B4CF5), rgb(0x8B3FE6)], [0, 0.55, 1]),
                       start: CGPoint(x: 200, y: 100), end: CGPoint(x: 820, y: 924), options: [])
// Soft light from the top-left.
ctx.drawRadialGradient(gradient([rgb(0xFFFFFF, 0.28), rgb(0xFFFFFF, 0)]),
                       startCenter: CGPoint(x: 330, y: 230), startRadius: 0,
                       endCenter: CGPoint(x: 330, y: 230), endRadius: 560, options: [])
// Warm glow behind the photos.
ctx.drawRadialGradient(gradient([rgb(0xFF7AC6, 0.35), rgb(0xFF7AC6, 0)]),
                       startCenter: CGPoint(x: 560, y: 640), startRadius: 0,
                       endCenter: CGPoint(x: 560, y: 640), endRadius: 420, options: [])
ctx.restoreGState()

// Hairline inner edge for definition.
ctx.saveGState()
ctx.addPath(bodyPath)
ctx.setStrokeColor(rgb(0xFFFFFF, 0.18))
ctx.setLineWidth(3)
ctx.strokePath()
ctx.restoreGState()

// MARK: Photo cards

let cardSize = CGSize(width: 470, height: 370)
let center = CGPoint(x: 512, y: 548)

func withCard(angle: CGFloat, dx: CGFloat, dy: CGFloat, _ draw: (CGRect) -> Void) {
    ctx.saveGState()
    ctx.translateBy(x: center.x + dx, y: center.y + dy)
    ctx.rotate(by: angle * .pi / 180)
    draw(CGRect(x: -cardSize.width / 2, y: -cardSize.height / 2, width: cardSize.width, height: cardSize.height))
    ctx.restoreGState()
}

func backCard(_ r: CGRect, alpha: CGFloat) {
    ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 30, color: rgb(0x1A0B6B, 0.35))
    ctx.addPath(roundedRect(r, 52))
    ctx.setFillColor(rgb(0xFFFFFF, alpha))
    ctx.fillPath()
}

withCard(angle: -16, dx: -38, dy: -30) { backCard($0, alpha: 0.38) }
withCard(angle: -7, dx: -14, dy: -12) { backCard($0, alpha: 0.62) }

withCard(angle: 5, dx: 18, dy: 10) { r in
    // White frame with a strong but soft shadow.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 22), blur: 44, color: rgb(0x14063F, 0.45))
    ctx.addPath(roundedRect(r, 52))
    ctx.setFillColor(rgb(0xFFFFFF))
    ctx.fillPath()
    ctx.restoreGState()

    // Photo inside the frame.
    let photo = r.insetBy(dx: 26, dy: 26)
    ctx.saveGState()
    ctx.addPath(roundedRect(photo, 30))
    ctx.clip()

    // Sunset sky.
    ctx.drawLinearGradient(gradient([rgb(0xFFB25B), rgb(0xFF6F91), rgb(0xC46BFF)], [0, 0.5, 1]),
                           start: CGPoint(x: photo.midX, y: photo.maxY), end: CGPoint(x: photo.midX, y: photo.minY), options: [])

    // Sun.
    let sun = CGPoint(x: photo.minX + photo.width * 0.70, y: photo.minY + photo.height * 0.36)
    ctx.drawRadialGradient(gradient([rgb(0xFFF3B0, 0.9), rgb(0xFFF3B0, 0)]),
                           startCenter: sun, startRadius: 0, endCenter: sun, endRadius: 110, options: [])
    ctx.setFillColor(rgb(0xFFF6D5))
    ctx.fillEllipse(in: CGRect(x: sun.x - 42, y: sun.y - 42, width: 84, height: 84))

    // Mountains, back then front, with rounded peaks.
    func mountain(_ points: [CGPoint], _ top: CGColor, _ bottom: CGColor) {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: photo.minX - 10, y: photo.maxY + 10))
        for (i, pt) in points.enumerated() {
            if i > 0, i < points.count - 1 {
                p.addArc(tangent1End: pt, tangent2End: points[i + 1], radius: 26)
            } else {
                p.addLine(to: pt)
            }
        }
        p.addLine(to: CGPoint(x: photo.maxX + 10, y: photo.maxY + 10))
        p.closeSubpath()
        ctx.saveGState()
        ctx.addPath(p)
        ctx.clip()
        let ys = points.map(\.y)
        ctx.drawLinearGradient(gradient([top, bottom]), start: CGPoint(x: 0, y: ys.min()!),
                               end: CGPoint(x: 0, y: photo.maxY), options: [])
        ctx.restoreGState()
    }
    let w = photo.width, h = photo.height, x0 = photo.minX, y0 = photo.minY
    mountain([CGPoint(x: x0 - 10, y: y0 + h * 0.80), CGPoint(x: x0 + w * 0.58, y: y0 + h * 0.42),
              CGPoint(x: x0 + w + 10, y: y0 + h * 0.78)], rgb(0x7A5CFF), rgb(0x4B32C9))
    mountain([CGPoint(x: x0 - 10, y: y0 + h * 0.70), CGPoint(x: x0 + w * 0.28, y: y0 + h * 0.48),
              CGPoint(x: x0 + w * 0.62, y: y0 + h + 10)], rgb(0x3C2AB8), rgb(0x24137E))
    ctx.restoreGState()
}

// MARK: Sparkle

func sparkle(at c: CGPoint, radius r: CGFloat) {
    let p = CGMutablePath()
    let k: CGFloat = 0.16 // waist of the star
    p.move(to: CGPoint(x: c.x, y: c.y - r))
    p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + r * k, y: c.y - r * k))
    p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x + r * k, y: c.y + r * k))
    p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - r * k, y: c.y + r * k))
    p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x - r * k, y: c.y - r * k))
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: r * 0.5, color: rgb(0xFFFFFF, 0.9))
    ctx.addPath(p)
    ctx.setFillColor(rgb(0xFFFFFF))
    ctx.fillPath()
    ctx.restoreGState()
}

sparkle(at: CGPoint(x: 752, y: 300), radius: 74)
sparkle(at: CGPoint(x: 838, y: 400), radius: 30)

// MARK: Write

let image = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(dest, image, nil)
CGImageDestinationFinalize(dest)
