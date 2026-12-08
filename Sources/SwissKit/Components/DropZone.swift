import SwiftUI
import UniformTypeIdentifiers

/// Empty state: drop, choose or paste images.
struct DropZone: View {
    var multiple: Bool
    var symbol: String = "photo.on.rectangle.angled"
    var title: String? = nil
    /// Which files the zone takes; images by default.
    var types: [UTType] = [.image]
    var accepts: (URL) -> Bool = ImageLoader.isImage
    var onURLs: ([URL]) -> Void
    var onPaste: (() -> Void)?
    var extra: (title: String, action: () -> Void)? = nil

    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 48, weight: .thin))
                .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
                .symbolEffect(.bounce, value: isTargeted)

            Text(title ?? (multiple ? String(localized: "Drop images or folders") : String(localized: "Drop an image")))
                .font(.title3)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Button("Choose…", action: choose)
                    .keyboardShortcut("o")
                if let onPaste {
                    Button("Paste", action: onPaste)
                        .keyboardShortcut("v")
                }
                if let extra {
                    Button(extra.title, action: extra.action)
                        .keyboardShortcut("n")
                }
            }
            .controlSize(.large)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(isTargeted ? Color.accentColor.opacity(0.08) : .clear)
                .strokeBorder(isTargeted ? Color.accentColor : Color.secondary.opacity(0.25),
                              style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
        }
        .padding(28)
        .animation(.easeOut(duration: 0.15), value: isTargeted)
        .dropDestination(for: URL.self) { urls, _ in
            let files = ImageLoader.files(from: urls, matching: accepts)
            guard !files.isEmpty else { return false }
            onURLs(multiple ? files : [files[0]])
            return true
        } isTargeted: { isTargeted = $0 }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = types + (multiple ? [.folder] : [])
        panel.allowsMultipleSelection = multiple
        panel.canChooseDirectories = multiple
        guard panel.runModal() == .OK else { return }
        let files = ImageLoader.files(from: panel.urls, matching: accepts)
        if !files.isEmpty { onURLs(files) }
    }
}

/// Classic transparency pattern, drawn in display space.
struct Checkerboard: View {
    var cell: CGFloat = 8

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.96)))
            let cols = Int(ceil(size.width / cell)), rows = Int(ceil(size.height / cell))
            var path = Path()
            for r in 0..<rows {
                for c in 0..<cols where (r + c).isMultiple(of: 2) {
                    path.addRect(CGRect(x: CGFloat(c) * cell, y: CGFloat(r) * cell, width: cell, height: cell))
                }
            }
            ctx.fill(path, with: .color(Color(white: 0.86)))
        }
    }
}

/// Small confirmation shown after saving, with a shortcut to Finder.
struct SavedToast: ViewModifier {
    @Binding var url: URL?

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            if let url {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                    Button("Show") { Output.reveal([url]) }
                        .buttonStyle(.link)
                }
                .font(.callout)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
                .padding(.bottom, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: url) {
                    try? await Task.sleep(for: .seconds(4))
                    withAnimation { self.url = nil }
                }
            }
        }
        .animation(.spring(duration: 0.3), value: url)
    }
}

extension View {
    func savedToast(_ url: Binding<URL?>) -> some View { modifier(SavedToast(url: url)) }
}
