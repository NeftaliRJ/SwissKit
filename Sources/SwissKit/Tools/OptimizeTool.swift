import ImageIO
import SwiftUI

struct OptimizeTool: View {
    @Environment(AppModel.self) private var model
    @State private var settings = OptimizeSettings.load()
    @State private var result: OptimizeResult?
    @State private var preview: CGImage?
    @State private var working = false
    @State private var error: String?
    @State private var batch: BatchProgress?

    struct BatchProgress: Equatable {
        var done = 0, total = 0
        var before: Int64 = 0, after: Int64 = 0
        var outputs: [URL] = []
        var finished: Bool { done == total }
    }

    private static let colorSteps = [2, 4, 8, 16, 32, 64, 128, 256]
    private static let sides = [0, 3840, 2560, 1920, 1280, 800]

    var body: some View {
        EditorScaffold(tool: .optimize, emptySymbol: Tool.optimize.symbol, suffix: String(localized: "optimized"),
                       render: { preview }, export: exportData) { source in
            CompareView(original: source.cgImage, processed: preview,
                        leftLabel: originalLabel(source), rightLabel: resultLabel, busy: working)
                .overlay(alignment: .bottomLeading) { batchStatus }
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button(action: applyToOthers) { Label("Apply to Others", systemImage: "square.stack.3d.down.right") }
                            .help("Optimize more images with these settings")
                            .disabled(batch.map { !$0.finished } ?? false)
                    }
                }
        } options: {
            options
        }
        .task(id: TaskKey(image: model.editorImage?.id, settings: settings)) { await process() }
        .onChange(of: settings) { settings.save() }
    }

    private struct TaskKey: Equatable {
        var image: UUID?
        var settings: OptimizeSettings
    }

    // MARK: Options

    @ViewBuilder
    private var options: some View {
        Section {
            Picker("Format", selection: $settings.format) {
                ForEach(OptimizeFormat.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Picker("Goal", selection: $settings.goal) {
                Text("Quality").tag(OptimizeGoal.quality)
                Text("Max Size").tag(OptimizeGoal.maxSize)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if settings.goal == .quality {
                if settings.format != .png {
                    LabeledContent(settings.format == .auto ? "Visual Quality" : "Quality") {
                        HStack {
                            Slider(value: $settings.quality, in: 0.1...1, step: 0.01)
                            Text("\(Int(settings.quality * 100))").monospacedDigit().foregroundStyle(.secondary)
                                .frame(width: 26, alignment: .trailing)
                        }
                    }
                }
            } else {
                LabeledContent("Maximum") {
                    HStack(spacing: 4) {
                        TextField("KB", value: $settings.maxKB, format: .number)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 70)
                        Text("KB").foregroundStyle(.secondary)
                    }
                }
                HStack {
                    ForEach([100, 250, 500, 1000], id: \.self) { kb in
                        Button(kb >= 1000 ? "1 MB" : "\(kb)") { settings.maxKB = kb }
                            .buttonStyle(.bordered)
                            .tint(settings.maxKB == kb ? .accentColor : nil)
                    }
                }
                .controlSize(.small)
                .frame(maxWidth: .infinity)
            }
        } footer: {
            Text(footer).foregroundStyle(.secondary)
        }

        if settings.format == .png || settings.format == .auto {
            Section("PNG") {
                Toggle("Reduce Colors", isOn: $settings.reduceColors)
                if settings.reduceColors {
                    LabeledContent("Colors") {
                        HStack {
                            Slider(value: colorIndex, in: 0...Double(Self.colorSteps.count - 1), step: 1)
                            Text("\(settings.colors)").monospacedDigit().foregroundStyle(.secondary).frame(width: 28, alignment: .trailing)
                        }
                    }
                    Toggle("Dithering", isOn: $settings.dither)
                }
            }
        }

        Section {
            Picker("Longest Side", selection: $settings.maxSide) {
                ForEach(Self.sides, id: \.self) { Text($0 == 0 ? "Original" : "\($0) px").tag($0) }
            }
            Toggle("Keep Metadata", isOn: $settings.keepMetadata)
        }

        if let result {
            Section {
                LabeledContent("Format", value: result.format.label)
                LabeledContent("Dimensions", value: "\(Int(result.pixelSize.width)) × \(Int(result.pixelSize.height))")
                if let q = result.quality { LabeledContent("Quality Used", value: "\(Int((q * 100).rounded()))") }
                if let c = result.colors { LabeledContent("Colors", value: "\(c)") }
                if result.isLossless { LabeledContent("Lossless", value: String(localized: "Yes")) }
            }
        }
    }

    private var colorIndex: Binding<Double> {
        Binding(get: { Double(Self.colorSteps.firstIndex { $0 >= settings.colors } ?? Self.colorSteps.count - 1) },
                set: { settings.colors = Self.colorSteps[Int($0)] })
    }

    private var footer: String {
        switch (settings.format, settings.goal) {
        case (.auto, .quality): String(localized: "Tries AVIF, HEIC, JPEG and PNG and keeps the smallest one that looks just as good.")
        case (_, .maxSize): String(localized: "Finds the best quality that fits in that size.")
        case (.png, _): String(localized: "With fewer colors, screenshots get much smaller.")
        default: ""
        }
    }

    // MARK: Labels

    private func originalLabel(_ source: SourceImage) -> String {
        guard let url = source.url else { return "Original" }
        return "Original · \(Output.formatSize(Output.fileSize(url)))"
    }

    private var resultLabel: String {
        if let error { return error }
        guard let result else { return String(localized: "Optimizing…") }
        var text = "\(result.format.label) · \(Output.formatSize(Int64(result.size)))"
        if let url = model.editorImage?.url {
            let original = Output.fileSize(url)
            if original > 0 {
                let pct = Int(((Double(result.size) / Double(original)) - 1) * 100)
                text += " (\(pct > 0 ? "+" : "")\(pct) %)"
            }
        }
        if result.overTarget { text += " · " + String(localized: "doesn’t fit") }
        return text
    }

    // MARK: Work

    private func process() async {
        guard let source = model.editorImage else { return }
        try? await Task.sleep(for: .milliseconds(180)) // debounce slider drags
        guard !Task.isCancelled else { return }
        working = true
        defer { working = false }
        let flag = CancelFlag()
        let (image, settings, props) = (source.cgImage, settings, sourceProperties(source))
        do {
            let r = try await withTaskCancellationHandler {
                try await Task.detached(priority: .userInitiated) {
                    try Optimizer.run(image, settings: settings, properties: props, cancel: flag)
                }.value
            } onCancel: { flag.cancel() }
            guard !Task.isCancelled else { return }
            let decoded = await Task.detached {
                CGImageSourceCreateWithData(r.data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
            }.value
            // Show the result at the original's display size, so the comparison lines up after resizing.
            result = r
            preview = decoded
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func sourceProperties(_ source: SourceImage) -> [CFString: Any] {
        guard let url = source.url, let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return [:] }
        return ImageLoader.properties(from: s)
    }

    @MainActor
    private func exportData() -> (data: Data, ext: String)? {
        guard let result else { return nil }
        return (result.data, result.format.fileExtension)
    }

    // MARK: Batch

    private func applyToOthers() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .folder]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        guard panel.runModal() == .OK else { return }
        let urls = ImageLoader.imageURLs(from: panel.urls)
        guard !urls.isEmpty else { return }
        batch = BatchProgress(total: urls.count)
        let settings = settings
        Task {
            for url in urls {
                let out: (URL, Int64)? = await Task.detached(priority: .utility) {
                    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                          let image = ImageLoader.cgImage(from: src),
                          let r = try? Optimizer.run(image, settings: settings, properties: ImageLoader.properties(from: src)),
                          let dest = try? Output.uniqueURL(name: url.deletingPathExtension().lastPathComponent, ext: r.format.fileExtension),
                          (try? r.data.write(to: dest, options: .atomic)) != nil else { return nil }
                    return (dest, Int64(r.size))
                }.value
                batch?.done += 1
                batch?.before += Output.fileSize(url)
                if let (dest, size) = out { batch?.after += size; batch?.outputs.append(dest) }
            }
        }
    }

    @ViewBuilder
    private var batchStatus: some View {
        if let batch {
            HStack(spacing: 10) {
                if batch.finished {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("\(batch.outputs.count) images · \(Output.formatSize(batch.before)) → \(Output.formatSize(batch.after))")
                    Button("Show") { Output.reveal(batch.outputs) }.buttonStyle(.link)
                    Button { self.batch = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                } else {
                    ProgressView(value: Double(batch.done), total: Double(batch.total)).frame(width: 120)
                    Text("\(batch.done) of \(batch.total)").monospacedDigit()
                }
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())
            .padding(16)
        }
    }
}
