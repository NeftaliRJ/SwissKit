import SwiftUI
import WebKit

struct MarkdownTool: View {
    @AppStorage("markdown.style") private var style = MarkdownStyle.clean
    @AppStorage("markdown.paper") private var paper = PaperSize.a4
    @AppStorage("markdown.remote") private var allowRemote = false

    @State private var text: String
    @State private var fileURL: URL?
    @State private var previewHTML = ""
    @State private var exporting = false
    @State private var savedURL: URL?
    @State private var error: String?
    @State private var isTargeted = false
    init(initialText: String = "") {
        _text = State(initialValue: initialText)
    }

    /// Bumped to put the cursor in the editor.
    @State private var focusToken = 0

    var body: some View {
        editor
            .toolbar { toolbar }
            .dropDestination(for: URL.self) { urls, _ in
                let files = ImageLoader.files(from: urls, matching: MarkdownRenderer.isMarkdown)
                guard !files.isEmpty else { return false }
                open(files)
                return true
            } isTargeted: { isTargeted = $0 }
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                        .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                        .padding(8)
                        .allowsHitTesting(false)
                }
            }
            .savedToast($savedURL)
            .overlay {
                if exporting {
                    ProgressView("Creating PDF…")
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .alert("Couldn’t Create the PDF", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") {}
            } message: { Text(error ?? "") }
            .task(id: PreviewKey(text: text, style: style, remote: allowRemote)) {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                previewHTML = MarkdownRenderer.page(text, style: style, baseURL: fileURL, allowRemote: allowRemote, forPrint: false)
            }
            .onAppear { focusToken += 1 }
    }

    private struct PreviewKey: Equatable {
        var text: String, style: MarkdownStyle, remote: Bool
    }

    /// Two equal panes that always fit: source on the left, paginated-look preview on the right.
    private var editor: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                MarkdownTextView(text: $text, focusToken: focusToken, onDropFiles: open)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("Paste or type Markdown here")
                                .font(.system(size: NSFont.systemFontSize, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .padding(.leading, 21)
                                .padding(.top, 14)
                                .allowsHitTesting(false)
                        }
                    }
                fileBar
            }
            .frame(minWidth: 260, maxWidth: .infinity)
            .background(Color(nsColor: .textBackgroundColor))

            Divider()

            ZStack {
                MarkdownPreview(html: previewHTML, allowRemote: allowRemote)
                    .opacity(text.isEmpty ? 0 : 1)
                if text.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "doc.richtext")
                            .font(.system(size: 40, weight: .thin))
                        Text("The preview appears here")
                            .font(.title3)
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
                }
            }
            .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.previewBackground)
        }
    }

    /// Always-visible way to bring in files: shows the open file, or how to load one.
    private var fileBar: some View {
        HStack(spacing: 8) {
            Image(systemName: fileURL == nil ? "arrow.down.doc" : "doc.text")
                .foregroundStyle(.secondary)
            Text(fileURL?.lastPathComponent ?? String(localized: "Drop .md files or"))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.secondary)
            Button("Open File…", action: choose)
                .buttonStyle(.link)
            Spacer()
            if !text.isEmpty {
                Text("\(text.split { $0.isWhitespace || $0.isNewline }.count) words")
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { clear() } label: { Label("New", systemImage: "square.and.pencil") }
                .keyboardShortcut("n")
                .help("Start a new document (⌘N)")
                .disabled(text.isEmpty && fileURL == nil)
            Button(action: choose) { Label("Open", systemImage: "folder") }
                .keyboardShortcut("o")
                .help("Open one or more Markdown files (⌘O)")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Picker("Style", selection: $style) {
                    ForEach(MarkdownStyle.allCases) { Text($0.label).tag($0) }
                }
                Picker("Paper", selection: $paper) {
                    ForEach(PaperSize.allCases) { Text($0.label).tag($0) }
                }
                Divider()
                Toggle("Load images from the internet", isOn: $allowRemote)
            } label: {
                Label("Format", systemImage: "textformat")
            }
            .help("Style, paper and images")

            Button { Task { await export() } } label: {
                Label("Export PDF", systemImage: "square.and.arrow.down").labelStyle(.titleAndIcon)
            }
            .keyboardShortcut("s")
            .help("Save the PDF to the output folder (⌘S)")
            .disabled(exporting || text.isEmpty)
        }
    }

    // MARK: Actions

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = MarkdownRenderer.fileTypes + [.folder]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        guard panel.runModal() == .OK else { return }
        let files = ImageLoader.files(from: panel.urls, matching: MarkdownRenderer.isMarkdown)
        if !files.isEmpty { open(files) }
    }

    /// One file opens in the editor; several are converted straight to PDF.
    private func open(_ urls: [URL]) {
        if urls.count == 1 {
            guard let content = read(urls[0]) else { return }
            text = content
            fileURL = urls[0]
            focusToken += 1
        } else {
            Task { await exportAll(urls) }
        }
    }

    private func read(_ url: URL) -> String? {
        guard Output.fileSize(url) < 20_000_000, let content = try? String(contentsOf: url, encoding: .utf8) else {
            error = String(localized: "Couldn’t read \(url.lastPathComponent). It must be a UTF-8 text file.")
            return nil
        }
        return content
    }

    private func clear() {
        text = ""
        fileURL = nil
        previewHTML = ""
        focusToken += 1
    }

    private func export() async {
        exporting = true
        defer { exporting = false }
        do {
            savedURL = try await writePDF(markdown: text, url: fileURL)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func exportAll(_ urls: [URL]) async {
        exporting = true
        defer { exporting = false }
        var outputs: [URL] = []
        for url in urls {
            guard let content = read(url) else { continue }
            if let out = try? await writePDF(markdown: content, url: url) { outputs.append(out) }
        }
        if !outputs.isEmpty { Output.reveal(outputs) }
        if outputs.count < urls.count { error = String(localized: "Created \(outputs.count) of \(urls.count) PDFs.") }
    }

    private func writePDF(markdown: String, url: URL?) async throws -> URL {
        let html = MarkdownRenderer.page(markdown, style: style, baseURL: url, allowRemote: allowRemote, forPrint: true)
        let data = try await PDFExporter.pdf(html: html, paper: paper, allowRemote: allowRemote)
        let out = try Output.uniqueURL(name: MarkdownRenderer.suggestedName(for: markdown, url: url), ext: "pdf")
        try data.write(to: out, options: .atomic)
        return out
    }
}

/// Plain-text Markdown editor. Dropped .md files open instead of inserting their path as text.
struct MarkdownTextView: NSViewRepresentable {
    @Binding var text: String
    var focusToken: Int
    var onDropFiles: ([URL]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        let tv = DropTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isHorizontallyResizable = false
        tv.textContainer?.containerSize = NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude)
        tv.onDropFiles = { context.coordinator.parent.onDropFiles($0) }
        tv.delegate = context.coordinator
        tv.isRichText = false
        tv.allowsUndo = true
        tv.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        tv.textContainerInset = NSSize(width: 16, height: 14)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.drawsBackground = false
        tv.textColor = .textColor
        tv.insertionPointColor = .textColor
        tv.typingAttributes = [.font: tv.font!, .foregroundColor: NSColor.textColor]
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.string = text
        scroll.documentView = tv
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = scroll.documentView as? NSTextView else { return }
        if tv.string != text { tv.string = text }
        if context.coordinator.lastFocus != focusToken {
            context.coordinator.lastFocus = focusToken
            DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownTextView
        var lastFocus = -1
        init(_ parent: MarkdownTextView) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string
        }
    }

    final class DropTextView: NSTextView {
        var onDropFiles: (([URL]) -> Void)?

        private func markdownFiles(_ info: NSDraggingInfo) -> [URL] {
            let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                           options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            return ImageLoader.files(from: urls, matching: MarkdownRenderer.isMarkdown)
        }

        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            markdownFiles(sender).isEmpty ? super.draggingEntered(sender) : .copy
        }

        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            markdownFiles(sender).isEmpty ? super.draggingUpdated(sender) : .copy
        }

        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            let files = markdownFiles(sender)
            guard !files.isEmpty else { return super.performDragOperation(sender) }
            onDropFiles?(files)
            return true
        }
    }
}

/// Live preview. Links open in the default browser instead of navigating the preview.
struct MarkdownPreview: NSViewRepresentable {
    let html: String
    let allowRemote: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        context.coordinator.container = container
        context.coordinator.install(allowRemote: allowRemote)
        return container
    }

    func updateNSView(_ view: NSView, context: Context) {
        let c = context.coordinator
        if c.allowRemote != allowRemote { c.install(allowRemote: allowRemote); c.lastHTML = "" }
        guard html != c.lastHTML else { return }
        c.lastHTML = html
        c.load(html)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        weak var container: NSView?
        var web: WKWebView?
        var lastHTML = ""
        var allowRemote = false
        private var pendingScroll: Double = 0

        func install(allowRemote: Bool) {
            self.allowRemote = allowRemote
            Task {
                let web = await SafeWebView.make(allowRemote: allowRemote)
                web.navigationDelegate = self
                web.setValue(false, forKey: "drawsBackground")
                self.web?.removeFromSuperview()
                if let container {
                    web.frame = container.bounds
                    web.autoresizingMask = [.width, .height]
                    container.addSubview(web)
                }
                self.web = web
                if !lastHTML.isEmpty { load(lastHTML) }
            }
        }

        func load(_ html: String) {
            guard let web else { return }
            // Keep the reading position across live updates (app-injected JS still runs with page JS off).
            web.evaluateJavaScript("window.scrollY") { [weak self] value, _ in
                self?.pendingScroll = value as? Double ?? 0
                web.loadHTMLString(html, baseURL: nil)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if pendingScroll > 0 { webView.evaluateJavaScript("window.scrollTo(0, \(pendingScroll))") }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url, url.scheme != "about" {
                if let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) {
                    NSWorkspace.shared.open(url)
                }
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}

private extension Color {
    /// Soft neutral behind the page: lighter than the system under-page gray in light mode.
    static let previewBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(white: 0.14, alpha: 1) : NSColor(white: 0.94, alpha: 1)
    })
}
