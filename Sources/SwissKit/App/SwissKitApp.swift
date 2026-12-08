import SwiftUI

@main
struct SwissKitApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel.shared
    @AppStorage("menuBarIcon") private var showMenuBarIcon = true

    var body: some Scene {
        Window("SwissKit", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 860, minHeight: 560)
        }
        .defaultSize(width: 1180, height: 760)
        .windowToolbarStyle(.unified)
        .commands {
            ToolCommands(model: model)
            CommandGroup(after: .newItem) {
                Button("Open Output Folder") {
                    if let url = try? Output.folder() { NSWorkspace.shared.open(url) }
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra("SwissKit", systemImage: "photo.stack", isInserted: $showMenuBarIcon) {
            MenuBarContent()
                .environment(model)
        }

        Settings {
            SettingsView()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_: Notification) {
        HotKey.shared.action = { LauncherController.shared.toggle() }
        HotKey.shared.register(HotKeyCombo.saved)
    }

    /// Stays alive with the window closed, so the launcher and the menu bar keep working.
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { AppModel.shared.openMainWindow?() }
        return true
    }
}

struct ToolCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandMenu("Tools") {
            Button("Quick Launcher") { LauncherController.shared.show() }
                .keyboardShortcut("k")
            Divider()
            // ⌘1…⌘9 follow the sidebar order, so favorites get the first shortcuts.
            ForEach(Array(model.orderedTools.enumerated()), id: \.element) { index, tool in
                let button = Button(tool.title) { model.selectedTool = tool }
                if index < 9 {
                    button.keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                } else {
                    button
                }
            }
            Divider()
            if let tool = model.selectedTool {
                Button(model.isFavorite(tool) ? "Remove from Favorites" : "Add to Favorites") { model.toggleFavorite(tool) }
                    .keyboardShortcut("d")
            }
        }
    }
}

/// Menu in the macOS menu bar: favorites first, then every group.
struct MenuBarContent: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.favorites.isEmpty {
            Section("Favorites") {
                ForEach(model.favorites) { tool in
                    Button { model.show(tool) } label: { Label(tool.title, systemImage: tool.symbol) }
                }
            }
        }
        Section {
            ForEach(ToolCategory.allCases) { category in
                Menu {
                    ForEach(category.tools) { tool in
                        Button { model.show(tool) } label: { Label(tool.title, systemImage: tool.symbol) }
                    }
                } label: {
                    Label(category.title, systemImage: category.symbol)
                }
            }
        }
        Divider()
        Button("Quick Launcher…") { LauncherController.shared.show() }
        Button("Open SwissKit") {
            model.openMainWindow?()
            NSApp.activate(ignoringOtherApps: true)
        }
        Divider()
        Button("Quit SwissKit") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

struct ToolView: View {
    let tool: Tool

    var body: some View {
        switch tool {
        case .optimize: OptimizeTool()
        case .markdownPDF: MarkdownTool()
        case .beautify: BeautifyTool()
        case .annotate: AnnotateTool()
        case .redact: RedactTool(detectsFaces: false)
        case .faces: RedactTool(detectsFaces: true)
        case .removeBackground: RemoveBackgroundTool()
        case .colorPicker: ColorPickerTool()
        case .convert: ConvertTool()
        case .compress: CompressTool()
        case .resize: ResizeTool()
        case .rotate: RotateTool()
        case .metadata: MetadataTool()
        }
    }
}

struct SettingsView: View {
    @AppStorage(Output.folderKey) private var folder = ""
    @AppStorage(Output.byDateKey) private var byDate = true
    @AppStorage(HotKeyCombo.storageKey) private var hotKey = HotKeyCombo.controlOptionSpace
    @AppStorage("menuBarIcon") private var showMenuBarIcon = true

    var body: some View {
        Form {
            Section {
                LabeledContent("Save to") {
                    HStack {
                        Text(Output.baseFolder.path(percentEncoded: false).replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Change…", action: choose)
                    }
                }
                Toggle("Organize by date", isOn: $byDate)
                if !folder.isEmpty {
                    Button("Reset Folder") { folder = "" }
                }
            }
            Section {
                Picker("Quick Launcher", selection: $hotKey) {
                    ForEach(HotKeyCombo.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Show icon in the menu bar", isOn: $showMenuBarIcon)
            } footer: {
                Text("The launcher opens your favorites from any app.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize()
        .onChange(of: hotKey) { HotKey.shared.register(hotKey) }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }
}
