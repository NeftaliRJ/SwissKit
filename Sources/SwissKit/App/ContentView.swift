import SwiftUI

/// What the sidebar lists: the favorites, or one tool group.
enum SidebarScope: Hashable, Identifiable {
    case favorites
    case category(ToolCategory)

    static var all: [SidebarScope] { [.favorites] + ToolCategory.allCases.map(SidebarScope.category) }

    var id: String { rawValue }

    var rawValue: String {
        switch self {
        case .favorites: "favorites"
        case .category(let c): c.rawValue
        }
    }

    init(rawValue: String) {
        self = ToolCategory(rawValue: rawValue).map(SidebarScope.category) ?? .favorites
    }

    var title: String {
        switch self {
        case .favorites: String(localized: "Favorites")
        case .category(let c): c.title
        }
    }

    var symbol: String {
        switch self {
        case .favorites: "star"
        case .category(let c): c.symbol
        }
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 300)
        } detail: {
            if let tool = model.selectedTool {
                ToolView(tool: tool)
                    .id(tool)
                    .navigationTitle(tool.title)
                    .navigationSubtitle(tool.category.title)
                    .toolbar {
                        ToolbarItem(placement: .navigation) {
                            Button { model.toggleFavorite(tool) } label: {
                                Label("Favorite", systemImage: model.isFavorite(tool) ? "star.fill" : "star")
                            }
                            .foregroundStyle(model.isFavorite(tool) ? Color.yellow : Color.secondary)
                            .help(model.isFavorite(tool) ? "Remove from Favorites (⌘D)" : "Add to Favorites (⌘D)")
                        }
                    }
            } else {
                ContentUnavailableView("Choose a Tool", systemImage: "photo.stack")
            }
        }
        .onAppear {
            model.openMainWindow = { [openWindow] in openWindow(id: "main") }
        }
    }
}

/// Tool list with a tab strip on top: Favorites and one tab per group.
struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("sidebarScope") private var scopeRaw = ""
    @State private var search = ""

    private var scope: SidebarScope {
        if !scopeRaw.isEmpty { return SidebarScope(rawValue: scopeRaw) }
        return model.favorites.isEmpty ? .category(model.selectedTool?.category ?? .images) : .favorites
    }

    var body: some View {
        @Bindable var model = model
        return List(selection: $model.selectedTool) {
            if !search.isEmpty {
                ForEach(matches) { row($0) }
            } else {
                switch scope {
                case .favorites:
                    Section("Favorites") {
                        ForEach(Array(model.favorites.enumerated()), id: \.element) { index, tool in
                            row(tool, shortcut: index < 9 ? "⌘\(index + 1)" : nil)
                        }
                        .onMove { model.moveFavorites(from: $0, to: $1) }
                    }
                case .category(let category):
                    ForEach(category.sections) { section in
                        Section(category.sections.count > 1 ? section.title : category.title) {
                            ForEach(section.tools) { row($0) }
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { scopeBar }
        .searchable(text: $search, placement: .sidebar, prompt: "Search")
        .onChange(of: model.selectedTool) { revealSelectedTool() }
        .overlay {
            if !search.isEmpty && matches.isEmpty {
                ContentUnavailableView.search(text: search)
            } else if search.isEmpty && scope == .favorites && model.favorites.isEmpty {
                ContentUnavailableView {
                    Label("No Favorites", systemImage: "star")
                } description: {
                    Text("Mark tools with ★ or ⌘D to keep them here and on ⌘1…⌘9.")
                }
            }
        }
    }

    /// Xcode-style tab strip to switch between favorites and tool groups.
    private var scopeBar: some View {
        HStack(spacing: 2) {
            ForEach(SidebarScope.all) { item in
                let selected = item == scope
                Button { scopeRaw = item.rawValue } label: {
                    Image(systemName: selected && item == .favorites ? "star.fill" : item.symbol)
                        .font(.system(size: 14, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(selected ? Color.accentColor.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(item.title)
                .accessibilityLabel(item.title)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func row(_ tool: Tool, shortcut: String? = nil) -> some View {
        HStack {
            Label(tool.title, systemImage: tool.symbol)
            if let shortcut {
                Spacer()
                Text(shortcut)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .tag(tool)
            .contextMenu {
                Button(model.isFavorite(tool) ? "Remove from Favorites" : "Add to Favorites",
                       systemImage: model.isFavorite(tool) ? "star.slash" : "star") { model.toggleFavorite(tool) }
            }
    }

    private var matches: [Tool] {
        let q = search.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return Tool.allCases.filter {
            "\($0.title) \($0.keywords) \($0.category.title)"
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(q)
        }
    }

    /// When a tool is opened from elsewhere (menu, launcher, ⌘1…9), show the group that contains it.
    private func revealSelectedTool() {
        guard let tool = model.selectedTool, search.isEmpty else { return }
        switch scope {
        case .favorites where model.isFavorite(tool): return
        case .category(let c) where c == tool.category: return
        default: scopeRaw = SidebarScope.category(tool.category).rawValue
        }
    }
}
