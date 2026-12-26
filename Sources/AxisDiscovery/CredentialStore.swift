import Foundation
import Security

/// Device logins in the macOS Keychain: a shared list tried on every device that needs a login,
/// plus optional per-device overrides (keyed by serial number so they survive IP changes).
enum CredentialStore {
    private static let service = "com.mo3he.axisdiscovery"
    private static let loginsAccount = "logins"
    private static let legacyDefaultAccount = "default"
    private static let rememberedKey = "rememberedLogins"
    private static let refusedKey = "refusedLogins"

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
        storedDeviceLogin(for: device)?.login
    }

    private static func storedDeviceLogin(for device: Device) -> (account: String, login: Credentials)? {
        for account in LoginPolicy.deviceAccounts(serial: device.serial, ip: device.ip) {
            if let data = loadData(account),
               let login = try? JSONDecoder().decode(Credentials.self, from: data), !login.isEmpty {
                return (account, login)
            }
        }
        return nil
    }

    static func pinCertificate(_ certificate: String, for device: Device) {
        guard var stored = storedDeviceLogin(for: device) else { return }
        stored.login.pinnedCertificate = certificate
        saveData(try? JSONEncoder().encode(stored.login), account: stored.account)
    }

    static func setDeviceCredentials(_ credentials: Credentials?, for device: Device) {
        let data = credentials.flatMap { $0.isEmpty ? nil : try? JSONEncoder().encode($0) }
        // Drop older copies, such as one saved under the IP before the serial was known.
        LoginPolicy.deviceAccounts(serial: device.serial, ip: device.ip).forEach { saveData(nil, account: $0) }
        saveData(data, account: deviceKey(for: device))
    }

    /// Logins to try, in order: per-device override, the shared login that worked last time, then the rest.
    static func candidates(for device: Device) -> [(login: Credentials, isOwn: Bool)] {
        var shared = logins
        if let rememberedID = remembered[deviceKey(for: device)],
           let index = shared.firstIndex(where: { $0.id.uuidString == rememberedID }) {
            shared.insert(shared.remove(at: index), at: 0)
        }
        return LoginPolicy.candidates(own: deviceCredentials(for: device), shared: shared, isAxis: device.isAxis)
    }

    /// Remembers which shared login opened a device (IDs only; no secrets in UserDefaults).
    static func rememberWorkingLogin(_ credentials: Credentials, for device: Device) {
        guard logins.contains(where: { $0.id == credentials.id }) else { return }
        var map = remembered
        map[deviceKey(for: device)] = credentials.id.uuidString
        UserDefaults.standard.set(map, forKey: rememberedKey)
    }

    /// The login to pass to the video player, if the user turned that on.
    static func streamLogin(for device: Device) -> Credentials? {
        // Off: don't even read the Keychain.
        guard UserDefaults.standard.bool(forKey: LoginPolicy.streamLoginKey) else { return nil }
        // Not looked up by IP once the serial is known: another device may have had that address.
        let refused = refused(by: device)
        let opened = remembered[deviceKey(for: device)].flatMap { id in logins.first { $0.id.uuidString == id } }
        let own = deviceCredentials(for: device)
        return LoginPolicy.streamLogin(enabled: true, own: own.flatMap { refused.contains($0.id.uuidString) ? nil : $0 },
                                       opened: opened.flatMap { refused.contains($0.id.uuidString) ? nil : $0 }, isAxis: device.isAxis)
    }

    /// Logins a device refused (IDs only). They are not sent to it again until the user presses Refresh, also not
    /// after a restart: every wrong login counts there. A changed login has a new ID.
    static func refused(by device: Device) -> Set<String> {
        Set(refusedLogins[deviceKey(for: device)] ?? [])
    }

    static func rememberRefused(_ ids: [UUID], by device: Device) {
        guard !ids.isEmpty else { return }
        var map = refusedLogins
        map[deviceKey(for: device)] = Array(refused(by: device).union(ids.map(\.uuidString))).sorted()
        UserDefaults.standard.set(map, forKey: refusedKey)
    }

    static func forgetRefused() { UserDefaults.standard.removeObject(forKey: refusedKey) }

    private static var refusedLogins: [String: [String]] {
        UserDefaults.standard.dictionary(forKey: refusedKey) as? [String: [String]] ?? [:]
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
