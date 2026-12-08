import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Pure, thread-safe image operations used by the batch tools.
enum Processing {
    private static func open(_ url: URL) throws -> (CGImageSource, CGImage) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = ImageLoader.cgImage(from: source) else { throw ImageError.unreadable }
        return (source, image)
    }

    private static func baseName(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent }

    private static func sameFormat(_ url: URL) -> ImageFormat { ImageFormat(url: url) ?? .png }

    // MARK: Convert & compress

    static func convert(_ url: URL, to format: ImageFormat, quality: Double, keepMetadata: Bool = true) throws -> URL {
        let (source, image) = try open(url)
        let out = try Output.uniqueURL(name: baseName(url), ext: format.fileExtension)
        let props = keepMetadata ? ImageLoader.properties(from: source) : [:]
        try ImageWriter.write(image, to: out, format: format, quality: quality, properties: props)
        return out
    }

    static func compress(_ url: URL, to format: ImageFormat?, quality: Double, stripMetadata: Bool) throws -> BatchResult {
        let target = format ?? sameFormat(url)
        let out = try convert(url, to: target, quality: quality, keepMetadata: !stripMetadata)
        if target == sameFormat(url), Output.fileSize(out) >= Output.fileSize(url) {
            try? FileManager.default.removeItem(at: out)
            return .skipped(String(localized: "Already optimized"))
        }
        return .saved(out)
    }

    // MARK: Resize

    enum ResizeMode: String, CaseIterable, Identifiable {
        case percent, longest, exact
        var id: String { rawValue }
        var label: String {
            switch self {
            case .percent: String(localized: "Percentage")
            case .longest: String(localized: "Longest Side")
            case .exact: String(localized: "Exact")
            }
        }
    }

    struct ResizeSpec: Sendable {
        var mode: ResizeMode = .percent
        var percent: Double = 50
        var longest: Int = 1920
        var width: Int = 1280
        var height: Int = 720
        var keepAspect = true
        var allowUpscale = false

        func target(for size: CGSize) -> CGSize {
            var w: CGFloat, h: CGFloat
            switch mode {
            case .percent:
                w = size.width * percent / 100; h = size.height * percent / 100
            case .longest:
                let s = CGFloat(longest) / max(size.width, size.height)
                w = size.width * s; h = size.height * s
            case .exact:
                if keepAspect {
                    let s = min(CGFloat(width) / size.width, CGFloat(height) / size.height)
                    w = size.width * s; h = size.height * s
                } else {
                    w = CGFloat(width); h = CGFloat(height)
                }
            }
            if !allowUpscale, w > size.width || h > size.height { return size }
            return CGSize(width: max(1, w.rounded()), height: max(1, h.rounded()))
        }
    }

    static func resize(_ url: URL, spec: ResizeSpec) throws -> URL {
        let (source, image) = try open(url)
        let target = spec.target(for: image.size)
        guard let ctx = ImageWriter.makeContext(width: Int(target.width), height: Int(target.height), like: image) else {
            throw ImageError.unwritable
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(origin: .zero, size: target))
        guard let resized = ctx.makeImage() else { throw ImageError.unwritable }
        let format = sameFormat(url)
        let out = try Output.uniqueURL(name: "\(baseName(url)) \(Int(target.width))×\(Int(target.height))", ext: format.fileExtension)
        try ImageWriter.write(resized, to: out, format: format, quality: 0.92, properties: ImageLoader.properties(from: source))
        return out
    }

    // MARK: Rotate

    struct Transform: Sendable, Equatable {
        var quarterTurns = 0 // clockwise
        var flipH = false
        var flipV = false

        var isIdentity: Bool { quarterTurns % 4 == 0 && !flipH && !flipV }

        func apply(_ image: CIImage) -> CIImage {
            var out = image
            if flipH { out = out.oriented(.upMirrored) }
            if flipV { out = out.oriented(.downMirrored) }
            switch ((quarterTurns % 4) + 4) % 4 {
            case 1: out = out.oriented(.right)
            case 2: out = out.oriented(.down)
            case 3: out = out.oriented(.left)
            default: break
            }
            return out.transformed(by: CGAffineTransform(translationX: -out.extent.minX, y: -out.extent.minY))
        }
    }

    /// EXIF orientation n as the 2×2 matrix (row-major, y-down) that turns stored pixels into displayed pixels.
    private static let orientationMatrices: [Int: [Int]] = [
        1: [1, 0, 0, 1], 2: [-1, 0, 0, 1], 3: [-1, 0, 0, -1], 4: [1, 0, 0, -1],
        5: [0, 1, 1, 0], 6: [0, -1, 1, 0], 7: [0, -1, -1, 0], 8: [0, 1, -1, 0],
    ]

    private static func multiply(_ a: [Int], _ b: [Int]) -> [Int] {
        [a[0] * b[0] + a[1] * b[2], a[0] * b[1] + a[1] * b[3], a[2] * b[0] + a[3] * b[2], a[2] * b[1] + a[3] * b[3]]
    }

    /// The EXIF orientation that displays the image as if `transform` had been applied to it.
    static func orientation(applying transform: Transform, to current: Int) -> Int {
        let m = orientationMatrices
        var u = m[1]!
        if transform.flipH { u = multiply(m[2]!, u) }
        if transform.flipV { u = multiply(m[4]!, u) }
        for _ in 0..<(((transform.quarterTurns % 4) + 4) % 4) { u = multiply(m[6]!, u) }
        let result = multiply(u, m[current] ?? m[1]!)
        return m.first { $0.value == result }?.key ?? 1
    }

    static func rotate(_ url: URL, transform: Transform) throws -> URL {
        // JPEG and HEIC: rewrite only the orientation tag — pixels stay untouched (lossless).
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(source),
           [UTType.jpeg.identifier, UTType.heic.identifier].contains(type as String) {
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let current = props?[kCGImagePropertyOrientation] as? Int ?? 1
            let metadata = CGImageMetadataCreateMutable()
            CGImageMetadataSetValueMatchingImageProperty(metadata, kCGImagePropertyTIFFDictionary, kCGImagePropertyTIFFOrientation,
                                                         orientation(applying: transform, to: current) as CFNumber)
            let out = try Output.uniqueURL(name: baseName(url), ext: url.pathExtension.lowercased())
            if let dest = CGImageDestinationCreateWithURL(out as CFURL, type, 1, nil),
               CGImageDestinationCopyImageSource(dest, source, [kCGImageDestinationMetadata: metadata,
                                                                kCGImageDestinationMergeMetadata: true] as CFDictionary, nil) {
                return out
            }
            try? FileManager.default.removeItem(at: out)
        }

        let (source, image) = try open(url)
        let ci = transform.apply(CIImage(cgImage: image))
        guard let result = sharedCIContext.createCGImage(ci, from: ci.extent, format: .RGBA8,
                                                         colorSpace: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)) else {
            throw ImageError.unwritable
        }
        let format = sameFormat(url)
        let out = try Output.uniqueURL(name: baseName(url), ext: format.fileExtension)
        try ImageWriter.write(result, to: out, format: format, quality: 0.95, properties: ImageLoader.properties(from: source))
        return out
    }

    // MARK: Metadata

    struct MetadataSummary {
        var hasLocation = false
        var camera: String?
        var date: String?

        var description: String {
            var parts: [String] = []
            if hasLocation { parts.append(String(localized: "Location")) }
            if let camera { parts.append(camera) }
            if let date { parts.append(date) }
            return parts.isEmpty ? String(localized: "No personal data") : parts.joined(separator: " · ")
        }
    }

    static func metadataSummary(_ url: URL) -> MetadataSummary {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return .init() }
        let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any]
        var summary = MetadataSummary()
        summary.hasLocation = props[kCGImagePropertyGPSDictionary] != nil
        summary.camera = (tiff?[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespaces)
        summary.date = (exif?[kCGImagePropertyExifDateTimeOriginal] as? String).map { String($0.prefix(10)).replacingOccurrences(of: ":", with: "-") }
        return summary
    }

    /// Lossless where ImageIO supports it (JPEG, PNG, TIFF, HEIC); falls back to re-encoding.
    static func stripMetadata(_ url: URL, locationOnly: Bool) throws -> URL {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source) else { throw ImageError.unreadable }
        let ext = url.pathExtension.isEmpty ? "jpg" : url.pathExtension.lowercased()
        let out = try Output.uniqueURL(name: baseName(url), ext: ext)
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = props?[kCGImagePropertyOrientation] as? Int ?? 1

        // Replace the metadata wholesale. The orientation tag must survive, or rotated photos display sideways.
        let metadata: CGMutableImageMetadata
        if locationOnly, let original = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
           let copy = CGImageMetadataCreateMutableCopy(original) {
            metadata = copy
            CGImageMetadataEnumerateTagsUsingBlock(original, nil, nil) { path, tag in
                let name = CGImageMetadataTagCopyName(tag) as String? ?? ""
                let namespace = CGImageMetadataTagCopyNamespace(tag) as String? ?? ""
                if name.hasPrefix("GPS") || namespace.localizedCaseInsensitiveContains("gps") {
                    CGImageMetadataRemoveTagWithPath(copy, nil, path)
                }
                return true
            }
        } else {
            metadata = CGImageMetadataCreateMutable()
            CGImageMetadataSetValueMatchingImageProperty(metadata, kCGImagePropertyTIFFDictionary,
                                                         kCGImagePropertyTIFFOrientation, orientation as CFNumber)
        }

        if let dest = CGImageDestinationCreateWithURL(out as CFURL, type, 1, nil) {
            let options: [CFString: Any] = [
                kCGImageDestinationMetadata: metadata,
                kCGImageDestinationMergeMetadata: false,
                kCGImageMetadataShouldExcludeXMP: true,
            ]
            if CGImageDestinationCopyImageSource(dest, source, options as CFDictionary, nil) {
                return out
            }
        }

        // Fallback: re-encode pixels only.
        guard let image = ImageLoader.cgImage(from: source) else { throw ImageError.unreadable }
        let format = sameFormat(url)
        var keep: [CFString: Any] = [:]
        if locationOnly {
            keep = ImageLoader.properties(from: source)
            keep.removeValue(forKey: kCGImagePropertyGPSDictionary)
        }
        try? FileManager.default.removeItem(at: out)
        let fallback = try Output.uniqueURL(name: baseName(url), ext: format.fileExtension)
        try ImageWriter.write(image, to: fallback, format: format, quality: 0.95, properties: keep)
        return fallback
    }
}
