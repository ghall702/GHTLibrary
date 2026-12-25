import Foundation

/// Downloaded Copilot sheets: the pupil's own study sheets (not book
/// content), kept per account at `…/copilot/<user id>/<file id>.pdf` and
/// deleted on sign-out or when a different account signs in. This is the only
/// Copilot data kept on disk.
enum CopilotFileCache {
    static var root: URL { AppPaths.root.appendingPathComponent("copilot", isDirectory: true) }

    private static func safe(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = String(value.unicodeScalars.filter { allowed.contains($0) })
        return cleaned.isEmpty ? "unknown" : cleaned
    }

    static func folder(user: String) -> URL {
        root.appendingPathComponent(safe(user), isDirectory: true)
    }

    static func pdfURL(_ fileID: String, user: String) -> URL {
        folder(user: user).appendingPathComponent(safe(fileID) + ".pdf")
    }

    private static func metaURL(_ fileID: String, user: String) -> URL {
        folder(user: user).appendingPathComponent(safe(fileID) + ".json")
    }

    static func data(_ fileID: String, user: String) -> Data? {
        try? Data(contentsOf: pdfURL(fileID, user: user))
    }

    static func save(_ data: Data, for file: CopilotFile, user: String) {
        let fm = FileManager.default
        let dir = folder(user: user)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        AppPaths.excludeFromBackup(root)
        try? data.write(to: pdfURL(file.id, user: user), options: .atomic)
        if let meta = try? JSONEncoder().encode(file) {
            try? meta.write(to: metaURL(file.id, user: user), options: .atomic)
        }
    }

    static func remove(_ fileID: String, user: String) {
        try? FileManager.default.removeItem(at: pdfURL(fileID, user: user))
        try? FileManager.default.removeItem(at: metaURL(fileID, user: user))
    }

    /// Sheets already downloaded for one book, newest first.
    static func cachedFiles(bookID: String, user: String) -> [CopilotFile] {
        let dir = folder(user: user)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let files = names.filter { $0.hasSuffix(".json") }.compactMap { name -> CopilotFile? in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)),
                  let file = try? JSONDecoder().decode(CopilotFile.self, from: data),
                  file.bookID == nil || file.bookID == bookID,
                  FileManager.default.fileExists(atPath: pdfURL(file.id, user: user).path) else { return nil }
            return file
        }
        return files.sorted { ($0.createdAt ?? "") > ($1.createdAt ?? "") }
    }

    /// A copy named with the sheet's own file name, for sharing.
    static func namedCopy(of file: CopilotFile, user: String) -> URL? {
        guard let data = data(file.id, user: user) else { return nil }
        let dir = folder(user: user).appendingPathComponent("named", isDirectory: true)
            .appendingPathComponent(safe(file.id), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var name = file.filename.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        if !name.lowercased().hasSuffix(".pdf") { name += ".pdf" }
        let url = dir.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    static func wipeAll() {
        try? FileManager.default.removeItem(at: root)
    }

    /// Deletes every other account's sheets.
    static func keepOnly(user: String) {
        let keep = safe(user)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        for name in names where name != keep {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
        }
    }
}
