import Foundation
import Security

/** Shares the existing Expo SecureStore entries so an upgrade keeps the same account. */
enum Keychain {
    static func query(_ key: String, service: String) -> [String: Any] {
        let bytes = Data(key.utf8)
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrGeneric as String: bytes, kSecAttrAccount as String: bytes]
    }
    static func read(_ key: String) throws -> String? {
        for service in ["app:no-auth", "app:auth", "app"] {
            var q = query(key, service: service); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
            var output: CFTypeRef?; let status = SecItemCopyMatching(q as CFDictionary, &output)
            if status == errSecItemNotFound { continue }
            guard status == errSecSuccess else { throw APIError(Int(status), "Saved credentials are unavailable. Unlock this device and try again.") }
            if let bytes = output as? Data { return String(data: bytes, encoding: .utf8) }
        }
        return nil
    }
    static func write(_ key: String, _ value: String?) throws {
        guard let value else { try remove(key); return }
        let q = query(key, service: "app:no-auth"), bytes = Data(value.utf8)
        let status = SecItemUpdate(q as CFDictionary, [kSecValueData as String: bytes] as CFDictionary)
        if status == errSecItemNotFound {
            var insert = q; insert[kSecValueData as String] = bytes; insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let added = SecItemAdd(insert as CFDictionary, nil); guard added == errSecSuccess else { throw APIError(Int(added), "Could not save credentials securely.") }
        } else if status != errSecSuccess { throw APIError(Int(status), "Could not update credentials securely.") }
    }
    static func remove(_ key: String) throws {
        for service in ["app:no-auth", "app:auth", "app"] {
            let status = SecItemDelete(query(key, service: service) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw APIError(Int(status), "Could not clear saved credentials.") }
        }
    }
    static func ensureInstallation() throws {
        let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(".imadeo-install")
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        if try read("imadeo.install.id") != nil { for key in NativeStorageKey.all { try remove(key) } }
        let id = UUID().uuidString; try write("imadeo.install.id", id); try Data(id.utf8).write(to: file, options: .atomic)
    }
}
extension Notification.Name {
    static let nativeSessionExpired = Notification.Name("imadeo.native.sessionExpired")
    static let nativeLibraryChanged = Notification.Name("imadeo.native.libraryChanged")
}
struct SecureCredentials: CredentialStorage {
    func read(_ key: String) throws -> String? { try Keychain.read(key) }
    func write(_ key: String, _ value: String?) throws { try Keychain.write(key, value) }
    func remove(_ key: String) throws { try Keychain.remove(key) }
}
