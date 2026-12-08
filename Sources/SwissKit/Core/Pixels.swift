import Accelerate
import CoreGraphics

/// Low-level pixel helpers shared by the optimizer, quantizer and color tools.
enum Pixels {
    /// Straight (non-premultiplied) sRGB RGBA8 pixels.
    static func rgba(_ image: CGImage) -> [UInt8]? {
        let w = image.width, h = image.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let ok = buffer.withUnsafeMutableBytes { ptr -> Bool in
            guard let ctx = CGContext(data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        // Un-premultiply so palette colors are true colors.
        buffer.withUnsafeMutableBufferPointer { p in
            for i in stride(from: 0, to: p.count, by: 4) {
                let a = Int(p[i + 3])
                if a == 0 { p[i] = 0; p[i + 1] = 0; p[i + 2] = 0 }
                else if a < 255 {
                    p[i] = UInt8(min(255, Int(p[i]) * 255 / a))
                    p[i + 1] = UInt8(min(255, Int(p[i + 1]) * 255 / a))
                    p[i + 2] = UInt8(min(255, Int(p[i + 2]) * 255 / a))
                }
            }
        }
        return buffer
    }

    static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: break
        }
        // Many opaque images still carry an alpha channel; check the pixels on a small copy.
        guard let small = resized(image, maxSide: 256), let px = rgba(small) else { return true }
        return stride(from: 3, to: px.count, by: 4).contains { px[$0] < 255 }
    }

    /// High-quality (Lanczos) downscale with vImage. Returns the input when no scaling is needed.
    static func resized(_ image: CGImage, maxSide: Int) -> CGImage? {
        let longest = max(image.width, image.height)
        guard maxSide > 0, longest > maxSide else { return image }
        let s = Double(maxSide) / Double(longest)
        return resized(image, width: max(1, Int((Double(image.width) * s).rounded())),
                       height: max(1, Int((Double(image.height) * s).rounded())))
    }

    static func resized(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        var space = CGColorSpace(name: CGColorSpace.sRGB)!
        if let s = image.colorSpace, s.model == .rgb { space = s }
        guard let format = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: space,
                                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)),
              var src = try? vImage_Buffer(cgImage: image, format: format),
              var dst = try? vImage_Buffer(width: width, height: height, bitsPerPixel: 32) else { return nil }
        defer { src.free(); dst.free() }
        guard vImageScale_ARGB8888(&src, &dst, nil, vImage_Flags(kvImageHighQualityResampling)) == kvImageNoError else { return nil }
        return try? dst.createCGImage(format: format)
    }

    // MARK: SSIM

    /// Luma plane, at most `maxSide` px on the longest side.
    static func luma(_ image: CGImage, maxSide: Int = 0) -> (values: [Float], width: Int, height: Int)? {
        let source = maxSide > 0 ? (resized(image, maxSide: maxSide) ?? image) : image
        let w = source.width, h = source.height
        var gray = [UInt8](repeating: 0, count: w * h)
        let ok = gray.withUnsafeMutableBytes { ptr -> Bool in
            guard let ctx = CGContext(data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2) ?? CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        return (gray.map(Float.init), w, h)
    }

    /// Mean SSIM over 8×8 windows with stride 4. 1.0 means identical.
    static func ssim(_ a: [Float], _ b: [Float], width w: Int, height h: Int) -> Double {
        guard a.count == b.count, w >= 8, h >= 8 else { return 0 }
        let c1: Float = 6.5025, c2: Float = 58.5225
        var total = 0.0, count = 0
        a.withUnsafeBufferPointer { a in
            b.withUnsafeBufferPointer { b in
                for by in stride(from: 0, through: h - 8, by: 4) {
                    for bx in stride(from: 0, through: w - 8, by: 4) {
                        var sa: Float = 0, sb: Float = 0, saa: Float = 0, sbb: Float = 0, sab: Float = 0
                        for y in 0..<8 {
                            let row = (by + y) * w + bx
                            for x in 0..<8 {
                                let va = a[row + x], vb = b[row + x]
                                sa += va; sb += vb; saa += va * va; sbb += vb * vb; sab += va * vb
                            }
                        }
                        let ma = sa / 64, mb = sb / 64
                        let va = (saa - 64 * ma * ma) / 63, vb = (sbb - 64 * mb * mb) / 63
                        let cov = (sab - 64 * ma * mb) / 63
                        total += Double(((2 * ma * mb + c1) * (2 * cov + c2)) / ((ma * ma + mb * mb + c1) * (va + vb + c2)))
                        count += 1
                    }
                }
            }
        }
        return count > 0 ? total / Double(count) : 0
    }
}
