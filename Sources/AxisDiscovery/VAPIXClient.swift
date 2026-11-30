import Foundation

struct VAPIXInfo {
    var brand = ""
    var model = ""
    var fullName = ""
    var deviceType = ""
    var serial = ""
    var firmware = ""
}

/// Anonymous VAPIX basic device info (no credentials, read-only).
enum VAPIXClient {
    static func basicDeviceInfo(for device: Device) async -> VAPIXInfo? {
        var candidates: [URL] = []
        if let p = device.httpsPort { candidates.append(URL(string: "https://\(device.ip):\(p)")!) }
        if let p = device.httpPort { candidates.append(URL(string: "http://\(device.ip):\(p)")!) }
        if device.httpPort == nil { candidates.append(URL(string: "http://\(device.ip)")!) }
        if device.httpsPort == nil { candidates.append(URL(string: "https://\(device.ip)")!) }

        for base in candidates {
            if let info = await request(base.appendingPathComponent("axis-cgi/basicdeviceinfo.cgi")) {
                return info
            }
        }
        return nil
    }

    private static func request(_ url: URL) async -> VAPIXInfo? {
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"{"apiVersion":"1.0","method":"getAllUnrestrictedProperties"}"#.utf8)
        guard let (data, response) = try? await LocalHTTP.session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return parse(data)
    }

    static func parse(_ data: Data) -> VAPIXInfo? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = json["data"] as? [String: Any],
              let props = payload["propertyList"] as? [String: Any] else { return nil }
        func s(_ key: String) -> String { (props[key] as? String)?.trimmingCharacters(in: .whitespaces) ?? "" }
        return VAPIXInfo(
            brand: s("Brand"),
            model: s("ProdNbr"),
            fullName: s("ProdFullName"),
            deviceType: s("ProdType"),
            serial: s("SerialNumber"),
            firmware: s("Version")
        )
    }
}

/// Shared session for talking to devices on the LAN. Cameras ship self-signed certificates,
/// so TLS trust is relaxed — only for local-network hosts and only for read-only info lookups.
enum LocalHTTP {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3
        config.timeoutIntervalForResource = 5
        config.httpMaximumConnectionsPerHost = 2
        config.urlCache = nil
        return URLSession(configuration: config, delegate: TrustLocalDelegate(), delegateQueue: nil)
    }()

    private final class TrustLocalDelegate: NSObject, URLSessionDelegate {
        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
                  let trust = challenge.protectionSpace.serverTrust,
                  isPrivateIPv4(challenge.protectionSpace.host) else {
                return (.performDefaultHandling, nil)
            }
            return (.useCredential, URLCredential(trust: trust))
        }
    }

    static func isPrivateIPv4(_ host: String) -> Bool {
        let o = host.split(separator: ".").compactMap { Int($0) }
        guard o.count == 4 else { return false }
        return o[0] == 10
            || (o[0] == 172 && (16...31).contains(o[1]))
            || (o[0] == 192 && o[1] == 168)
            || (o[0] == 169 && o[1] == 254)
    }
}
