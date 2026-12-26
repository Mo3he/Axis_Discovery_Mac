import Foundation

/// Which saved logins may be sent to a device, and how. A device's name and serial number
/// can be faked by anything on the network, so they are not proof of what it is.
enum LoginPolicy {
    /// `own` is the login the user set for this device; shared logins are only tried on Axis devices.
    static func candidates(own: Credentials?, shared: [Credentials], isAxis: Bool) -> [(login: Credentials, isOwn: Bool)] {
        var result: [(login: Credentials, isOwn: Bool)] = []
        if let own, !own.isEmpty { result.append((own, true)) }
        guard isAxis else { return result }
        for login in shared where !login.isEmpty && !result.contains(where: { $0.login.sameLogin(as: login) }) {
            result.append((login, false))
        }
        return result
    }

    /// Basic hands the password itself to the device, so it needs a login the user set for this
    /// device, HTTPS, and the same certificate as the first time that login was sent this way.
    static func allowsBasic(isOwn: Bool, scheme: String?, pinned: String?, presented: String?) -> Bool {
        guard isOwn, scheme == "https", let presented else { return false }
        return pinned == nil || pinned == presented
    }

    static let streamLoginKey = "streamLogin"

    /// The login passed to the video player, which may send it unencrypted. So only when the user turned that on,
    /// and only one that belongs to this device: never a shared login that has not opened it before.
    static func streamLogin(enabled: Bool, own: Credentials?, opened: Credentials?, isAxis: Bool) -> Credentials? {
        guard enabled else { return nil }
        if let own, !own.isEmpty { return own }
        guard isAxis, let opened, !opened.isEmpty else { return nil }
        return opened
    }

    /// Keychain accounts that can hold a device's own login. The serial number is often learned
    /// only after logging in, so a login saved under the IP address must still be found.
    static func deviceAccounts(serial: String, ip: String) -> [String] {
        (serial.isEmpty ? [ip] : [serial.uppercased(), ip]).map { "device:" + $0 }
    }
}
