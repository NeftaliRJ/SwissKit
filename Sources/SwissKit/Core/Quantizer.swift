import CoreGraphics
import simd

struct QuantizedImage {
    let width: Int
    let height: Int
    /// One palette index per pixel.
    let indices: [UInt8]
    /// Straight (non-premultiplied) RGBA; transparent entries first.
    let palette: [SIMD4<UInt8>]
    /// True when the palette reproduces the image exactly.
    let isExact: Bool
}

/// Palette reduction: exact palette when the image has few colors, otherwise median cut
/// refined with k-means, with optional Floyd–Steinberg dithering. Distances are measured in
/// premultiplied space so semi-transparent pixels are compared by how they actually look.
enum Quantizer {
    static func quantize(_ image: CGImage, maxColors: Int, dither: Bool) -> QuantizedImage? {
        guard let px = Pixels.rgba(image) else { return nil }
        return quantize(rgba: px, width: image.width, height: image.height, maxColors: maxColors, dither: dither)
    }

    static func quantize(rgba px: [UInt8], width: Int, height: Int, maxColors: Int, dither: Bool) -> QuantizedImage {
        let maxColors = min(max(maxColors, 2), 256)
        if let exact = exactPalette(px, width: width, height: height, maxColors: maxColors) { return exact }

        let (colors, weights, hasTransparent) = histogram(px)
        var palette = medianCut(colors: colors, weights: weights, count: hasTransparent ? maxColors - 1 : maxColors)
        refine(&palette, colors: colors, weights: weights, iterations: 4)
        if hasTransparent { palette.append(.zero) }
        // Transparent entries first keeps the tRNS chunk short.
        palette.sort { $0.w < $1.w }

        let indices = map(px, width: width, height: height, palette: palette, dither: dither)
        return QuantizedImage(width: width, height: height, indices: indices,
                              palette: palette.map(straight), isExact: false)
    }

    /// The `count` most representative colors, most common first (for color palettes in the UI).
    static func dominantColors(_ image: CGImage, count: Int) -> [SIMD4<UInt8>] {
        guard let small = Pixels.resized(image, maxSide: 200), let px = Pixels.rgba(small) else { return [] }
        let (colors, weights, _) = histogram(px)
        var palette = medianCut(colors: colors, weights: weights, count: count)
        refine(&palette, colors: colors, weights: weights, iterations: 6)
        var population = [Float](repeating: 0, count: palette.count)
        for (i, c) in colors.enumerated() { population[nearest(c, in: palette)] += weights[i] }
        return zip(palette, population).sorted { $0.1 > $1.1 }.map { straight($0.0) }
    }

    // MARK: Exact

    private static func exactPalette(_ px: [UInt8], width: Int, height: Int, maxColors: Int) -> QuantizedImage? {
        var lookup = [UInt32: UInt8]()
        var palette = [UInt32]()
        var indices = [UInt8](repeating: 0, count: width * height)
        var lastKey: UInt32? = nil, lastIndex: UInt8 = 0 // no sentinel: every UInt32 is a valid color
        let ok = px.withUnsafeBufferPointer { p -> Bool in
            for i in 0..<(width * height) {
                let o = i * 4
                let key = p[o + 3] == 0 ? 0 : UInt32(p[o]) << 24 | UInt32(p[o + 1]) << 16 | UInt32(p[o + 2]) << 8 | UInt32(p[o + 3])
                if key == lastKey { indices[i] = lastIndex; continue }
                if let idx = lookup[key] {
                    lastKey = key; lastIndex = idx
                } else {
                    guard palette.count < maxColors else { return false }
                    let idx = UInt8(palette.count)
                    lookup[key] = idx; palette.append(key)
                    lastKey = key; lastIndex = idx
                }
                indices[i] = lastIndex
            }
            return true
        }
        guard ok else { return nil }
        // Reorder so transparent entries come first.
        let order = palette.indices.sorted { (palette[$0] & 0xFF) < (palette[$1] & 0xFF) }
        var remap = [UInt8](repeating: 0, count: palette.count)
        for (newIndex, old) in order.enumerated() { remap[old] = UInt8(newIndex) }
        for i in indices.indices { indices[i] = remap[Int(indices[i])] }
        let colors = order.map { k -> SIMD4<UInt8> in
            let c = palette[k]
            return SIMD4(UInt8(c >> 24 & 0xFF), UInt8(c >> 16 & 0xFF), UInt8(c >> 8 & 0xFF), UInt8(c & 0xFF))
        }
        return QuantizedImage(width: width, height: height, indices: indices, palette: colors, isExact: true)
    }

    // MARK: Histogram (premultiplied, 5 bits per channel)

    private static func histogram(_ px: [UInt8]) -> (colors: [SIMD4<Float>], weights: [Float], hasTransparent: Bool) {
        let bins = 1 << 20
        var count = [UInt32](repeating: 0, count: bins)
        var sums = [SIMD4<Float>](repeating: .zero, count: bins)
        var hasTransparent = false
        let pixels = px.count / 4
        let step = max(1, pixels / 2_000_000)
        px.withUnsafeBufferPointer { p in
            var i = 0
            while i < pixels {
                let o = i * 4
                let a = p[o + 3]
                if a == 0 { hasTransparent = true; i += step; continue }
                let v = premultiplied(p[o], p[o + 1], p[o + 2], a)
                let key = (Int(v.x) >> 3) << 15 | (Int(v.y) >> 3) << 10 | (Int(v.z) >> 3) << 5 | Int(a) >> 3
                count[key] += 1
                sums[key] += v
                i += step
            }
        }
        var colors: [SIMD4<Float>] = [], weights: [Float] = []
        for k in 0..<bins where count[k] > 0 {
            let n = Float(count[k])
            colors.append(sums[k] / n)
            weights.append(n)
        }
        return (colors, weights, hasTransparent)
    }

    // MARK: Median cut

    private static func medianCut(colors: [SIMD4<Float>], weights: [Float], count: Int) -> [SIMD4<Float>] {
        guard !colors.isEmpty else { return [] }
        if colors.count <= count { return colors }

        struct Box { var lo: Int; var hi: Int; var error: Float; var axis: Int }
        var order = Array(colors.indices)

        func makeBox(_ lo: Int, _ hi: Int) -> Box {
            var w: Float = 0, mean = SIMD4<Float>.zero
            for i in lo..<hi { let k = order[i]; w += weights[k]; mean += colors[k] * weights[k] }
            mean /= max(w, 1)
            var variance = SIMD4<Float>.zero
            for i in lo..<hi { let k = order[i]; let d = colors[k] - mean; variance += d * d * weights[k] }
            let axis = (0..<4).max { variance[$0] < variance[$1] } ?? 0
            return Box(lo: lo, hi: hi, error: hi - lo > 1 ? variance[axis] : 0, axis: axis)
        }

        var boxes = [makeBox(0, order.count)]
        while boxes.count < count {
            guard let target = boxes.indices.max(by: { boxes[$0].error < boxes[$1].error }), boxes[target].error > 0 else { break }
            let box = boxes[target]
            let axis = box.axis
            order[box.lo..<box.hi].sort { colors[$0][axis] < colors[$1][axis] }
            // Split at the weighted median.
            var total: Float = 0
            for i in box.lo..<box.hi { total += weights[order[i]] }
            var acc: Float = 0, split = box.lo + 1
            for i in box.lo..<box.hi {
                acc += weights[order[i]]
                if acc >= total / 2 { split = min(max(i + 1, box.lo + 1), box.hi - 1); break }
            }
            boxes[target] = makeBox(box.lo, split)
            boxes.append(makeBox(split, box.hi))
        }

        return boxes.map { box in
            var w: Float = 0, mean = SIMD4<Float>.zero
            for i in box.lo..<box.hi { let k = order[i]; w += weights[k]; mean += colors[k] * weights[k] }
            return mean / max(w, 1)
        }
    }

    // MARK: K-means refinement

    private static func refine(_ palette: inout [SIMD4<Float>], colors: [SIMD4<Float>], weights: [Float], iterations: Int) {
        guard !palette.isEmpty else { return }
        for _ in 0..<iterations {
            var sums = [SIMD4<Float>](repeating: .zero, count: palette.count)
            var totals = [Float](repeating: 0, count: palette.count)
            for (i, c) in colors.enumerated() {
                let n = nearest(c, in: palette)
                sums[n] += c * weights[i]
                totals[n] += weights[i]
            }
            for j in palette.indices where totals[j] > 0 { palette[j] = sums[j] / totals[j] }
        }
    }

    @inline(__always)
    private static func nearest(_ c: SIMD4<Float>, in palette: [SIMD4<Float>]) -> Int {
        var best = 0, bestD = Float.greatestFiniteMagnitude
        for j in palette.indices {
            let d = palette[j] - c
            let dist = (d * d).sum()
            if dist < bestD { bestD = dist; best = j }
        }
        return best
    }

    // MARK: Mapping with optional dithering

    private static func map(_ px: [UInt8], width: Int, height: Int, palette: [SIMD4<Float>], dither: Bool) -> [UInt8] {
        var indices = [UInt8](repeating: 0, count: width * height)
        let transparent = palette.firstIndex { $0.w == 0 }
        // Nearest-color cache keyed on 6/6/6/5 bits of the premultiplied value.
        var cache = [Int16](repeating: -1, count: 1 << 23)
        var errCurrent = [SIMD4<Float>](repeating: .zero, count: width + 2)
        var errNext = errCurrent
        let strength: Float = 0.85

        px.withUnsafeBufferPointer { p in
            indices.withUnsafeMutableBufferPointer { out in
                cache.withUnsafeMutableBufferPointer { cache in
                    for y in 0..<height {
                        for x in 0..<width {
                            let i = y * width + x, o = i * 4
                            let a = p[o + 3]
                            if a == 0, let transparent {
                                out[i] = UInt8(transparent)
                                continue
                            }
                            var v = premultiplied(p[o], p[o + 1], p[o + 2], a)
                            if dither {
                                v += errCurrent[x + 1]
                                v = simd_clamp(v, .zero, SIMD4(repeating: 255))
                                v.x = min(v.x, v.w); v.y = min(v.y, v.w); v.z = min(v.z, v.w)
                            }
                            let key = (Int(v.x) >> 2) << 17 | (Int(v.y) >> 2) << 11 | (Int(v.z) >> 2) << 5 | Int(v.w) >> 3
                            var idx = Int(cache[key])
                            if idx < 0 {
                                idx = nearest(v, in: palette)
                                cache[key] = Int16(idx)
                            }
                            out[i] = UInt8(idx)
                            if dither {
                                let e = (v - palette[idx]) * strength
                                errCurrent[x + 2] += e * (7.0 / 16)
                                errNext[x] += e * (3.0 / 16)
                                errNext[x + 1] += e * (5.0 / 16)
                                errNext[x + 2] += e * (1.0 / 16)
                            }
                        }
                        if dither {
                            swap(&errCurrent, &errNext)
                            for k in errNext.indices { errNext[k] = .zero }
                        }
                    }
                }
            }
        }
        return indices
    }

    // MARK: Color space helpers

    @inline(__always)
    private static func premultiplied(_ r: UInt8, _ g: UInt8, _ b: UInt8, _ a: UInt8) -> SIMD4<Float> {
        let af = Float(a) / 255
        return SIMD4(Float(r) * af, Float(g) * af, Float(b) * af, Float(a))
    }

    private static func straight(_ v: SIMD4<Float>) -> SIMD4<UInt8> {
        let a = max(0, min(255, v.w.rounded()))
        guard a > 0 else { return .zero }
        func ch(_ c: Float) -> UInt8 { UInt8(max(0, min(255, (c * 255 / a).rounded()))) }
        return SIMD4(ch(v.x), ch(v.y), ch(v.z), UInt8(a))
    }
}
