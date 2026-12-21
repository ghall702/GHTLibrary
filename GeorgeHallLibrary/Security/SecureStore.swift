import CryptoKit
import Foundation

/// Small encrypted key-value store for app state (catalogue cache, offline
/// index, reading progress, queued reading events).
///
/// Each value is JSON sealed with AES-GCM under a random master key that
/// lives only in the Keychain. File names are hashes, so they reveal nothing.
/// Wiping deletes the files and the master key.
final class SecureStore: @unchecked Sendable {
    static let shared = SecureStore()

    private let lock = NSLock()
    private var cachedKey: SymmetricKey?

    private func masterKey() -> SymmetricKey {
        if let key = cachedKey { return key }
        if let data = Keychain.store.get("master"), data.count == 32 {
            let key = SymmetricKey(data: data)
            cachedKey = key
            return key
        }
        let key = SymmetricKey(size: .bits256)
        let raw = key.withUnsafeBytes { Data($0) }
        try? Keychain.store.set(raw, for: "master")
        cachedKey = key
        return key
    }

    private func fileURL(_ name: String) -> URL {
        let digest = SHA256.hash(data: Data(name.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return AppPaths.store.appendingPathComponent(String(hex.prefix(40)) + ".bin")
    }

    func save<T: Encodable>(_ value: T, as name: String) {
        lock.lock(); defer { lock.unlock() }
        do {
            let json = try JSONEncoder().encode(value)
            let box = try AES.GCM.seal(json, using: masterKey(), authenticating: Data(name.utf8))
            guard let combined = box.combined else { return }
            try combined.write(to: fileURL(name), options: [.atomic])
        } catch {
            // Never log the value itself.
        }
    }

    func load<T: Decodable>(_ type: T.Type, name: String) -> T? {
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL(name)),
              let box = try? AES.GCM.SealedBox(combined: data),
              let json = try? AES.GCM.open(box, using: masterKey(), authenticating: Data(name.utf8))
        else { return nil }
        return try? JSONDecoder().decode(T.self, from: json)
    }

    func remove(_ name: String) {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL(name))
    }

    func wipeAll() {
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(at: AppPaths.store, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension == "bin" {
                try? fm.removeItem(at: file)
            }
        }
        Keychain.store.delete("master")
        cachedKey = nil
    }
}
