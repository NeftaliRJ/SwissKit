import AppKit
import Observation

/// An image loaded into an editor tool. It may come from a file or from the clipboard.
struct SourceImage: Identifiable {
    let id = UUID()
    let cgImage: CGImage
    let name: String
    var url: URL?

    var size: CGSize { cgImage.size }

    /// Preferred format when saving edits of this image.
    var format: ImageFormat {
        guard let url, let f = ImageFormat(url: url) else { return .png }
        return f
    }

    init(cgImage: CGImage, name: String, url: URL? = nil) {
        self.cgImage = cgImage
        self.name = name
        self.url = url
    }

    init?(url: URL) {
        guard let image = ImageLoader.cgImage(at: url) else { return nil }
        self.init(cgImage: image, name: url.deletingPathExtension().lastPathComponent, url: url)
    }

    static func fromPasteboard(_ pb: NSPasteboard = .general) -> SourceImage? {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = ImageLoader.imageURLs(from: urls).first {
            return SourceImage(url: url)
        }
        if let image = NSImage(pasteboard: pb), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return SourceImage(cgImage: cg, name: String(localized: "Pasted Image"))
        }
        return nil
    }
}

@Observable
final class AppModel {
    /// One model for the window, the menu bar extra and the global launcher.
    static let shared = AppModel()

    /// Set by the main window so AppKit code (launcher, menu bar) can bring it back after it was closed.
    @ObservationIgnored var openMainWindow: (() -> Void)?

    /// Brings the app forward on `tool`.
    func show(_ tool: Tool) {
        selectedTool = tool
        openMainWindow?()
        NSApp.activate(ignoringOtherApps: true)
    }

    var selectedTool: Tool? {
        didSet {
            guard oldValue != selectedTool else { return }
            batch.resetStatus()
            UserDefaults.standard.set(selectedTool?.rawValue, forKey: Self.lastToolKey)
        }
    }

    /// Pinned tools, in the user's order. Shown first in the sidebar and on ⌘1…⌘9.
    private(set) var favorites: [Tool] {
        didSet { UserDefaults.standard.set(favorites.map(\.rawValue), forKey: Self.favoritesKey) }
    }

    private static let favoritesKey = "favorites"
    private static let lastToolKey = "lastTool"

    init() {
        let saved = UserDefaults.standard.stringArray(forKey: Self.favoritesKey) ?? []
        favorites = saved.compactMap(Tool.init(rawValue:))
        let last = UserDefaults.standard.string(forKey: Self.lastToolKey).flatMap(Tool.init(rawValue:))
        selectedTool = last ?? favorites.first ?? .optimize
    }

    func isFavorite(_ tool: Tool) -> Bool { favorites.contains(tool) }

    func toggleFavorite(_ tool: Tool) {
        if let i = favorites.firstIndex(of: tool) { favorites.remove(at: i) } else { favorites.append(tool) }
    }

    func moveFavorites(from source: IndexSet, to destination: Int) {
        favorites.move(fromOffsets: source, toOffset: destination)
    }

    /// Favorites first, then the rest in catalog order.
    var orderedTools: [Tool] { favorites + Tool.allCases.filter { !favorites.contains($0) } }

    /// Shared across editor tools so an image can flow from one tool to the next.
    var editorImage: SourceImage?

    /// Shared across batch tools so the same set of files can be reused.
    let batch = BatchQueue()

    func open(_ image: SourceImage, in tool: Tool) {
        editorImage = image
        selectedTool = tool
    }
}
