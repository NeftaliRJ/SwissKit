import AppKit

/// Results go to ~/Downloads/SwissKit/<date>/ by default, like the original app.
enum Output {
    static let folderKey = "outputFolder"
    static let byDateKey = "outputByDate"

    static var defaultFolder: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].appendingPathComponent("SwissKit")
    }

    static var baseFolder: URL {
        if let path = UserDefaults.standard.string(forKey: folderKey), !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        return defaultFolder
    }

    static func folder() throws -> URL {
        var url = baseFolder
        if UserDefaults.standard.object(forKey: byDateKey) as? Bool ?? true {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            url.appendPathComponent(formatter.string(from: .now))
        }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static let lock = NSLock()
    private static var reserved = Set<String>()

    /// Returns a free file URL ("foto.png", "foto 2.png", …). Safe to call concurrently.
    static func uniqueURL(name: String, ext: String) throws -> URL {
        let dir = try folder()
        lock.lock(); defer { lock.unlock() }
        var index = 1
        while true {
            let candidate = dir.appendingPathComponent(index == 1 ? name : "\(name) \(index)").appendingPathExtension(ext)
            if !FileManager.default.fileExists(atPath: candidate.path), !reserved.contains(candidate.path) {
                reserved.insert(candidate.path)
                return candidate
            }
            index += 1
        }
    }

    static func reveal(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    static func fileSize(_ url: URL) -> Int64 {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
    }

    static func formatSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
