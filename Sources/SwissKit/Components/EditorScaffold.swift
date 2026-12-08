import SwiftUI

/// Shared shell for single-image tools: empty state, toolbar (copy, save, hand off) and inspector.
struct EditorScaffold<Canvas: View, Options: View>: View {
    @Environment(AppModel.self) private var model

    let tool: Tool
    var emptySymbol: String = "photo.on.rectangle.angled"
    var outputFormat: (SourceImage) -> ImageFormat = { _ in .png }
    var suffix: String
    var render: @MainActor () -> CGImage?
    /// Already-encoded output (e.g. Optimize), saved byte-for-byte instead of re-encoding `render()`.
    var export: (@MainActor () -> (data: Data, ext: String)?)? = nil
    @ViewBuilder var canvas: (SourceImage) -> Canvas
    @ViewBuilder var options: () -> Options

    @State private var showInspector = true
    @State private var savedURL: URL?
    @State private var error: String?

    var body: some View {
        Group {
            if let image = model.editorImage {
                canvas(image)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .underPageBackgroundColor))
                    .toolbar { toolbar(image) }
                    .inspector(isPresented: $showInspector) {
                        Form { options() }
                            .formStyle(.grouped)
                            .inspectorColumnWidth(min: 240, ideal: 260, max: 320)
                    }
                    .savedToast($savedURL)
            } else {
                DropZone(multiple: false, symbol: emptySymbol) { urls in
                    if let url = urls.first { load(SourceImage(url: url)) }
                } onPaste: { load(SourceImage.fromPasteboard()) }
            }
        }
        .alert("Something Went Wrong", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") {}
        } message: { Text(error ?? "") }
    }

    @ToolbarContentBuilder
    private func toolbar(_ image: SourceImage) -> some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button { model.editorImage = nil } label: { Label("Close", systemImage: "xmark") }
                .help("Close Image")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                ForEach(Tool.allCases.filter { $0.section == .edit && $0 != tool }) { other in
                    Button { handoff(to: other, from: image) } label: { Label(other.title, systemImage: other.symbol) }
                }
            } label: {
                Label("Open In", systemImage: "arrow.turn.up.right")
            }
            .help("Continue editing in another tool")

            Button(action: copy) { Label("Copy", systemImage: "doc.on.doc") }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .help("Copy Result (⇧⌘C)")

            Button { save(image) } label: { Label("Save", systemImage: "square.and.arrow.down") }
                .keyboardShortcut("s")
                .help("Save to the output folder (⌘S)")

            Button { showInspector.toggle() } label: { Label("Options", systemImage: "sidebar.trailing") }
                .help("Show or hide options")
        }
    }

    private func load(_ image: SourceImage?) {
        guard let image else { error = ImageError.unreadable.localizedDescription; return }
        model.editorImage = image
    }

    private func copy() {
        guard let result = render() else { return }
        ImageWriter.copyToPasteboard(result)
    }

    private func save(_ image: SourceImage) {
        if let export {
            guard let (data, ext) = export() else { return }
            do {
                let url = try Output.uniqueURL(name: "\(image.name) \(suffix)", ext: ext)
                try data.write(to: url, options: .atomic)
                savedURL = url
            } catch { self.error = error.localizedDescription }
            return
        }
        guard let result = render() else { return }
        let format = outputFormat(image)
        do {
            let url = try Output.uniqueURL(name: "\(image.name) \(suffix)", ext: format.fileExtension)
            try ImageWriter.write(result, to: url, format: format, quality: 0.92)
            savedURL = url
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func handoff(to other: Tool, from image: SourceImage) {
        guard let result = render() else { return }
        model.open(SourceImage(cgImage: result, name: image.name), in: other)
    }
}
