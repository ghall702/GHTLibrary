import Foundation
import Security

enum KeychainError: Error {
    case status(OSStatus)
}

/// Generic-password Keychain items, kept on this Mac only
/// (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, never synchronised).
///
/// The data-protection Keychain is used when the app is signed with a team
/// (the normal case). A build without a provisioning profile cannot use it,
/// so the app falls back to the app's own login-keychain items, which are
/// also local to this Mac.
struct Keychain {
    let service: String

    static let tokens = Keychain(service: AppConfig.bundleID + ".session")
    static let bookKeys = Keychain(service: AppConfig.bundleID + ".bookkeys")
    static let store = Keychain(service: AppConfig.bundleID + ".store")

    private static let useDataProtection: Bool = {
        let probe: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: AppConfig.bundleID + ".probe",
            kSecAttrAccount as String: "probe",
            kSecUseDataProtectionKeychain as String: true,
            kSecValueData as String: Data([1]),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        SecItemDelete(probe as CFDictionary)
        let status = SecItemAdd(probe as CFDictionary, nil)
        SecItemDelete(probe as CFDictionary)
        return status == errSecSuccess
    }()

    private func query(_ account: String?) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        if let account { q[kSecAttrAccount as String] = account }
        if Keychain.useDataProtection { q[kSecUseDataProtectionKeychain as String] = true }
        return q
    }

    func set(_ data: Data, for account: String) throws {
        var q = query(account)
        SecItemDelete(q as CFDictionary)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        q[kSecAttrSynchronizable as String] = false
        let status = SecItemAdd(q as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError.status(status) }
    }

    func get(_ account: String) -> Data? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }

    /// Deletes every item for this service. The file-based keychain deletes
    /// one match per call, so loop until nothing is left.
    func deleteAll() {
        let q = query(nil)
        for _ in 0..<10_000 where SecItemDelete(q as CFDictionary) == errSecSuccess {}
    }
}
