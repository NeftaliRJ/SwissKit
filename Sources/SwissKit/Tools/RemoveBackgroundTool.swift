import CoreImage
import SwiftUI
import Vision

enum BackgroundRemover {
    /// Uses the same on-device model as "Lift subject" in Photos.
    static func cutout(_ image: CGImage, crop: Bool) throws -> CGImage {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else { throw ImageError.noSubject }
        let buffer = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: crop)
        let ci = CIImage(cvPixelBuffer: buffer)
        guard let output = sharedCIContext.createCGImage(ci, from: ci.extent, format: .RGBA8,
                                                         colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else {
            throw ImageError.unwritable
        }
        return output
    }

    static func fill(_ image: CGImage, with color: CGColor) -> CGImage? {
        guard let ctx = ImageWriter.makeContext(width: image.width, height: image.height) else { return nil }
        let rect = CGRect(origin: .zero, size: image.size)
        ctx.setFillColor(color)
        ctx.fill(rect)
        ctx.draw(image, in: rect)
        return ctx.makeImage()
    }
}

struct RemoveBackgroundTool: View {
    @Environment(AppModel.self) private var model
    @AppStorage("removebg.crop") private var crop = false
    @State private var useColor = false
    @State private var color = Color.white
    @State private var cutout: CGImage?
    @State private var error: String?
    @State private var working = false

    var body: some View {
        EditorScaffold(tool: .removeBackground, emptySymbol: Tool.removeBackground.symbol, suffix: String(localized: "no background"), render: render) { source in
            ZStack {
                if let cutout {
                    FitCanvas(size: cutout.size, checkerboard: !useColor) {
                        ZStack {
                            if useColor { color }
                            Image(decorative: cutout, scale: 1)
                        }
                    }
                    .transition(.opacity)
                } else {
                    FitCanvas(size: source.size) {
                        Image(decorative: source.cgImage, scale: 1)
                    }
                    .opacity(working ? 0.5 : 1)
                }
                if working {
                    ProgressView().controlSize(.large)
                } else if let error {
                    ContentUnavailableView(error, systemImage: "person.crop.rectangle.badge.xmark")
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                        .fixedSize()
                }
            }
            .animation(.easeInOut(duration: 0.3), value: cutout == nil)
        } options: {
            Section {
                Toggle("Crop to subject", isOn: $crop)
                Toggle("Background color", isOn: $useColor)
                if useColor {
                    ColorPicker("Color", selection: $color, supportsOpacity: false)
                }
            }
        }
        .task(id: TaskKey(image: model.editorImage?.id, crop: crop)) { await process() }
    }

    private struct TaskKey: Equatable {
        var image: UUID?
        var crop: Bool
    }

    private func process() async {
        guard let image = model.editorImage?.cgImage else { return }
        working = true
        error = nil
        defer { working = false }
        let crop = crop
        do {
            let result = try await Task.detached(priority: .userInitiated) { try BackgroundRemover.cutout(image, crop: crop) }.value
            if !Task.isCancelled { cutout = result }
        } catch {
            cutout = nil
            self.error = error.localizedDescription
        }
    }

    @MainActor
    private func render() -> CGImage? {
        guard let cutout else { return nil }
        guard useColor else { return cutout }
        return BackgroundRemover.fill(cutout, with: NSColor(color).cgColor)
    }
}
