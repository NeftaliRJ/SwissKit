import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import SwissKit

private func decode(_ data: Data) -> CGImage? {
    guard let s = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(s, 0, nil)
}

/// Smooth gradient with a soft transparent edge — the hard case for palettes.
private func gradient(width: Int = 320, height: Int = 200, alpha: Bool = true) -> CGImage {
    let ctx = ImageWriter.makeContext(width: width, height: height)!
    for x in 0..<width {
        let t = CGFloat(x) / CGFloat(width)
        ctx.setFillColor(CGColor(red: t, green: 0.4, blue: 1 - t, alpha: alpha ? max(0.05, 1 - t * 0.9) : 1))
        ctx.fill(CGRect(x: x, y: 0, width: 1, height: height))
    }
    return ctx.makeImage()!
}

/// Flat-color "screenshot".
private func flat() -> CGImage {
    let ctx = ImageWriter.makeContext(width: 400, height: 300)!
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
    ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1)); ctx.fill(CGRect(x: 20, y: 20, width: 200, height: 40))
    ctx.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1)); ctx.fill(CGRect(x: 20, y: 100, width: 360, height: 4))
    return ctx.makeImage()!
}

@Test func exactPaletteIsLossless() throws {
    let image = flat()
    let q = try #require(Quantizer.quantize(image, maxColors: 256, dither: false))
    #expect(q.isExact && q.palette.count == 3)
    let png = PNGEncoder.encode(q)
    let decoded = try #require(decode(png))
    let a = try #require(Pixels.rgba(decoded)), b = try #require(Pixels.rgba(image))
    var firstDiff = -1
    for i in a.indices where a[i] != b[i] { firstDiff = i; break }
    #expect(firstDiff == -1)
    #expect((CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithData(png as CFData, nil)!, 0, nil) as? [CFString: Any])?[kCGImagePropertyDepth] as? Int == 2)
}

@Test func paletteKeepsTransparency() throws {
    let image = gradient()
    let q = try #require(Quantizer.quantize(image, maxColors: 64, dither: true))
    #expect(q.palette.count <= 64)
    let decoded = try #require(decode(PNGEncoder.encode(q)))
    let px = try #require(Pixels.rgba(decoded))
    // Right edge is mostly transparent, left edge opaque.
    #expect(px[3] == 255)
    #expect(px[(319) * 4 + 3] < 60)
    #expect(Optimizer.visualQuality(of: PNGEncoder.encode(q), against: image) > 0.9)
}

@Test func losslessPNGRoundTrips() throws {
    let image = gradient(alpha: false)
    let data = try #require(PNGEncoder.encodeLossless(image))
    let decoded = try #require(decode(data))
    #expect(Pixels.rgba(decoded) == Pixels.rgba(image))
}

@Test func maxSizeIsRespected() throws {
    let image = gradient(width: 1200, height: 800, alpha: false)
    var s = OptimizeSettings()
    s.format = .jpeg
    s.goal = .maxSize
    s.maxKB = 20
    let r = try Optimizer.run(image, settings: s)
    #expect(r.size <= 20 * 1024)
    #expect(!r.overTarget)
}

@Test func autoPicksSmallestAndResizes() throws {
    var s = OptimizeSettings()
    s.maxSide = 160
    let r = try Optimizer.run(flat(), settings: s)
    #expect(r.pixelSize == CGSize(width: 160, height: 120))
    #expect(decode(r.data) != nil)
    print("auto(flat) →", r.format, r.size, "bytes")
}

/// Opt-in benchmark: SWISSKIT_BENCH_IMAGE=/path/photo.png scripts/test.sh -c release --filter benchmark
@Test func benchmarkPhoto() throws {
    guard let path = ProcessInfo.processInfo.environment["SWISSKIT_BENCH_IMAGE"],
          let small = ImageLoader.cgImage(at: URL(fileURLWithPath: path)) else { return }
    // Upscale to ~12 MP, the size of an iPhone photo.
    let image = try #require(Pixels.resized(small, width: 4032, height: 3024))
    for format in OptimizeFormat.allCases {
        var s = OptimizeSettings()
        s.format = format
        let start = Date()
        let r = try Optimizer.run(image, settings: s)
        print(String(format: "%@ → %@ %8d bytes  ssim %.3f  %.2fs", format.label, r.format.label, r.size,
                     Optimizer.visualQuality(of: r.data, against: image), Date().timeIntervalSince(start)))
    }
}
