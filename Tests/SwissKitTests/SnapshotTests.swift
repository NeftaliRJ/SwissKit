import AppKit
import PDFKit
import SwiftUI
import Testing
@testable import SwissKit

/// Opt-in UI snapshots (no screen-recording permission needed):
/// SNAPSHOT_DIR=/tmp/shots scripts/test.sh -c release --filter snapshot
private let sample = """
# Quarterly Report

Summary of **results** with `inline code` and a [link](https://example.com).

| Month | Sales |
|-------|------:|
| January | 1,200 |
| February | 1,480 |

- [x] Close the quarter
- [ ] Prepare the presentation

> Note: everything is processed locally.
"""

@Test @MainActor func snapshotMarkdown() async throws {
    guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { return }
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    for (name, appearance, text) in [("empty-light", NSAppearance.Name.aqua, ""), ("empty-dark", .darkAqua, ""),
                                     ("text-light", .aqua, sample), ("text-dark", .darkAqua, sample)] {
        let model = AppModel()
        model.selectedTool = .markdownPDF
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.toolbarStyle = .unified
        let root = text.isEmpty
            ? AnyView(ContentView().environment(model))
            : AnyView(NavigationSplitView { List { Text("Sidebar") } } detail: { MarkdownTool(initialText: text) }.environment(model))
        window.contentView = NSHostingView(rootView: root.frame(width: 1180, height: 760))
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.orderFrontRegardless()
        try await Task.sleep(for: .seconds(2.5))
        let view = window.contentView!.superview!
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/markdown-\(name).png"))
        window.close()
    }
}

@Test @MainActor func snapshotMarkdownPDF() async throws {
    guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { return }
    for style in MarkdownStyle.allCases {
        let html = MarkdownRenderer.page(sample, style: style, baseURL: nil, allowRemote: false, forPrint: true)
        let data = try await PDFExporter.pdf(html: html, paper: .a4, allowRemote: false)
        let page = try #require(PDFDocument(data: data)?.page(at: 0))
        let image = page.thumbnail(of: CGSize(width: 1190, height: 1684), for: .mediaBox)
        let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/pdf-\(style.rawValue).png"))
    }
}

@MainActor
private func snapshot<V: View>(_ view: V, size: CGSize, name: String, dark: Bool = false, dir: String) async throws {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    window.contentView = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
    window.orderFrontRegardless()
    try await Task.sleep(for: .seconds(2))
    let v = window.contentView!.superview!
    let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
    v.cacheDisplay(in: v.bounds, to: rep)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    window.close()
}

@Test @MainActor func snapshotNavigation() async throws {
    guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { return }
    let model = AppModel()
    for t in [Tool.optimize, .markdownPDF, .annotate] where !model.isFavorite(t) { model.toggleFavorite(t) }
    model.selectedTool = .optimize
    UserDefaults.standard.set("favorites", forKey: "sidebarScope")
    try await snapshot(ContentView().environment(model), size: CGSize(width: 1100, height: 700), name: "nav-favorites", dir: dir)
    UserDefaults.standard.set("images", forKey: "sidebarScope")
    try await snapshot(ContentView().environment(model), size: CGSize(width: 1100, height: 700), name: "nav-images", dir: dir)
    UserDefaults.standard.set("favorites", forKey: "sidebarScope")
    try await snapshot(SidebarView().environment(model), size: CGSize(width: 260, height: 420), name: "sidebar-favorites", dir: dir)
    UserDefaults.standard.set("images", forKey: "sidebarScope")
    try await snapshot(SidebarView().environment(model), size: CGSize(width: 260, height: 520), name: "sidebar-images", dir: dir)
    try await snapshot(SidebarView().environment(model), size: CGSize(width: 260, height: 520), name: "sidebar-images-dark", dark: true, dir: dir)
    try await snapshot(LauncherView(model: model, onOpen: { _ in }, onClose: {}), size: CGSize(width: 560, height: 420), name: "launcher", dir: dir)
    try await snapshot(LauncherView(model: model, onOpen: { _ in }, onClose: {}), size: CGSize(width: 560, height: 420), name: "launcher-dark", dark: true, dir: dir)
}

/// README screenshots: a sidebar plus one tool with sample content.
/// SNAPSHOT_DIR=/tmp/shots scripts/test.sh -c release --filter snapshotReadme
@Test @MainActor func snapshotReadme() async throws {
    guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { return }
    let iconURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Assets/AppIcon.png").standardized
    let html = MarkdownRenderer.page(sample, style: .clean, baseURL: nil, allowRemote: false, forPrint: true)
    let pdf = try await PDFExporter.pdf(html: html, paper: .a4, allowRemote: false)
    let page = try #require(PDFDocument(data: pdf)?.page(at: 0))
    let thumb = page.thumbnail(of: CGSize(width: 900, height: 560), for: .mediaBox)
    let doc = try #require(thumb.cgImage(forProposedRect: nil, context: nil, hints: nil)?.cropping(to: CGRect(x: 0, y: 0, width: 396, height: 300)))

    let shots: [(Tool, SourceImage?, Bool, String)] = [
        (.optimize, SourceImage(url: iconURL), false, "optimize"),
        (.beautify, SourceImage(cgImage: doc, name: "Report"), true, "beautify"),
        (.markdownPDF, nil, false, "markdown"),
    ]
    for (tool, image, dark, name) in shots {
        let model = AppModel()
        for t in [Tool.optimize, .markdownPDF, .beautify] where !model.isFavorite(t) { model.toggleFavorite(t) }
        UserDefaults.standard.set("images", forKey: "sidebarScope")
        model.selectedTool = tool
        model.editorImage = image
        let detail: AnyView = tool == .markdownPDF ? AnyView(MarkdownTool(initialText: sample)) : AnyView(ToolView(tool: tool))
        let view = HStack(spacing: 0) {
            SidebarView().frame(width: 240)
            Divider()
            NavigationStack { detail.navigationTitle(tool.title).navigationSubtitle(tool.category.title) }
        }
        .environment(model)
        try await snapshot(view, size: CGSize(width: 1280, height: 780), name: "readme-\(name)", dark: dark, dir: dir)
    }
}
