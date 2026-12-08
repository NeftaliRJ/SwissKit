import CoreGraphics
import Foundation
import ImageIO
import os

enum OptimizeFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case auto, avif, heic, jpeg, png
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: "Auto"
        case .avif: "AVIF"
        case .heic: "HEIC"
        case .jpeg: "JPEG"
        case .png: "PNG"
        }
    }
    var imageFormat: ImageFormat? {
        switch self {
        case .auto: nil
        case .avif: .avif
        case .heic: .heic
        case .jpeg: .jpeg
        case .png: .png
        }
    }
}

enum OptimizeGoal: String, CaseIterable, Identifiable, Codable, Sendable {
    case quality, maxSize
    var id: String { rawValue }
}

struct OptimizeSettings: Equatable, Codable, Sendable {
    var format = OptimizeFormat.auto
    var goal = OptimizeGoal.quality
    /// 0…1. For a specific lossy format it is the encoder quality; for Auto it sets the target visual quality.
    var quality = 0.75
    var maxKB = 300
    /// Longest side in pixels; 0 keeps the original size.
    var maxSide = 0
    var reduceColors = true
    var colors = 256
    var dither = true
    var keepMetadata = false

    /// Visual-quality target used by Auto (SSIM on luma).
    var targetSSIM: Double { min(0.995, 0.88 + 0.12 * quality) }

    static let storageKey = "optimize.settings"

    static func load() -> OptimizeSettings {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let s = try? JSONDecoder().decode(OptimizeSettings.self, from: data) else { return .init() }
        return s
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.storageKey) }
    }
}

struct OptimizeResult: Sendable {
    let data: Data
    let format: ImageFormat
    let pixelSize: CGSize
    /// Encoder quality used for lossy formats.
    let quality: Double?
    /// Palette size for PNG, nil for truecolor.
    let colors: Int?
    /// Set in max-size mode when even the lowest setting is larger than the target.
    let overTarget: Bool
    /// Pixel-identical to the input (exact palette or truecolor PNG).
    var isLossless = false

    var size: Int { data.count }
}

/// Cooperative cancellation for work running off the calling task.
final class CancelFlag: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: false)
    var isCancelled: Bool { lock.withLock { $0 } }
    func cancel() { lock.withLock { $0 = true } }
}

/// Squoosh-style optimization built on the system encoders plus our own PNG quantizer.
enum Optimizer {
    static func run(_ input: CGImage, settings s: OptimizeSettings, properties: [CFString: Any] = [:],
                    cancel: CancelFlag = CancelFlag()) throws -> OptimizeResult {
        guard let image = Pixels.resized(input, maxSide: s.maxSide) else { throw ImageError.unwritable }
        let props = s.keepMetadata ? properties : [:]

        if let format = s.format.imageFormat {
            return try encode(image, as: format, settings: s, properties: props, cancel: cancel)
        }

        // Auto: try each candidate and keep the smallest that meets the goal.
        let alpha = Pixels.hasAlpha(image)
        var candidates: [ImageFormat] = [.avif, .heic]
        if !alpha { candidates.append(.jpeg) }
        if alpha || isGraphic(image) { candidates.append(.png) }

        var results: [OptimizeResult] = []
        for format in candidates {
            if cancel.isCancelled { throw CancellationError() }
            results.append(try encode(image, as: format, settings: s, properties: props, cancel: cancel, auto: true))
        }
        let fitting = results.filter { !$0.overTarget }
        guard let best = (fitting.isEmpty ? results : fitting).min(by: { $0.size < $1.size }) else { throw ImageError.unwritable }
        // Text and UI edges suffer under lossy codecs: keep a lossless PNG unless lossy is far smaller.
        if s.goal == .quality, let png = results.first(where: { $0.format == .png && $0.isLossless }),
           best.format != .png, Double(best.size) > Double(png.size) * 0.5 {
            return png
        }
        return best
    }

    // MARK: Per format

    private static func encode(_ image: CGImage, as format: ImageFormat, settings s: OptimizeSettings,
                               properties: [CFString: Any], cancel: CancelFlag, auto: Bool = false) throws -> OptimizeResult {
        if format == .png {
            let png = try encodePNG(image, settings: s, cancel: cancel)
            // In Auto, a palette that visibly degrades the image must not win just by being small.
            if auto, s.goal == .quality, png.colors != nil, visualQuality(of: png.data, against: image) < s.targetSSIM,
               let lossless = PNGEncoder.encodeLossless(image) {
                return OptimizeResult(data: lossless, format: .png, pixelSize: png.pixelSize, quality: nil, colors: nil, overTarget: false, isLossless: true)
            }
            return png
        }

        let encodeAt: (Double) throws -> Data = { q in try data(image, format: format, quality: q, properties: properties) }

        switch s.goal {
        case .quality where !auto:
            return result(try encodeAt(s.quality), format, image, quality: s.quality)

        case .quality:
            // Find the lowest quality that reaches the visual target, measured on a small proxy.
            let q = try qualityFor(ssim: s.targetSSIM, image: image, format: format, cancel: cancel)
            return result(try encodeAt(q), format, image, quality: q)

        case .maxSize:
            let target = s.maxKB * 1024
            var lo = 0.02, hi = 1.0
            var best: (Data, Double)?
            var smallest: (Data, Double)?
            for _ in 0..<7 {
                if cancel.isCancelled { throw CancellationError() }
                let q = (lo + hi) / 2
                let d = try encodeAt(q)
                if smallest == nil || d.count < smallest!.0.count { smallest = (d, q) }
                if d.count <= target { best = (d, q); lo = q } else { hi = q }
            }
            if best == nil {
                let d = try encodeAt(0.02)
                if d.count <= target { best = (d, 0.02) } else { smallest = (d, 0.02) }
            }
            if let (d, q) = best { return result(d, format, image, quality: q) }
            let (d, q) = smallest!
            return result(d, format, image, quality: q, over: true)
        }
    }

    private static func encodePNG(_ image: CGImage, settings s: OptimizeSettings, cancel: CancelFlag) throws -> OptimizeResult {
        let size = CGSize(width: image.width, height: image.height)
        guard s.reduceColors || s.goal == .maxSize else {
            guard let d = PNGEncoder.encodeLossless(image) else { throw ImageError.unwritable }
            return OptimizeResult(data: d, format: .png, pixelSize: size, quality: nil, colors: nil, overTarget: false, isLossless: true)
        }
        guard let px = Pixels.rgba(image) else { throw ImageError.unreadable }
        let quantize: (Int) -> QuantizedImage = { n in
            Quantizer.quantize(rgba: px, width: image.width, height: image.height, maxColors: n, dither: s.dither)
        }
        if s.goal == .quality {
            let q = quantize(s.colors)
            return OptimizeResult(data: PNGEncoder.encode(q), format: .png, pixelSize: size, quality: nil,
                                  colors: q.palette.count, overTarget: false, isLossless: q.isExact)
        }
        // Max size: fewer colors until it fits.
        let target = s.maxKB * 1024
        var last: OptimizeResult?
        for n in [256, 128, 64, 32, 16, 8, 4, 2] {
            if cancel.isCancelled { throw CancellationError() }
            let q = quantize(n)
            let d = PNGEncoder.encode(q)
            last = OptimizeResult(data: d, format: .png, pixelSize: size, quality: nil, colors: q.palette.count, overTarget: d.count > target)
            if d.count <= target { return last! }
        }
        return last!
    }

    /// Binary search on a ≤ 640 px proxy: the lowest encoder quality whose SSIM reaches `ssim`.
    private static func qualityFor(ssim target: Double, image: CGImage, format: ImageFormat, cancel: CancelFlag) throws -> Double {
        guard let proxy = Pixels.resized(image, maxSide: 640),
              let reference = Pixels.luma(proxy) else { return 0.8 }
        var lo = 0.05, hi = 1.0
        for _ in 0..<7 {
            if cancel.isCancelled { throw CancellationError() }
            let q = (lo + hi) / 2
            let encoded = try data(proxy, format: format, quality: q)
            guard let source = CGImageSourceCreateWithData(encoded as CFData, nil),
                  let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  let l = Pixels.luma(decoded) else { break }
            if Pixels.ssim(reference.values, l.values, width: l.width, height: l.height) >= target { hi = q } else { lo = q }
        }
        return hi
    }

    static func visualQuality(of encoded: Data, against image: CGImage, maxSide: Int = 640) -> Double {
        guard let source = CGImageSourceCreateWithData(encoded as CFData, nil),
              let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let a = Pixels.luma(image, maxSide: maxSide), let b = Pixels.luma(decoded, maxSide: maxSide),
              a.values.count == b.values.count else { return 0 }
        return Pixels.ssim(a.values, b.values, width: a.width, height: a.height)
    }

    /// Screenshots, icons and diagrams: few distinct colors, so a palette PNG can win.
    private static func isGraphic(_ image: CGImage) -> Bool {
        guard let small = Pixels.resized(image, maxSide: 256), let px = Pixels.rgba(small) else { return false }
        var seen = Set<UInt32>()
        for i in stride(from: 0, to: px.count, by: 4) {
            seen.insert(UInt32(px[i]) << 16 | UInt32(px[i + 1]) << 8 | UInt32(px[i + 2]))
            if seen.count > 2048 { return false }
        }
        return true
    }

    // MARK: Helpers

    static func data(_ image: CGImage, format: ImageFormat, quality: Double, properties: [CFString: Any] = [:]) throws -> Data {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, format.utType.identifier as CFString, 1, nil) else {
            throw ImageError.unwritable
        }
        var options = properties
        if format.isLossy { options[kCGImageDestinationLossyCompressionQuality] = quality }
        if format == .jpeg { options[kCGImagePropertyJFIFDictionary] = [kCGImagePropertyJFIFIsProgressive: true] }
        CGImageDestinationAddImage(dest, format.supportsAlpha ? image : ImageWriter.flattened(image), options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ImageError.unwritable }
        return out as Data
    }

    private static func result(_ d: Data, _ f: ImageFormat, _ image: CGImage, quality: Double?, over: Bool = false) -> OptimizeResult {
        OptimizeResult(data: d, format: f, pixelSize: CGSize(width: image.width, height: image.height),
                       quality: quality, colors: nil, overTarget: over)
    }
}
