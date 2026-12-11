import Foundation
import Security

/// Device credentials live in the Keychain — the secret is the only thing
/// standing between someone and this user's questions, so UserDefaults
/// (plain-text, backed up, readable from a file dump) isn't good enough.
enum DeviceStore {
    private static let service = "com.chitrakshmalik.nudge"
    private static let account = "device"

    static func load() -> Device? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let device = try? JSONDecoder().decode(Device.self, from: data)
        else { return nil }

        return device
    }

    static func save(_ device: Device) {
        guard let data = try? JSONEncoder().encode(device) else { return }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]

        // Upsert: try update first, fall back to add.
        let update: [String: Any] = [kSecValueData as String: data]
        if SecItemUpdate(query as CFDictionary, update as CFDictionary) == errSecItemNotFound {
            var insert = query
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(insert as CFDictionary, nil)
        }
    }

    static func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// The server the app talks to. Defaults to the hosted deployment so a fresh
/// install works with no setup; point it at localhost for local development.
enum ServerSettings {
    private static let key = "nudge.serverURL"
    /// The hosted server. Override in Settings to point at a local dev server.
    static let fallback = "https://nudge-production-80eca261.up.railway.app"

    static var url: String {
        get { UserDefaults.standard.string(forKey: key) ?? fallback }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}
