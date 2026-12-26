import Foundation

enum DiscoverySource: String, CaseIterable, Comparable {
    case bonjour = "Bonjour"
    case ssdp = "SSDP"
    case onvif = "ONVIF"
    case vapix = "VAPIX"

    static func < (lhs: Self, rhs: Self) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}

enum AuthState: Hashable {
    case unknown, anonymous, authenticated, needsLogin, loginFailed
}

/// Whether a saved login fits a device that shows its details without one.
enum LoginFit: Hashable {
    /// Not checked yet, or the device never asked for a login.
    case unknown
    case fits
    /// No saved login that may be sent to it.
    case missing
    case refused
}

struct Device: Identifiable, Hashable {
    var id: String { ip }

    var ip: String
    var name: String = ""
    var model: String = ""
    var deviceType: String = ""
    var serial: String = ""
    var firmware: String = ""
    var manufacturer: String = ""
    var httpPort: Int?
    var httpsPort: Int?
    var sources: Set<DiscoverySource> = []
    var lastSeen: Date = .now
    var authState: AuthState = .unknown
    var loginFit: LoginFit = .unknown

    /// Refuses to show its details without a login that works.
    var isLocked: Bool { authState == .needsLogin || authState == .loginFailed }

    /// Its details may be readable, but there is no login for the rest, such as the live stream.
    var lacksLogin: Bool { isLocked || loginFit == .missing || loginFit == .refused }
    var hasLogin: Bool { !lacksLogin && (authState == .authenticated || loginFit == .fits) }

    /// Devices without a login first, then those with one, then those where it is not known.
    var loginSortKey: Int { lacksLogin ? 0 : hasLogin ? 1 : 2 }

    var isAxis: Bool {
        let haystack = "\(manufacturer) \(name) \(model)".lowercased()
        return haystack.contains("axis")
    }

    /// Axis serial numbers are the device's MAC address.
    var mac: String {
        let hex = serial.uppercased().filter(\.isHexDigit)
        guard hex.count == 12, serial.count == 12 else { return "" }
        var parts: [String] = []
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2)
            parts.append(String(hex[idx..<next]))
            idx = next
        }
        return parts.joined(separator: ":")
    }

    var sourceText: String {
        sources.sorted().map(\.rawValue).joined(separator: ", ")
    }

    /// Numeric key so 10.0.0.9 sorts before 10.0.0.10.
    var ipSortKey: UInt32 {
        ip.split(separator: ".").compactMap { UInt32($0) }.reduce(0) { ($0 << 8) | $1 }
    }

    var webURL: URL? {
        if let p = httpsPort, httpPort == nil {
            return URL(string: p == 443 ? "https://\(ip)" : "https://\(ip):\(p)")
        }
        if let p = httpPort, p != 80 {
            return URL(string: "http://\(ip):\(p)")
        }
        return URL(string: "http://\(ip)")
    }

    /// For "Open HTTPS": the announced HTTPS port, if the device has one.
    var httpsURL: URL? {
        let port = httpsPort ?? 443
        return URL(string: port == 443 ? "https://\(ip)" : "https://\(ip):\(port)")
    }

    /// With a login, the address holds the password in readable form: only hand it to the player, never show or log it.
    func rtspURL(login: Credentials? = nil) -> URL? {
        var user = ""
        if let login, !login.isEmpty {
            // Everything else has a meaning in an address or is treated differently by players.
            let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
            guard let name = login.username.addingPercentEncoding(withAllowedCharacters: plain),
                  let password = login.password.addingPercentEncoding(withAllowedCharacters: plain) else { return nil }
            user = "\(name):\(password)@"
        }
        return URL(string: "rtsp://\(user)\(ip)/axis-media/media.amp")
    }

    var sshURL: URL? { URL(string: "ssh://root@\(ip)") }

    var tabSeparated: String {
        [name, ip, model, deviceType, serial, mac, firmware, sourceText].joined(separator: "\t")
    }

    /// Fill in empty fields from another sighting of the same IP.
    mutating func merge(_ other: Device) {
        func fill(_ kp: WritableKeyPath<Device, String>) {
            if self[keyPath: kp].isEmpty { self[keyPath: kp] = other[keyPath: kp] }
        }
        fill(\.name); fill(\.model); fill(\.deviceType); fill(\.serial)
        fill(\.firmware); fill(\.manufacturer)
        httpPort = httpPort ?? other.httpPort
        httpsPort = httpsPort ?? other.httpsPort
        sources.formUnion(other.sources)
        lastSeen = max(lastSeen, other.lastSeen)
        if authState == .unknown { authState = other.authState }
    }

    /// Authoritative data (VAPIX) overwrites what discovery protocols guessed.
    mutating func apply(_ info: VAPIXInfo) {
        if !info.model.isEmpty { model = info.model }
        if !info.deviceType.isEmpty { deviceType = info.deviceType }
        if !info.serial.isEmpty { serial = info.serial }
        if !info.firmware.isEmpty { firmware = info.firmware }
        if !info.brand.isEmpty { manufacturer = info.brand }
        if name.isEmpty { name = info.fullName }
        sources.insert(.vapix)
    }
}

/// Parses Bonjour-style Axis names: "AXIS P3245-LVE - ACCC8E123456".
func parseAxisServiceName(_ name: String) -> (model: String, serial: String) {
    let parts = name.components(separatedBy: " - ")
    guard parts.count >= 2, let last = parts.last?.trimmingCharacters(in: .whitespaces),
          last.count == 12, last.allSatisfy(\.isHexDigit) else {
        return ("", "")
    }
    let prefix = parts.dropLast().joined(separator: " - ")
    // Custom names ("Rack 1 T8524") aren't models; only trust the default "AXIS <model>" form.
    guard prefix.lowercased().hasPrefix("axis ") else { return ("", last.uppercased()) }
    return (String(prefix.dropFirst(5)), last.uppercased())
}
