import AppKit
import SwiftUI

struct RGBColor: Equatable, Hashable {
    var r: Int, g: Int, b: Int

    init(r: Int, g: Int, b: Int) { (self.r, self.g, self.b) = (r, g, b) }

    init?(_ color: NSColor) {
        guard let c = color.usingColorSpace(.sRGB) else { return nil }
        self.init(r: Int((c.redComponent * 255).rounded()), g: Int((c.greenComponent * 255).rounded()),
                  b: Int((c.blueComponent * 255).rounded()))
    }

    init?(hex: String) {
        guard let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) else { return nil }
        self.init(r: Int(v >> 16 & 0xFF), g: Int(v >> 8 & 0xFF), b: Int(v & 0xFF))
    }

    var color: Color { Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255) }

    var hex: String { String(format: "#%02X%02X%02X", r, g, b) }
    var rgb: String { "rgb(\(r), \(g), \(b))" }

    var hsl: String {
        let (rf, gf, bf) = (Double(r) / 255, Double(g) / 255, Double(b) / 255)
        let mx = max(rf, gf, bf), mn = min(rf, gf, bf)
        let l = (mx + mn) / 2
        var h = 0.0, s = 0.0
        if mx != mn {
            let d = mx - mn
            s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
            switch mx {
            case rf: h = (gf - bf) / d + (gf < bf ? 6 : 0)
            case gf: h = (bf - rf) / d + 2
            default: h = (rf - gf) / d + 4
            }
            h *= 60
        }
        return "hsl(\(Int(h.rounded())), \(Int((s * 100).rounded()))%, \(Int((l * 100).rounded()))%)"
    }

    var isLight: Bool { (0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b)) > 160 }

    private var unit: (Double, Double, Double) { (Double(r) / 255, Double(g) / 255, Double(b) / 255) }
    private func fmt(_ v: Double, _ digits: Int = 3) -> String { String(format: "%.\(digits)f", v) }

    var swiftUI: String { let (r, g, b) = unit; return "Color(red: \(fmt(r)), green: \(fmt(g)), blue: \(fmt(b)))" }
    var nsColor: String { let (r, g, b) = unit; return "NSColor(srgbRed: \(fmt(r)), green: \(fmt(g)), blue: \(fmt(b)), alpha: 1)" }
    var uiColor: String { let (r, g, b) = unit; return "UIColor(red: \(fmt(r)), green: \(fmt(g)), blue: \(fmt(b)), alpha: 1)" }
    var tailwind: String { "bg-[\(hex)]" }

    /// Björn Ottosson's OKLab, expressed as CSS oklch().
    var oklch: String {
        func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let (r, g, b) = (lin(unit.0), lin(unit.1), lin(unit.2))
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        let A = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let B = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        let C = (A * A + B * B).squareRoot()
        var h = atan2(B, A) * 180 / .pi
        if h < 0 { h += 360 }
        return "oklch(\(fmt(L * 100, 1))% \(fmt(C)) \(C < 0.0005 ? "0" : fmt(h, 1)))"
    }

    /// WCAG 2 relative luminance.
    var luminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(unit.0) + 0.7152 * lin(unit.1) + 0.0722 * lin(unit.2)
    }

    func contrast(with other: RGBColor) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    var formats: [(String, String)] {
        [("HEX", hex), ("RGB", rgb), ("HSL", hsl), ("OKLCH", oklch), ("SwiftUI", swiftUI),
         ("NSColor", nsColor), ("UIColor", uiColor), ("Tailwind", tailwind)]
    }
}

/// sRGB pixel buffer for fast sampling under the cursor.
final class PixelSampler {
    private let data: [UInt8]
    private let width: Int, height: Int

    init?(_ image: CGImage) {
        let width = image.width, height = image.height
        self.width = width; self.height = height
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let ok = buffer.withUnsafeMutableBytes { ptr -> Bool in
            guard let ctx = CGContext(data: ptr.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }
        data = buffer
    }

    func color(at p: CGPoint) -> RGBColor? {
        let x = Int(p.x), y = Int(p.y)
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        let i = (y * width + x) * 4
        return RGBColor(r: Int(data[i]), g: Int(data[i + 1]), b: Int(data[i + 2]))
    }
}

struct ColorPickerTool: View {
    @Environment(AppModel.self) private var model
    @AppStorage("colors.history") private var historyRaw = ""
    @State private var current: RGBColor?
    @State private var hover: (point: CGPoint, color: RGBColor)?
    @State private var sampler: PixelSampler?
    @State private var copied: String?
    @State private var palette: [RGBColor] = []

    private var history: [RGBColor] { historyRaw.split(separator: ",").compactMap { RGBColor(hex: String($0)) } }

    var body: some View {
        HStack(spacing: 0) {
            canvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .underPageBackgroundColor))
            Divider()
            panel.frame(width: 320)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if model.editorImage != nil {
                    Button { model.editorImage = nil } label: { Label("Close", systemImage: "xmark") }
                }
                Button(action: sampleScreen) { Label("Screen", systemImage: "eyedropper") }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                    .help("Pick a color from anywhere on screen (⇧⌘P)")
            }
        }
        .task(id: model.editorImage?.id) {
            guard let image = model.editorImage?.cgImage else { sampler = nil; return }
            sampler = await Task.detached { PixelSampler(image) }.value
            palette = await Task.detached {
                Quantizer.dominantColors(image, count: 7).filter { $0.w > 128 }.map { RGBColor(r: Int($0.x), g: Int($0.y), b: Int($0.z)) }
            }.value
        }
    }

    @ViewBuilder
    private var canvas: some View {
        if let source = model.editorImage {
            FitCanvas(size: source.size, onDragEnd: { _, end in
                if let c = sampler?.color(at: end) { pick(c) }
            }, onHover: { p in
                hover = p.flatMap { p in sampler?.color(at: p).map { (p, $0) } }
            }) {
                Image(decorative: source.cgImage, scale: 1)
            } overlay: { scale in
                if let hover {
                    loupe(hover.color)
                        .offset(x: hover.point.x * scale + 14, y: hover.point.y * scale + 14)
                        .allowsHitTesting(false)
                }
            }
            .onHover { inside in if inside { NSCursor.crosshair.push() } else { NSCursor.pop() } }
        } else {
            VStack(spacing: 20) {
                Button(action: sampleScreen) {
                    Label("Pick Color from Screen", systemImage: "eyedropper")
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.extraLarge)

                DropZone(multiple: false) { urls in
                    if let url = urls.first { model.editorImage = SourceImage(url: url) }
                } onPaste: {
                    model.editorImage = SourceImage.fromPasteboard()
                }
                .frame(maxHeight: 320)
            }
            .padding(.top, 40)
        }
    }

    private func loupe(_ color: RGBColor) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 4).fill(color.color).frame(width: 18, height: 18)
                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.primary.opacity(0.2)))
            Text(color.hex).font(.caption.monospaced())
        }
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .fixedSize()
    }

    private var panel: some View {
        ScrollView { panelContent }
    }

    private var panelContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(current?.color ?? Color.secondary.opacity(0.1))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.primary.opacity(0.08)))
                .overlay {
                    if current == nil {
                        Image(systemName: "eyedropper").font(.largeTitle.weight(.light)).foregroundStyle(.tertiary)
                    }
                }
                .frame(height: 140)
                .animation(.easeOut(duration: 0.2), value: current)

            if let current {
                VStack(spacing: 2) {
                    ForEach(current.formats, id: \.0) { valueRow($0.0, $0.1) }
                }
            }

            if let current { contrastRow(current) }

            if model.editorImage != nil, !palette.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Image Palette").font(.headline)
                    HStack(spacing: 6) {
                        ForEach(palette, id: \.self) { c in
                            Button { pick(c) } label: {
                                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(c.color)
                                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.primary.opacity(0.12)))
                                    .frame(height: 30)
                            }
                            .buttonStyle(.plain)
                            .help(c.hex)
                        }
                    }
                }
            }

            if !history.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Recent").font(.headline)
                        Spacer()
                        Button("Clear") { historyRaw = "" }.buttonStyle(.link).font(.callout)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 8), count: 7), alignment: .leading, spacing: 8) {
                        ForEach(history, id: \.self) { c in
                            Button { current = c } label: {
                                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(c.color)
                                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.primary.opacity(0.12)))
                                    .frame(width: 30, height: 30)
                            }
                            .buttonStyle(.plain)
                            .help(c.hex)
                        }
                    }
                }
            }
            Spacer()
        }
        .padding(20)
    }

    private func contrastRow(_ color: RGBColor) -> some View {
        HStack(spacing: 8) {
            ForEach([(RGBColor(r: 255, g: 255, b: 255), String(localized: "white")), (RGBColor(r: 0, g: 0, b: 0), String(localized: "black"))], id: \.1) { other, name in
                let ratio = color.contrast(with: other)
                HStack(spacing: 8) {
                    Text("Aa").font(.system(size: 15, weight: .semibold)).foregroundStyle(other.color)
                        .frame(width: 34, height: 28)
                        .background(color.color, in: RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(String(format: "%.1f:1", ratio)).font(.callout.monospacedDigit().weight(.medium))
                        Text(ratio >= 7 ? "AAA" : ratio >= 4.5 ? "AA" : ratio >= 3 ? "AA Large" : "Fail")
                            .font(.caption).foregroundStyle(ratio >= 4.5 ? .green : ratio >= 3 ? .orange : .red)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help("Contrast with \(name) text (WCAG)")
            }
        }
    }

    private func valueRow(_ label: String, _ value: String) -> some View {
        Button { copy(value) } label: {
            HStack {
                Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 56, alignment: .leading)
                Text(value).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle).help(value)
                Spacer(minLength: 4)
                Image(systemName: copied == value ? "checkmark" : "doc.on.doc")
                    .foregroundStyle(copied == value ? .green : .secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .help("Copy")
    }

    private func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        copied = value
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copied == value { copied = nil }
        }
    }

    private func pick(_ color: RGBColor) {
        current = color
        var list = history.filter { $0 != color }
        list.insert(color, at: 0)
        historyRaw = list.prefix(21).map(\.hex).joined(separator: ",")
        copy(color.hex)
    }

    private func sampleScreen() {
        NSColorSampler().show { color in
            guard let color, let rgb = RGBColor(color) else { return }
            DispatchQueue.main.async { pick(rgb) }
        }
    }
}
