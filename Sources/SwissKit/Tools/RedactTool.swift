import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import Vision

enum RedactStyle: String, CaseIterable, Identifiable {
    case pixelate, blur, solid
    var id: String { rawValue }
    var label: String {
        switch self {
        case .pixelate: String(localized: "Pixelate")
        case .blur: String(localized: "Blur")
        case .solid: String(localized: "Solid")
        }
    }
}

struct RedactRegion: Identifiable, Equatable {
    let id = UUID()
    var rect: CGRect // image coordinates, top-left origin
    var oval = false
}

enum Redactor {
    /// Full-frame version of the image with the effect applied; regions reveal it.
    static func effected(_ image: CGImage, style: RedactStyle, intensity: Double) -> CGImage? {
        let input = CIImage(cgImage: image)
        let extent = input.extent
        let unit = max(extent.width, extent.height) / 1000
        let output: CIImage
        switch style {
        case .pixelate:
            let f = CIFilter.pixellate()
            f.inputImage = input.clampedToExtent()
            f.scale = Float(unit * (8 + 40 * intensity))
            f.center = .zero
            output = f.outputImage ?? input
        case .blur:
            let f = CIFilter.gaussianBlur()
            f.inputImage = input.clampedToExtent()
            f.radius = Float(unit * (10 + 50 * intensity))
            output = f.outputImage ?? input
        case .solid:
            output = CIImage(color: .black)
        }
        return sharedCIContext.createCGImage(output.cropped(to: extent), from: extent)
    }

    static func render(_ image: CGImage, effected: CGImage, regions: [RedactRegion]) -> CGImage? {
        let w = image.width, h = image.height
        guard let ctx = ImageWriter.makeContext(width: w, height: h, like: image) else { return nil }
        let full = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.draw(image, in: full)
        for region in regions {
            // Flip from top-left to Core Graphics' bottom-left origin.
            let r = CGRect(x: region.rect.minX, y: CGFloat(h) - region.rect.maxY, width: region.rect.width, height: region.rect.height)
            ctx.saveGState()
            ctx.addPath(region.oval ? CGPath(ellipseIn: r, transform: nil) : CGPath(rect: r, transform: nil))
            ctx.clip()
            ctx.draw(effected, in: full)
            ctx.restoreGState()
        }
        return ctx.makeImage()
    }

    enum Detection: String, CaseIterable, Identifiable {
        case faces, personal, text
        var id: String { rawValue }
        var label: String {
            switch self {
            case .faces: String(localized: "Faces")
            case .personal: String(localized: "Personal Data")
            case .text: String(localized: "All Text")
            }
        }
        var symbol: String {
            switch self {
            case .faces: "face.dashed"
            case .personal: "person.text.rectangle"
            case .text: "text.viewfinder"
            }
        }
    }

    static func detect(_ kind: Detection, in image: CGImage) -> [RedactRegion] {
        switch kind {
        case .faces: detectFaces(in: image)
        case .text: detectText(in: image, personalOnly: false)
        case .personal: detectText(in: image, personalOnly: true)
        }
    }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue
                                                        | NSTextCheckingResult.CheckingType.phoneNumber.rawValue)
    /// Card numbers, IBANs, IDs: 8+ digits, optionally grouped with spaces or dashes.
    private static let longNumber = try! NSRegularExpression(pattern: #"(?:[A-Z]{2}\d{2}[ -]?)?\d(?:[ -]?\d){7,}"#)

    /// Text lines, or only the emails, phone numbers, links and long numbers within them.
    static func detectText(in image: CGImage, personalOnly: Bool) -> [RedactRegion] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["es-ES", "en-US"]
        try? VNImageRequestHandler(cgImage: image).perform([request])
        let w = CGFloat(image.width), h = CGFloat(image.height)

        func region(_ box: CGRect) -> RedactRegion {
            let r = CGRect(x: box.minX * w, y: (1 - box.maxY) * h, width: box.width * w, height: box.height * h)
            return RedactRegion(rect: r.insetBy(dx: -r.height * 0.15, dy: -r.height * 0.2))
        }

        var regions: [RedactRegion] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            guard personalOnly else { regions.append(region(observation.boundingBox)); continue }
            let text = candidate.string
            let range = NSRange(text.startIndex..., in: text)
            var hits = (detector?.matches(in: text, range: range) ?? []).map(\.range)
            hits += longNumber.matches(in: text, range: range).map(\.range)
            for hit in merged(hits) {
                guard let r = Range(hit, in: text), let box = try? candidate.boundingBox(for: r)?.boundingBox else { continue }
                regions.append(region(box))
            }
        }
        return regions
    }

    /// Several detectors can flag the same span (a phone is also a long number): merge overlaps.
    private static func merged(_ ranges: [NSRange]) -> [NSRange] {
        var out: [NSRange] = []
        for r in ranges.sorted(by: { $0.location < $1.location }) {
            if let last = out.last, r.location <= NSMaxRange(last) {
                out[out.count - 1] = NSUnionRange(last, r)
            } else {
                out.append(r)
            }
        }
        return out
    }

    static func detectFaces(in image: CGImage) -> [RedactRegion] {
        let request = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        let w = CGFloat(image.width), h = CGFloat(image.height)
        return (request.results ?? []).map { face in
            let b = face.boundingBox
            let rect = CGRect(x: b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h)
            // Faces boxes are tight; grow them to cover hair and chin.
            return RedactRegion(rect: rect.insetBy(dx: -rect.width * 0.18, dy: -rect.height * 0.28), oval: true)
        }
    }
}

struct RedactTool: View {
    @Environment(AppModel.self) private var model

    /// `true` for "Blur Faces": detects faces automatically on load.
    let detectsFaces: Bool

    @AppStorage("redact.style") private var style = RedactStyle.pixelate
    @AppStorage("redact.intensity") private var intensity = 0.5
    @State private var regions: [RedactRegion] = []
    @State private var draft: CGRect?
    @State private var effected: CGImage?
    @State private var detecting = false
    @State private var lastDetection: (kind: Redactor.Detection, count: Int)?

    private var tool: Tool { detectsFaces ? .faces : .redact }

    var body: some View {
        EditorScaffold(tool: tool, emptySymbol: tool.symbol, outputFormat: { $0.format }, suffix: String(localized: "redacted"), render: render) { source in
            FitCanvas(size: source.size, onDrag: { s, c in draft = CGRect(from: s, to: c) }, onDragEnd: dragEnded) {
                ZStack(alignment: .topLeading) {
                    Image(decorative: source.cgImage, scale: 1)
                    if let effected {
                        Image(decorative: effected, scale: 1)
                            .mask(alignment: .topLeading) {
                                ZStack(alignment: .topLeading) {
                                    ForEach(regions) { region in
                                        regionShape(region).fill(.black)
                                            .frame(width: region.rect.width, height: region.rect.height)
                                            .offset(x: region.rect.minX, y: region.rect.minY)
                                    }
                                }
                                .frame(width: source.size.width, height: source.size.height, alignment: .topLeading)
                            }
                    }
                }
            } overlay: { scale in
                ZStack(alignment: .topLeading) {
                    ForEach(regions) { region in
                        regionChrome(region, scale: scale)
                    }
                    if let draft {
                        Rectangle()
                            .strokeBorder(.white, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            .background(Color.accentColor.opacity(0.15))
                            .frame(width: draft.width * scale, height: draft.height * scale)
                            .offset(x: draft.minX * scale, y: draft.minY * scale)
                            .allowsHitTesting(false)
                    }
                    if detecting {
                        ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        } options: {
            Section {
                Picker("Style", selection: $style) {
                    ForEach(RedactStyle.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                if style != .solid {
                    LabeledContent("Intensity") { Slider(value: $intensity, in: 0...1) }
                }
            }
            Section {
                HStack(spacing: 6) {
                    ForEach(Redactor.Detection.allCases) { kind in
                        Button { detect(kind) } label: {
                            Label(kind.label, systemImage: kind.symbol).labelStyle(.iconOnly).frame(maxWidth: .infinity)
                        }
                        .help("Detect: \(kind.label.lowercased())")
                    }
                }
                .controlSize(.large)
                if let lastDetection {
                    Text("\(lastDetection.kind.label): \(lastDetection.count) found")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("Undo", systemImage: "arrow.uturn.backward") { _ = regions.popLast() }
                        .keyboardShortcut("z")
                    Spacer()
                    Button("Remove All", role: .destructive) { regions.removeAll() }
                }
                .disabled(regions.isEmpty)
            } footer: {
                Text("Detect, or drag over the image to hide an area.").foregroundStyle(.secondary)
            }
        }
        .task(id: EffectKey(image: model.editorImage?.id, style: style, intensity: intensity)) {
            await updateEffect()
        }
        .onChange(of: model.editorImage?.id, initial: true) {
            regions.removeAll()
            lastDetection = nil
            if detectsFaces { detect(.faces) }
        }
    }

    private struct EffectKey: Equatable {
        var image: UUID?
        var style: RedactStyle
        var intensity: Double
    }

    private func regionShape(_ region: RedactRegion) -> AnyShape {
        region.oval ? AnyShape(Ellipse()) : AnyShape(Rectangle())
    }

    private func regionChrome(_ region: RedactRegion, scale: CGFloat) -> some View {
        let r = region.rect
        return regionShape(region)
            .stroke(.white.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            .allowsHitTesting(false)
            .frame(width: r.width * scale, height: r.height * scale)
            .overlay(alignment: .topTrailing) {
                Button { regions.removeAll { $0.id == region.id } } label: {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.6))
                        .font(.system(size: 16))
                }
                .buttonStyle(.plain)
                .offset(x: 8, y: -8)
                .help("Remove")
            }
            .offset(x: r.minX * scale, y: r.minY * scale)
    }

    private func dragEnded(_ start: CGPoint, _ end: CGPoint) {
        draft = nil
        let rect = CGRect(from: start, to: end)
        guard rect.width > 4, rect.height > 4 else { return }
        regions.append(RedactRegion(rect: rect))
    }

    private func updateEffect() async {
        guard let image = model.editorImage?.cgImage else { effected = nil; return }
        try? await Task.sleep(for: .milliseconds(60)) // debounce slider drags
        guard !Task.isCancelled else { return }
        let (style, intensity) = (style, intensity)
        let result = await Task.detached(priority: .userInitiated) { Redactor.effected(image, style: style, intensity: intensity) }.value
        if !Task.isCancelled { effected = result }
    }

    private func detect(_ kind: Redactor.Detection) {
        guard let image = model.editorImage?.cgImage else { return }
        detecting = true
        Task {
            let found = await Task.detached(priority: .userInitiated) { Redactor.detect(kind, in: image) }.value
            // Don't stack duplicates when detecting the same thing twice.
            let new = found.filter { f in !regions.contains { $0.rect.intersection(f.rect).area > f.rect.area * 0.8 } }
            regions.append(contentsOf: new)
            lastDetection = (kind, found.count)
            detecting = false
        }
    }

    @MainActor
    private func render() -> CGImage? {
        guard let source = model.editorImage else { return nil }
        guard !regions.isEmpty, let effected else { return source.cgImage }
        return Redactor.render(source.cgImage, effected: effected, regions: regions)
    }
}

extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
