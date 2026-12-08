import CoreGraphics
import CZlib
import Foundation

/// Minimal PNG writer for what ImageIO can't do: palettes with transparency (tRNS),
/// sub-byte bit depths, and an "optimized" lossless mode that tries every row filter.
enum PNGEncoder {
    /// Indexed PNG at the smallest bit depth that fits the palette.
    static func encode(_ q: QuantizedImage) -> Data {
        let n = q.palette.count
        let depth = n <= 2 ? 1 : n <= 4 ? 2 : n <= 16 ? 4 : 8
        let perByte = 8 / depth
        let rowBytes = (q.width + perByte - 1) / perByte

        var raw = Data(capacity: (rowBytes + 1) * q.height)
        var row = [UInt8](repeating: 0, count: rowBytes)
        q.indices.withUnsafeBufferPointer { idx in
            for y in 0..<q.height {
                for i in row.indices { row[i] = 0 }
                let base = y * q.width
                for x in 0..<q.width {
                    let v = idx[base + x]
                    if depth == 8 { row[x] = v } else {
                        let shift = 8 - depth * (x % perByte + 1)
                        row[x / perByte] |= v << shift
                    }
                }
                raw.append(0) // filter: none (best for palettes)
                raw.append(contentsOf: row)
            }
        }

        var png = signature
        png.append(chunk("IHDR", ihdr(q.width, q.height, depth: UInt8(depth), colorType: 3)))
        png.append(chunk("sRGB", Data([0])))
        png.append(chunk("PLTE", Data(q.palette.flatMap { [$0.x, $0.y, $0.z] })))
        if let lastAlpha = q.palette.lastIndex(where: { $0.w < 255 }) {
            png.append(chunk("tRNS", Data(q.palette[...lastAlpha].map(\.w))))
        }
        png.append(chunk("IDAT", deflate(raw)))
        png.append(chunk("IEND", Data()))
        return png
    }

    /// Lossless truecolor PNG: drops alpha when opaque, picks the best filter per row,
    /// compresses at zlib level 9. Uses an exact palette when the image has ≤ 256 colors.
    static func encodeLossless(_ image: CGImage) -> Data? {
        guard let px = Pixels.rgba(image) else { return nil }
        let w = image.width, h = image.height
        let q = Quantizer.quantize(rgba: px, width: w, height: h, maxColors: 256, dither: false)
        let palette = q.isExact ? encode(q) : nil

        let opaque = stride(from: 3, to: px.count, by: 4).allSatisfy { px[$0] == 255 }
        let bpp = opaque ? 3 : 4
        let rowBytes = w * bpp
        var raw = Data(capacity: (rowBytes + 1) * h)
        var prev = [UInt8](repeating: 0, count: rowBytes)
        var cur = [UInt8](repeating: 0, count: rowBytes)
        var candidate = [UInt8](repeating: 0, count: rowBytes)
        var best = [UInt8](repeating: 0, count: rowBytes)

        for y in 0..<h {
            for x in 0..<w {
                let o = (y * w + x) * 4
                for c in 0..<bpp { cur[x * bpp + c] = px[o + c] }
            }
            // Heuristic from libpng: choose the filter with the smallest sum of absolute values.
            var bestFilter: UInt8 = 0, bestScore = Int.max
            for f in UInt8(0)...4 {
                filter(f, cur, prev, bpp, into: &candidate)
                var score = 0
                for v in candidate { score += v < 128 ? Int(v) : 256 - Int(v) }
                if score < bestScore { bestScore = score; bestFilter = f; swap(&best, &candidate) }
            }
            raw.append(bestFilter)
            raw.append(contentsOf: best)
            swap(&prev, &cur)
        }

        var png = signature
        png.append(chunk("IHDR", ihdr(w, h, depth: 8, colorType: opaque ? 2 : 6)))
        png.append(chunk("sRGB", Data([0])))
        png.append(chunk("IDAT", deflate(raw)))
        png.append(chunk("IEND", Data()))
        if let palette, palette.count < png.count { return palette }
        return png
    }

    // MARK: Internals

    private static let signature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

    private static func ihdr(_ w: Int, _ h: Int, depth: UInt8, colorType: UInt8) -> Data {
        var d = Data()
        d.append(be32(UInt32(w)))
        d.append(be32(UInt32(h)))
        d.append(contentsOf: [depth, colorType, 0, 0, 0])
        return d
    }

    private static func chunk(_ type: String, _ body: Data) -> Data {
        var d = Data()
        d.append(be32(UInt32(body.count)))
        var crcInput = Data(type.utf8)
        crcInput.append(body)
        d.append(crcInput)
        let crc = crcInput.withUnsafeBytes { ptr in
            crc32(0, ptr.bindMemory(to: Bytef.self).baseAddress, uInt(crcInput.count))
        }
        d.append(be32(UInt32(crc)))
        return d
    }

    private static func be32(_ v: UInt32) -> Data {
        Data([UInt8(v >> 24 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF)])
    }

    private static func deflate(_ input: Data) -> Data {
        var bound = compressBound(uLong(input.count))
        var out = Data(count: Int(bound))
        let status = out.withUnsafeMutableBytes { dst in
            input.withUnsafeBytes { src in
                compress2(dst.bindMemory(to: Bytef.self).baseAddress, &bound,
                          src.bindMemory(to: Bytef.self).baseAddress, uLong(input.count), 9)
            }
        }
        precondition(status == Z_OK, "zlib compress2 failed: \(status)")
        out.count = Int(bound)
        return out
    }

    @inline(__always)
    private static func paeth(_ a: UInt8, _ b: UInt8, _ c: UInt8) -> UInt8 {
        let p = Int(a) + Int(b) - Int(c)
        let pa = abs(p - Int(a)), pb = abs(p - Int(b)), pc = abs(p - Int(c))
        return pa <= pb && pa <= pc ? a : pb <= pc ? b : c
    }

    private static func filter(_ type: UInt8, _ cur: [UInt8], _ prev: [UInt8], _ bpp: Int, into out: inout [UInt8]) {
        for i in cur.indices {
            let a = i >= bpp ? cur[i - bpp] : 0
            let b = prev[i]
            let c = i >= bpp ? prev[i - bpp] : 0
            switch type {
            case 1: out[i] = cur[i] &- a
            case 2: out[i] = cur[i] &- b
            case 3: out[i] = cur[i] &- UInt8((Int(a) + Int(b)) / 2)
            case 4: out[i] = cur[i] &- paeth(a, b, c)
            default: out[i] = cur[i]
            }
        }
    }
}
