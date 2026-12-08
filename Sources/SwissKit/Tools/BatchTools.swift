import SwiftUI

struct QualitySlider: View {
    @Binding var quality: Double

    var body: some View {
        LabeledContent("Quality") {
            HStack {
                Slider(value: $quality, in: 0.3...1, step: 0.05)
                Text("\(Int(quality * 100))%")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .trailing)
            }
        }
    }
}

// MARK: - Convert

struct ConvertTool: View {
    @AppStorage("convert.format") private var format: ImageFormat = .jpeg
    @AppStorage("convert.quality") private var quality = 0.9
    @AppStorage("convert.metadata") private var keepMetadata = true

    var body: some View {
        BatchScaffold(tool: .convert, actionTitle: "Convert") {
            let (format, quality, keep) = (format, quality, keepMetadata)
            return { .saved(try Processing.convert($0, to: format, quality: quality, keepMetadata: keep)) }
        } options: {
            Section {
                Picker("Format", selection: $format) {
                    ForEach(ImageFormat.available) { Text($0.label).tag($0) }
                }
                if format.isLossy { QualitySlider(quality: $quality) }
                Toggle("Keep Metadata", isOn: $keepMetadata)
            }
        }
    }
}

// MARK: - Compress

struct CompressTool: View {
    @AppStorage("compress.format") private var formatRaw = ""
    @AppStorage("compress.quality") private var quality = 0.75
    @AppStorage("compress.strip") private var strip = true

    var body: some View {
        BatchScaffold(tool: .compress, actionTitle: "Compress") {
            let (format, quality, strip) = (ImageFormat(rawValue: formatRaw), quality, strip)
            return { try Processing.compress($0, to: format, quality: quality, stripMetadata: strip) }
        } options: {
            Section {
                Picker("Format", selection: $formatRaw) {
                    Text("Original").tag("")
                    ForEach(ImageFormat.available.filter(\.isLossy)) { Text($0.label).tag($0.rawValue) }
                }
                QualitySlider(quality: $quality)
                Toggle("Strip Metadata", isOn: $strip)
            } footer: {
                Text("HEIC and AVIF are much smaller than JPEG at the same quality.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Resize

struct ResizeTool: View {
    @State private var spec = Processing.ResizeSpec()

    var body: some View {
        BatchScaffold(tool: .resize, actionTitle: "Resize") {
            let spec = spec
            return { .saved(try Processing.resize($0, spec: spec)) }
        } options: {
            Section {
                Picker("Mode", selection: $spec.mode) {
                    ForEach(Processing.ResizeMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                switch spec.mode {
                case .percent:
                    LabeledContent("Scale") {
                        HStack {
                            Slider(value: $spec.percent, in: 5...200, step: 5)
                            Text("\(Int(spec.percent))%").monospacedDigit().frame(width: 42, alignment: .trailing)
                        }
                    }
                case .longest:
                    TextField("Longest side (px)", value: $spec.longest, format: .number)
                    presets
                case .exact:
                    TextField("Width (px)", value: $spec.width, format: .number)
                    TextField("Height (px)", value: $spec.height, format: .number)
                    Toggle("Keep aspect ratio", isOn: $spec.keepAspect)
                }
                Toggle("Allow upscaling", isOn: $spec.allowUpscale)
            }
        }
    }

    private var presets: some View {
        HStack {
            ForEach([800, 1280, 1920, 3840], id: \.self) { value in
                Button("\(value)") { spec.longest = value }
                    .buttonStyle(.bordered)
                    .tint(spec.longest == value ? .accentColor : nil)
            }
        }
        .controlSize(.small)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Rotate

struct RotateTool: View {
    @Environment(AppModel.self) private var model
    @State private var transform = Processing.Transform()
    @State private var preview: CGImage?

    var body: some View {
        BatchScaffold(tool: .rotate, actionTitle: "Apply") {
            let t = transform
            return { .saved(try Processing.rotate($0, transform: t)) }
        } options: {
            Section {
                if let preview {
                    Image(decorative: preview, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .scaleEffect(x: transform.flipH ? -1 : 1, y: transform.flipV ? -1 : 1)
                        .rotationEffect(.degrees(Double(transform.quarterTurns) * 90))
                        .frame(height: 140)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .animation(.spring(duration: 0.35), value: transform)
                }
                HStack(spacing: 8) {
                    iconButton("rotate.left", "Rotate Left") { transform.quarterTurns -= 1 }
                    iconButton("rotate.right", "Rotate Right") { transform.quarterTurns += 1 }
                    iconButton("arrow.left.and.right.righttriangle.left.righttriangle.right", "Flip Horizontal") { transform.flipH.toggle() }
                    iconButton("arrow.up.and.down.righttriangle.up.righttriangle.down", "Flip Vertical") { transform.flipV.toggle() }
                }
                .frame(maxWidth: .infinity)
                if !transform.isIdentity {
                    Button("Reset") { transform = .init() }
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .task(id: model.batch.items.first?.url) {
            guard let url = model.batch.items.first?.url else { preview = nil; return }
            preview = await Task.detached { ImageLoader.thumbnail(at: url, maxPixel: 400) }.value
        }
    }

    private func iconButton(_ symbol: String, _ help: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.title3).frame(width: 36, height: 28)
        }
        .buttonStyle(.bordered)
        .help(help)
    }
}

// MARK: - Metadata

struct MetadataTool: View {
    @AppStorage("metadata.locationOnly") private var locationOnly = false

    var body: some View {
        BatchScaffold(tool: .metadata, actionTitle: "Clean") {
            let locationOnly = locationOnly
            return { .saved(try Processing.stripMetadata($0, locationOnly: locationOnly)) }
        } rowDetail: { url in
            Processing.metadataSummary(url).description
        } options: {
            Section {
                Picker("Remove", selection: $locationOnly) {
                    Text("All").tag(false)
                    Text("Location").tag(true)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("No re-encoding: quality is unchanged.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}
