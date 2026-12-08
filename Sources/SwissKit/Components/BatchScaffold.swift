import SwiftUI

/// Extra text for a batch row (e.g. metadata summary). Runs off the main thread.
typealias RowDetail = (URL) -> String?

/// Shared shell for batch tools: file list, options inspector and a single primary action.
struct BatchScaffold<Options: View>: View {
    @Environment(AppModel.self) private var model

    let tool: Tool
    var actionTitle: LocalizedStringKey
    var makeProcessor: () -> BatchProcessor
    /// Runs off the main thread, once per row.
    var rowDetail: RowDetail? = nil
    @ViewBuilder var options: () -> Options

    @State private var selection = Set<BatchItem.ID>()
    @State private var showInspector = true
    @State private var isTargeted = false

    private var queue: BatchQueue { model.batch }

    var body: some View {
        Group {
            if queue.items.isEmpty {
                DropZone(multiple: true, symbol: tool.symbol) { queue.add($0) }
            } else {
                list
                    .toolbar { toolbar }
                    .inspector(isPresented: $showInspector) {
                        Form { options() }
                            .formStyle(.grouped)
                            .disabled(queue.isRunning)
                            .inspectorColumnWidth(min: 240, ideal: 260, max: 320)
                    }
            }
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(queue.items) { item in
                    BatchRow(item: item, detailProvider: rowDetail)
                        .contextMenu {
                            Button("Show Original in Finder") { Output.reveal([item.url]) }
                            if case .done(let out, _) = item.status {
                                Button("Show Result in Finder") { Output.reveal([out]) }
                            }
                            Divider()
                            Button("Remove from List") { queue.remove(selection.contains(item.id) ? selection : [item.id]) }
                        }
                }
                .onDelete { offsets in queue.remove(Set(offsets.map { queue.items[$0].id })) }
            }
            .onDeleteCommand { queue.remove(selection); selection.removeAll() }
            .dropDestination(for: URL.self) { urls, _ in
                queue.add(urls)
                return true
            } isTargeted: { isTargeted = $0 }
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2).padding(4)
                }
            }

            footer
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if queue.isRunning {
                ProgressView(value: queue.progress).frame(maxWidth: 220)
            } else {
                Text(summary).foregroundStyle(.secondary)
            }
            Spacer()
            if queue.isFinished {
                Button("Show in Finder") { Output.reveal(queue.outputs) }
            }
            Button {
                let processor = makeProcessor()
                Task { await queue.run(processor) }
            } label: {
                Text(actionTitle).frame(minWidth: 90)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(queue.isRunning)
        }
        .controlSize(.large)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var summary: String {
        let count = queue.items.count
        let total = queue.items.reduce(0) { $0 + $1.size }
        let base = (count == 1 ? String(localized: "1 image") : String(localized: "\(count) images")) + " · \(Output.formatSize(total))"
        let done = queue.items.compactMap { if case .done(_, let s) = $0.status { s } else { nil } }
        guard queue.isFinished, !done.isEmpty else { return base }
        return "\(base) → \(Output.formatSize(done.reduce(0, +)))"
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button(action: addFiles) { Label("Add", systemImage: "plus") }
                .help("Add Images")
            Button { queue.clear(); selection.removeAll() } label: { Label("Clear", systemImage: "trash") }
                .help("Clear List")
                .disabled(queue.isRunning)
            Button { showInspector.toggle() } label: { Label("Options", systemImage: "sidebar.trailing") }
        }
    }

    private func addFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .folder]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        if panel.runModal() == .OK { queue.add(panel.urls) }
    }
}

private struct BatchRow: View {
    let item: BatchItem
    let detailProvider: RowDetail?

    @State private var thumbnail: CGImage?
    @State private var detail: String?

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 1).resizable().scaledToFill()
                } else {
                    Color.secondary.opacity(0.1)
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                Text(detail ?? Output.formatSize(item.size))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()
            status
        }
        .padding(.vertical, 2)
        .task(id: item.url) {
            let url = item.url
            // Row-detail closures are pure functions of the URL (e.g. reading metadata), safe off the main thread.
            nonisolated(unsafe) let provider = detailProvider
            async let thumb = Task.detached(priority: .utility) { ImageLoader.thumbnail(at: url, maxPixel: 120) }.value
            async let info = Task.detached(priority: .utility) { provider?(url) }.value
            (thumbnail, detail) = await (thumb, info)
        }
    }

    @ViewBuilder
    private var status: some View {
        switch item.status {
        case .pending:
            EmptyView()
        case .working:
            ProgressView().controlSize(.small)
        case .done(_, let size):
            HStack(spacing: 6) {
                Text(delta(size)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        case .skipped(let reason):
            Label(reason, systemImage: "minus.circle.fill")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .failed(let message):
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .help(message)
        }
    }

    private func delta(_ size: Int64) -> String {
        guard item.size > 0 else { return Output.formatSize(size) }
        let pct = Int((Double(size) / Double(item.size) - 1) * 100)
        return "\(Output.formatSize(size)) (\(pct > 0 ? "+" : "")\(pct)%)"
    }
}
