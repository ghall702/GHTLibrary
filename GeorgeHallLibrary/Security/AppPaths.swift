import Foundation

/// On-disk locations. Everything under `root` is excluded from backups, and
/// the two data folders carry the `.noindex` suffix so Spotlight skips them.
/// Only ciphertext is ever written here.
enum AppPaths {
    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(AppConfig.bundleID, isDirectory: true)
    }

    /// Encrypted books: `<random uuid>.ghl`, no title, no `.pdf`/`.epub`.
    static var books: URL { root.appendingPathComponent("books.noindex", isDirectory: true) }

    /// Encrypted app state (catalogue, offline index, progress, event queue).
    static var store: URL { root.appendingPathComponent("store.noindex", isDirectory: true) }

    static func prepare() {
        let fm = FileManager.default
        for dir in [root, books, store] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            excludeFromBackup(dir)
        }
        // Belt and braces for older Spotlight behaviour.
        for dir in [books, store] {
            let marker = dir.appendingPathComponent(".metadata_never_index")
            if !fm.fileExists(atPath: marker.path) {
                fm.createFile(atPath: marker.path, contents: Data())
            }
        }
    }

    static func excludeFromBackup(_ url: URL) {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}
