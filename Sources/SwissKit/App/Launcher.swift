import AppKit
import Carbon.HIToolbox
import SwiftUI

// MARK: - Global shortcut

enum HotKeyCombo: String, CaseIterable, Identifiable {
    case controlOptionSpace, optionSpace, commandShiftSpace, off

    static let storageKey = "launcherHotKey"
    static var saved: HotKeyCombo {
        UserDefaults.standard.string(forKey: storageKey).flatMap(HotKeyCombo.init(rawValue:)) ?? .controlOptionSpace
    }

    var id: String { rawValue }

    var label: String {
        switch self {
        case .controlOptionSpace: String(localized: "⌃⌥Space")
        case .optionSpace: String(localized: "⌥Space")
        case .commandShiftSpace: String(localized: "⇧⌘Space")
        case .off: String(localized: "Off")
        }
    }

    fileprivate var carbonModifiers: UInt32? {
        switch self {
        case .controlOptionSpace: UInt32(controlKey | optionKey)
        case .optionSpace: UInt32(optionKey)
        case .commandShiftSpace: UInt32(cmdKey | shiftKey)
        case .off: nil
        }
    }
}

/// System-wide shortcut via Carbon: works from any app without Accessibility permission.
final class HotKey {
    static let shared = HotKey()
    var action: (() -> Void)?
    private var ref: EventHotKeyRef?
    private var handlerInstalled = false

    /// Returns false when the system refused the shortcut (e.g. another app already owns it).
    @discardableResult
    func register(_ combo: HotKeyCombo) -> Bool {
        if let ref { UnregisterEventHotKey(ref); self.ref = nil }
        guard let modifiers = combo.carbonModifiers else { return true }
        installHandler()
        let id = EventHotKeyID(signature: OSType(0x5442_4F58), id: 1) // 'TBOX'
        return RegisterEventHotKey(UInt32(kVK_Space), modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr
    }

    private func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { HotKey.shared.action?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

// MARK: - Panel

private final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_: Any?) { LauncherController.shared.hide() }
}

/// Spotlight-like floating panel: favorites first, type to search, ↩ or ⌘1…9 to open.
@MainActor
final class LauncherController {
    static let shared = LauncherController()
    private var panel: NSPanel?

    func toggle() {
        if panel?.isVisible == true { hide() } else { show() }
    }

    func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        // Rebuild the content so the search starts empty and favorites are current.
        panel.contentView = NSHostingView(rootView: LauncherView(model: .shared, onOpen: open, onClose: hide))
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameTopLeftPoint(NSPoint(x: f.midX - panel.frame.width / 2, y: f.maxY - f.height * 0.18))
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() { panel?.orderOut(nil) }

    private func open(_ tool: Tool) {
        hide()
        AppModel.shared.show(tool)
    }

    private func makePanel() -> NSPanel {
        let panel = LauncherPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 420),
                                  styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { _ in
            MainActor.assumeIsolated { LauncherController.shared.hide() }
        }
        return panel
    }
}

// MARK: - Launcher view

struct LauncherView: View {
    let model: AppModel
    let onOpen: (Tool) -> Void
    let onClose: () -> Void

    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var focused: Bool

    private var results: [Tool] {
        guard !query.isEmpty else { return model.orderedTools }
        let q = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return model.orderedTools.filter {
            "\($0.title) \($0.keywords) \($0.category.title)"
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Open a Tool", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20))
                    .focused($focused)
                    .onSubmit { openHighlighted() }
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            .padding(.bottom, 14)

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if query.isEmpty, !model.favorites.isEmpty {
                            header("Favorites")
                        }
                        ForEach(Array(results.enumerated()), id: \.element) { index, tool in
                            if query.isEmpty, index == model.favorites.count, !model.favorites.isEmpty {
                                header("All Tools")
                            }
                            row(tool, index: index).id(tool)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: highlighted) {
                    if results.indices.contains(highlighted) { proxy.scrollTo(results[highlighted]) }
                }
            }
        }
        .frame(width: 560, height: 420)
        .background(.regularMaterial)
        .onAppear { focused = true }
        .onChange(of: query) { highlighted = 0 }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.escape) { onClose(); return .handled }
        .onKeyPress { press in
            // ⌘1…⌘9 open the n-th result (favorites first).
            guard press.modifiers.contains(.command), let n = Int(press.characters), (1...9).contains(n),
                  results.indices.contains(n - 1) else { return .ignored }
            onOpen(results[n - 1])
            return .handled
        }
    }

    private func header(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 2)
    }

    private func row(_ tool: Tool, index: Int) -> some View {
        let isHighlighted = index == highlighted
        return Button { onOpen(tool) } label: {
            HStack(spacing: 12) {
                Image(systemName: tool.symbol)
                    .font(.system(size: 16))
                    .frame(width: 24)
                    .foregroundStyle(isHighlighted ? Color.white : Color.accentColor)
                Text(tool.title)
                    .font(.system(size: 14, weight: .medium))
                Text(tool.category.title)
                    .font(.system(size: 12))
                    .foregroundStyle(isHighlighted ? Color.white.opacity(0.75) : Color.secondary)
                Spacer()
                if model.isFavorite(tool) {
                    Image(systemName: "star.fill").font(.system(size: 10))
                        .foregroundStyle(isHighlighted ? Color.white : Color.yellow)
                }
                if index < 9 {
                    Text("⌘\(index + 1)")
                        .font(.system(size: 12, design: .rounded).monospacedDigit())
                        .foregroundStyle(isHighlighted ? Color.white.opacity(0.8) : Color.secondary)
                }
            }
            .foregroundStyle(isHighlighted ? Color.white : Color.primary)
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(isHighlighted ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { highlighted = index } }
    }

    private func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        highlighted = (highlighted + delta + results.count) % results.count
    }

    private func openHighlighted() {
        if results.indices.contains(highlighted) { onOpen(results[highlighted]) }
    }
}
