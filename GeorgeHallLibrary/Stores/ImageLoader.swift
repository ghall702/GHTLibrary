import AppKit
import Foundation

/// Loads cover images into memory only (no disk cache), so one person's
/// covers are never left behind for another. Cleared on sign-out.
@MainActor
final class ImageLoader {
    static let shared = ImageLoader()

    private let cache = NSCache<NSString, NSImage>()
    private var inFlight: [String: Task<NSImage?, Never>] = [:]

    init() {
        cache.countLimit = 600
    }

    func image(for url: URL) async -> NSImage? {
        await image(key: url.absoluteString) {
            guard let result = try? await HTTP.data(for: URLRequest(url: url)),
                  (200..<300).contains(result.1.statusCode)
            else { return nil }
            return NSImage(data: result.0)
        }
    }

    /// Full-size cover via `POST /books/{id}/cover` (a five-minute link).
    func fullCover(bookID: String, api: APIClient) async -> NSImage? {
        await image(key: "full:" + bookID) {
            guard let link = try? await api.coverLink(bookID),
                  let result = try? await HTTP.data(for: URLRequest(url: link.url)),
                  (200..<300).contains(result.1.statusCode)
            else { return nil }
            return NSImage(data: result.0)
        }
    }

    private func image(key: String, load: @escaping () async -> NSImage?) async -> NSImage? {
        if let hit = cache.object(forKey: key as NSString) { return hit }
        if let running = inFlight[key] { return await running.value }
        let task = Task { await load() }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        if let image { cache.setObject(image, forKey: key as NSString) }
        return image
    }

    func clear() {
        cache.removeAllObjects()
        inFlight.values.forEach { $0.cancel() }
        inFlight = [:]
    }
}
