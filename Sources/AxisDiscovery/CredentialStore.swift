import Foundation
import Security

struct Credentials: Codable, Equatable {
    var username: String
    var password: String

    var isEmpty: Bool { username.isEmpty }
}

/// Device logins in the macOS Keychain: one default plus optional per-device overrides
/// (keyed by serial number so they survive IP changes).
enum CredentialStore {
    private static let service = "com.mo3he.axisdiscovery"
    private static let defaultAccount = "default"

    static func deviceKey(for device: Device) -> String {
        "device:" + (device.serial.isEmpty ? device.ip : device.serial.uppercased())
    }

    static var defaultCredentials: Credentials? {
        get { load(defaultAccount) }
        set { save(newValue, account: defaultAccount) }
    }

    static func deviceCredentials(for device: Device) -> Credentials? {
        load(deviceKey(for: device))
    }

    static func setDeviceCredentials(_ credentials: Credentials?, for device: Device) {
        save(credentials, account: deviceKey(for: device))
    }

    /// Per-device login first, then the default.
    static func credentials(for device: Device) -> Credentials? {
        deviceCredentials(for: device) ?? defaultCredentials
    }

    private static func baseQuery(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private static func load(_ account: String) -> Credentials? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let creds = try? JSONDecoder().decode(Credentials.self, from: data),
              !creds.isEmpty else { return nil }
        return creds
    }

    private static func save(_ credentials: Credentials?, account: String) {
        SecItemDelete(baseQuery(account) as CFDictionary)
        guard let credentials, !credentials.isEmpty,
              let data = try? JSONEncoder().encode(credentials) else { return }
        var query = baseQuery(account)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        query[kSecAttrLabel as String] = "Axis Discovery (\(account))"
        SecItemAdd(query as CFDictionary, nil)
    }
}
