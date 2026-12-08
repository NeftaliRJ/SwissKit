import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

let sharedCIContext = CIContext(options: [.cacheIntermediates: false])

enum ImageFormat: String, CaseIterable, Identifiable, Sendable {
    case jpeg, png, heic, avif, tiff

    var id: String { rawValue }

    var label: String {
        switch self {
        case .jpeg: "JPEG"
        case .png: "PNG"
        case .heic: "HEIC"
        case .avif: "AVIF"
        case .tiff: "TIFF"
        }
    }

    var utType: UTType {
        switch self {
        case .jpeg: .jpeg
        case .png: .png
        case .heic: .heic
        case .avif: UTType("public.avif") ?? .heic
        case .tiff: .tiff
        }
    }

    var fileExtension: String { utType.preferredFilenameExtension ?? rawValue }

    var isLossy: Bool { self == .jpeg || self == .heic || self == .avif }

    var supportsAlpha: Bool { self != .jpeg }

    private static let writable = Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])

    static var available: [ImageFormat] { allCases.filter { writable.contains($0.utType.identifier) } }

    init?(url: URL) {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return nil }
        guard let match = ImageFormat.available.first(where: { type.conforms(to: $0.utType) }) else { return nil }
        self = match
    }
}

enum ImageError: LocalizedError {
    case unreadable, unwritable, noSubject

    var errorDescription: String? {
        switch self {
        case .unreadable: String(localized: "Couldn’t read the image (unsupported format or larger than 250 megapixels)")
        case .unwritable: String(localized: "Couldn’t save the image")
        case .noSubject: String(localized: "No subject found")
        }
    }
}

enum ImageLoader {
    static func isImage(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) && type != .pdf
    }

    /// Expands folders and keeps only image files.
    static func imageURLs(from urls: [URL]) -> [URL] { files(from: urls, matching: isImage) }

    /// Expands folders (skipping hidden files and packages) and keeps the files that match.
    static func files(from urls: [URL], matching accepts: (URL) -> Bool) -> [URL] {
        urls.flatMap { url -> [URL] in
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return [] }
            if isDir.boolValue {
                let items = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil,
                                                           options: [.skipsHiddenFiles, .skipsPackageDescendants])
                return (items?.allObjects as? [URL] ?? []).filter(accepts).sorted { $0.path < $1.path }
            }
            return accepts(url) ? [url] : []
        }
    }

    static func pixelSize(_ source: CGImageSource) -> CGSize {
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let w = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let h = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        return CGSize(width: w, height: h)
    }

    /// Refuse absurd dimensions (decompression bombs) before allocating: 250 MP ≈ 1 GB of RGBA.
    static let maxPixels: CGFloat = 250_000_000

    /// Full-resolution image with EXIF orientation already applied.
    static func cgImage(from source: CGImageSource) -> CGImage? {
        let size = pixelSize(source)
        guard size.width * size.height <= maxPixels else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(size.width, size.height, 1),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func cgImage(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return cgImage(from: source)
    }

    static func thumbnail(at url: URL, maxPixel: CGFloat) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Source metadata, normalized for an image whose orientation has already been applied.
    static func properties(from source: CGImageSource) -> [CFString: Any] {
        var props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        props[kCGImagePropertyOrientation] = 1
        if var tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            props[kCGImagePropertyTIFFDictionary] = tiff
        }
        for key in [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight, kCGImagePropertyDepth, kCGImagePropertyColorModel] {
            props.removeValue(forKey: key)
        }
        return props
    }
}

enum ImageWriter {
    static func write(_ image: CGImage, to url: URL, format: ImageFormat, quality: Double = 0.9, properties: [CFString: Any] = [:]) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, format.utType.identifier as CFString, 1, nil) else {
            throw ImageError.unwritable
        }
        var options = properties
        if format.isLossy { options[kCGImageDestinationLossyCompressionQuality] = quality }
        let output = format.supportsAlpha ? image : flattened(image)
        CGImageDestinationAddImage(dest, output, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ImageError.unwritable }
    }

    static func pngData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// Composites onto white so formats without alpha don't turn transparency black.
    static func flattened(_ image: CGImage) -> CGImage {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return image
        default: break
        }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let ctx = makeContext(width: image.width, height: image.height, like: image) else { return image }
        ctx.setFillColor(.white)
        ctx.fill(rect)
        ctx.draw(image, in: rect)
        return ctx.makeImage() ?? image
    }

    static func makeContext(width: Int, height: Int, like image: CGImage? = nil) -> CGContext? {
        var space = CGColorSpace(name: CGColorSpace.sRGB)!
        if let s = image?.colorSpace, s.model == .rgb { space = s }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                         space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    static func copyToPasteboard(_ image: CGImage) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let png = pngData(image) { pb.setData(png, forType: .png) }
        if let tiff = NSImage(cgImage: image, size: .zero).tiffRepresentation { pb.setData(tiff, forType: .tiff) }
    }
}

extension CGImage {
    var size: CGSize { CGSize(width: width, height: height) }
}
