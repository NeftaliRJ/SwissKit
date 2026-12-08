import Foundation
import Observation

/// Turns an input file into a saved output file.
typealias BatchProcessor = @Sendable (URL) throws -> BatchResult

enum BatchResult: Sendable {
    case saved(URL)
    /// Nothing worth saving (e.g. compression didn't shrink the file).
    case skipped(String)
}

struct BatchItem: Identifiable {
    enum Status {
        case pending, working
        case done(URL, Int64)
        case skipped(String)
        case failed(String)
    }

    let id = UUID()
    let url: URL
    let size: Int64
    var status: Status = .pending

    var name: String { url.lastPathComponent }
}

@Observable
final class BatchQueue {
    var items: [BatchItem] = []
    var isRunning = false
    var progress: Double = 0

    var outputs: [URL] {
        items.compactMap { if case .done(let url, _) = $0.status { url } else { nil } }
    }

    var isFinished: Bool { !isRunning && !outputs.isEmpty }

    func add(_ urls: [URL]) {
        let known = Set(items.map(\.url))
        let new = ImageLoader.imageURLs(from: urls).filter { !known.contains($0) }
        items += new.map { BatchItem(url: $0, size: Output.fileSize($0)) }
        resetStatus()
    }

    func remove(_ ids: Set<BatchItem.ID>) {
        items.removeAll { ids.contains($0.id) }
    }

    func clear() {
        items.removeAll()
        progress = 0
    }

    func resetStatus() {
        guard !isRunning else { return }
        for i in items.indices { items[i].status = .pending }
        progress = 0
    }

    @MainActor
    func run(_ process: @escaping BatchProcessor) async {
        guard !isRunning, !items.isEmpty else { return }
        resetStatus()
        isRunning = true
        defer { isRunning = false }

        let jobs = items.map { ($0.id, $0.url) }
        let limit = max(2, ProcessInfo.processInfo.activeProcessorCount / 2)
        var completed = 0

        await withTaskGroup(of: (UUID, BatchItem.Status).self) { group in
            var iterator = jobs.makeIterator()

            func enqueue() {
                guard let (id, url) = iterator.next() else { return }
                setStatus(id, .working)
                group.addTask {
                    do {
                        switch try process(url) {
                        case .saved(let out): return (id, .done(out, Output.fileSize(out)))
                        case .skipped(let reason): return (id, .skipped(reason))
                        }
                    } catch {
                        return (id, .failed(error.localizedDescription))
                    }
                }
            }

            for _ in 0..<limit { enqueue() }
            for await (id, status) in group {
                setStatus(id, status)
                completed += 1
                progress = Double(completed) / Double(jobs.count)
                enqueue()
            }
        }
    }

    private func setStatus(_ id: UUID, _ status: BatchItem.Status) {
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].status = status }
    }
}
