import Foundation
import Security

struct Credentials: Codable, Equatable, Identifiable {
    var id = UUID()
    var username: String
    var password: String

    var isEmpty: Bool { username.isEmpty }

    init(id: UUID = UUID(), username: String, password: String) {
        self.id = id
        self.username = username
        self.password = password
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        username = try c.decode(String.self, forKey: .username)
        password = try c.decode(String.self, forKey: .password)
    }

    /// Same login regardless of list identity.
    func sameLogin(as other: Credentials) -> Bool {
        username == other.username && password == other.password
    }
}

/// Device logins in the macOS Keychain: a shared list tried on every device that needs a login,
/// plus optional per-device overrides (keyed by serial number so they survive IP changes).
enum CredentialStore {
    private static let service = "com.mo3he.axisdiscovery"
    private static let loginsAccount = "logins"
    private static let legacyDefaultAccount = "default"
    private static let rememberedKey = "rememberedLogins"

    static func deviceKey(for device: Device) -> String {
        "device:" + (device.serial.isEmpty ? device.ip : device.serial.uppercased())
    }

    /// Shared logins, tried in order. Stored as one Keychain item.
    static var logins: [Credentials] {
        get {
            if let data = loadData(loginsAccount),
               let list = try? JSONDecoder().decode([Credentials].self, from: data) {
                return list
            }
            // Migrate the single default login from earlier versions.
            if let data = loadData(legacyDefaultAccount),
               let legacy = try? JSONDecoder().decode(Credentials.self, from: data), !legacy.isEmpty {
                logins = [legacy]
                saveData(nil, account: legacyDefaultAccount)
                return [legacy]
            }
            return []
        }
        set {
            let list = newValue.filter { !$0.isEmpty }
            saveData(list.isEmpty ? nil : try? JSONEncoder().encode(list), account: loginsAccount)
        }
    }

    static func deviceCredentials(for device: Device) -> Credentials? {
        guard let data = loadData(deviceKey(for: device)),
              let creds = try? JSONDecoder().decode(Credentials.self, from: data), !creds.isEmpty else { return nil }
        return creds
    }

    static func setDeviceCredentials(_ credentials: Credentials?, for device: Device) {
        let data = credentials.flatMap { $0.isEmpty ? nil : try? JSONEncoder().encode($0) }
        saveData(data, account: deviceKey(for: device))
    }

    /// Logins to try, in order: per-device override, the shared login that worked last time, then the rest.
    static func candidates(for device: Device) -> [Credentials] {
        var result: [Credentials] = []
        func add(_ c: Credentials?) {
            guard let c, !c.isEmpty, !result.contains(where: { $0.sameLogin(as: c) }) else { return }
            result.append(c)
        }
        add(deviceCredentials(for: device))
        let shared = logins
        if let rememberedID = remembered[deviceKey(for: device)] {
            add(shared.first { $0.id.uuidString == rememberedID })
        }
        shared.forEach(add)
        return result
    }

    /// Remembers which shared login opened a device (IDs only; no secrets in UserDefaults).
    static func rememberWorkingLogin(_ credentials: Credentials, for device: Device) {
        guard logins.contains(where: { $0.id == credentials.id }) else { return }
        var map = remembered
        map[deviceKey(for: device)] = credentials.id.uuidString
        UserDefaults.standard.set(map, forKey: rememberedKey)
    }

    private static var remembered: [String: String] {
        UserDefaults.standard.dictionary(forKey: rememberedKey) as? [String: String] ?? [:]
    }

    // MARK: - Keychain

    private static func baseQuery(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private static func loadData(_ account: String) -> Data? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    private static func saveData(_ data: Data?, account: String) {
        SecItemDelete(baseQuery(account) as CFDictionary)
        guard let data else { return }
        var query = baseQuery(account)
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        query[kSecAttrLabel as String] = "Axis Discovery (\(account))"
        SecItemAdd(query as CFDictionary, nil)
    }
}
