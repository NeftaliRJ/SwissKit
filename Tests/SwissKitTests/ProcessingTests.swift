import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import AppKit
import CoreImage
@testable import SwissKit

/// Writes outputs to a temp folder instead of ~/Downloads.
private let outputDir: URL = {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("SwissKitTests-\(UUID().uuidString)")
    UserDefaults.standard.set(url.path, forKey: Output.folderKey)
    UserDefaults.standard.set(false, forKey: Output.byDateKey)
    return url
}()

private func makeImage(width: Int = 400, height: Int = 300) -> CGImage {
    let ctx = ImageWriter.makeContext(width: width, height: height)!
    ctx.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    ctx.setFillColor(CGColor(red: 1, green: 0.8, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height / 2))
    return ctx.makeImage()!
}

/// JPEG rotated via EXIF orientation 6, with GPS and camera info.
private func makeJPEG() throws -> URL {
    _ = outputDir
    try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
    let url = outputDir.appendingPathComponent("input-\(UUID().uuidString.prefix(6)).jpg")
    let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, makeImage(), [
        kCGImagePropertyOrientation: 6,
        kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 40.4, kCGImagePropertyGPSLatitudeRef: "N"],
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "iPhone Test"],
    ] as CFDictionary)
    #expect(CGImageDestinationFinalize(dest))
    return url
}

private func props(_ url: URL) -> [CFString: Any] {
    CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil) as? [CFString: Any] ?? [:]
}

@Test func loaderAppliesOrientation() throws {
    let image = ImageLoader.cgImage(at: try makeJPEG())!
    #expect(image.width == 300 && image.height == 400)
}

@Test func convertToEveryFormat() throws {
    let input = try makeJPEG()
    for format in ImageFormat.available {
        let out = try Processing.convert(input, to: format, quality: 0.8)
        #expect(out.pathExtension == format.fileExtension)
        let image = ImageLoader.cgImage(at: out)
        #expect(image?.width == 300, "\(format)")
    }
}

@Test func resizeLongestSide() throws {
    var spec = Processing.ResizeSpec()
    spec.mode = .longest
    spec.longest = 200
    let out = try Processing.resize(try makeJPEG(), spec: spec)
    let image = ImageLoader.cgImage(at: out)!
    #expect(image.width == 150 && image.height == 200)
}

@Test func resizeNeverUpscalesByDefault() {
    var spec = Processing.ResizeSpec()
    spec.mode = .percent
    spec.percent = 150
    #expect(spec.target(for: CGSize(width: 100, height: 50)) == CGSize(width: 100, height: 50))
}

@Test func rotateClockwise() throws {
    let out = try Processing.rotate(try makeJPEG(), transform: .init(quarterTurns: 1))
    let image = ImageLoader.cgImage(at: out)!
    #expect(image.width == 400 && image.height == 300)
}

@Test func stripAllMetadataKeepsOrientation() throws {
    let input = try makeJPEG()
    let out = try Processing.stripMetadata(input, locationOnly: false)
    let p = props(out)
    #expect(p[kCGImagePropertyGPSDictionary] == nil)
    #expect((p[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] == nil)
    #expect(p[kCGImagePropertyOrientation] as? Int == 6)
}

@Test func stripLocationOnly() throws {
    let out = try Processing.stripMetadata(try makeJPEG(), locationOnly: true)
    let p = props(out)
    #expect(p[kCGImagePropertyGPSDictionary] == nil)
    #expect(p[kCGImagePropertyOrientation] as? Int == 6)
}

@Test func redactOnlyTouchesRegions() {
    let image = makeImage()
    let effected = Redactor.effected(image, style: .solid, intensity: 0.5)!
    let result = Redactor.render(image, effected: effected, regions: [RedactRegion(rect: CGRect(x: 0, y: 0, width: 50, height: 50))])!
    let rep = NSBitmapImageRep(cgImage: result)
    #expect(rep.colorAt(x: 10, y: 10)!.brightnessComponent < 0.05) // inside: black
    #expect(rep.colorAt(x: 300, y: 10)!.brightnessComponent > 0.5) // outside: untouched
}

@Test @MainActor func beautifyRendersAtFullSize() {
    let image = makeImage()
    let settings = BeautifySettings()
    let renderer = ImageRenderer(content: BeautifiedImage(image: image, settings: settings))
    renderer.scale = 1
    let output = renderer.cgImage!
    #expect(output.size == settings.layout(for: image.size).canvas)
}

@Test @MainActor func annotationsRenderAtImageSize() {
    let image = makeImage()
    let arrow = Annotation(kind: .arrow, color: .red, weight: 1, start: .init(x: 20, y: 20), end: .init(x: 200, y: 150))
    let renderer = ImageRenderer(content: AnnotatedImage(image: image, annotations: [arrow]))
    renderer.scale = 1
    let output = renderer.cgImage!
    #expect(output.size == image.size)
    let rep = NSBitmapImageRep(cgImage: output)
    let mid = rep.colorAt(x: 110, y: 85)!.usingColorSpace(.sRGB)!
    #expect(mid.redComponent > 0.8 && mid.greenComponent < 0.5) // arrow drawn mid-way, not mirrored
}

@Test func colorFormats() {
    let c = RGBColor(r: 255, g: 87, b: 51)
    #expect(c.hex == "#FF5733")
    #expect(c.hsl == "hsl(11, 100%, 60%)")
    #expect(RGBColor(hex: "#FF5733") == c)
}

/// Lossless (orientation tag) rotation must look exactly like rotating the pixels.
@Test func losslessRotationMatchesPixelRotation() throws {
    // Four solid quadrants so every corner has a distinct color.
    let ctx = ImageWriter.makeContext(width: 64, height: 32)!
    let colors: [CGColor] = [.init(red: 1, green: 0, blue: 0, alpha: 1), .init(red: 0, green: 1, blue: 0, alpha: 1),
                             .init(red: 0, green: 0, blue: 1, alpha: 1), .init(red: 1, green: 1, blue: 0, alpha: 1)]
    for (i, c) in colors.enumerated() {
        ctx.setFillColor(c)
        ctx.fill(CGRect(x: (i % 2) * 32, y: (i / 2) * 16, width: 32, height: 16))
    }
    let base = ctx.makeImage()!

    func corners(_ img: CGImage) -> [String] {
        let rep = NSBitmapImageRep(cgImage: img)
        return [(2, 2), (img.width - 3, 2), (2, img.height - 3), (img.width - 3, img.height - 3)].map { x, y in
            let c = rep.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
            return "\(Int(c.redComponent.rounded()))\(Int(c.greenComponent.rounded()))\(Int(c.blueComponent.rounded()))"
        }
    }

    for start in 1...8 {
        _ = outputDir
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        let url = outputDir.appendingPathComponent("orient\(start)-\(UUID().uuidString.prefix(4)).jpg")
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, base, [kCGImagePropertyOrientation: start, kCGImageDestinationLossyCompressionQuality: 1] as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        let displayed = ImageLoader.cgImage(at: url)!

        for turns in 0..<4 { for flipH in [false, true] { for flipV in [false, true] {
            let t = Processing.Transform(quarterTurns: turns, flipH: flipH, flipV: flipV)
            let ci = t.apply(CIImage(cgImage: displayed))
            let expected = CIContext().createCGImage(ci, from: ci.extent)!
            let out = try Processing.rotate(url, transform: t)
            let got = ImageLoader.cgImage(at: out)!
            #expect(got.width == expected.width && corners(got) == corners(expected), "start \(start) turns \(turns) h \(flipH) v \(flipV)")
        } } }
    }
}

@Test func detectsPersonalDataInText() throws {
    let w = 900, h = 220
    let ctx = ImageWriter.makeContext(width: w, height: h)!
    ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 34), .foregroundColor: NSColor.black]
    ("Escríbeme a juan.perez@example.com" as NSString).draw(at: CGPoint(x: 20, y: 140), withAttributes: attrs)
    ("Hola, nos vemos mañana en la oficina" as NSString).draw(at: CGPoint(x: 20, y: 80), withAttributes: attrs)
    ("Teléfono +34 612 345 678" as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: attrs)
    NSGraphicsContext.restoreGraphicsState()
    let image = ctx.makeImage()!

    let personal = Redactor.detect(.personal, in: image)
    let all = Redactor.detect(.text, in: image)
    #expect(all.count == 3)
    #expect(personal.count == 2)
    // Personal hits are only part of their line, never the plain sentence in the middle (y ≈ 100–140 from top).
    #expect(personal.allSatisfy { $0.rect.maxY < 95 || $0.rect.minY > 150 })
}

@Test func colorFormatsAdvanced() {
    let red = RGBColor(r: 255, g: 0, b: 0)
    #expect(red.oklch == "oklch(62.8% 0.258 29.2)")
    #expect(RGBColor(r: 255, g: 255, b: 255).oklch == "oklch(100.0% 0.000 0)")
    #expect(abs(RGBColor(r: 0, g: 0, b: 0).contrast(with: RGBColor(r: 255, g: 255, b: 255)) - 21) < 0.01)
    #expect(red.tailwind == "bg-[#FF0000]")
}

@Test func globalHotKeysRegister() {
    for combo in HotKeyCombo.allCases {
        #expect(HotKey.shared.register(combo), "\(combo.label)")
    }
    HotKey.shared.register(.off)
}
