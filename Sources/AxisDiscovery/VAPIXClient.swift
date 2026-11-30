import Foundation

struct VAPIXInfo {
    var brand = ""
    var model = ""
    var fullName = ""
    var deviceType = ""
    var serial = ""
    var firmware = ""
}

enum VAPIXResult {
    case info(VAPIXInfo)
    case unauthorized
    case unavailable
}

/// Read-only VAPIX device info. Tries anonymously first; with credentials it falls back to
/// param.cgi for devices (e.g. switches) that lack basicdeviceinfo.cgi.
enum VAPIXClient {
    static func deviceInfo(for device: Device, credentials: Credentials? = nil) async -> VAPIXResult {
        var sawUnauthorized = false
        for base in baseURLs(for: device) {
            switch await basicDeviceInfo(base, credentials) {
            case .info(let info): return .info(info)
            case .unauthorized: sawUnauthorized = true
            case .unavailable: break
            }
            if credentials != nil {
                switch await paramProperties(base, credentials) {
                case .info(let info): return .info(info)
                case .unauthorized: sawUnauthorized = true
                case .unavailable: break
                }
            }
            if sawUnauthorized { break } // Reachable on this scheme; no point trying the other.
        }
        return sawUnauthorized ? .unauthorized : .unavailable
    }

    private static func baseURLs(for device: Device) -> [URL] {
        var urls: [URL] = []
        if let p = device.httpsPort { urls.append(URL(string: "https://\(device.ip):\(p)")!) }
        if let p = device.httpPort { urls.append(URL(string: "http://\(device.ip):\(p)")!) }
        if device.httpPort == nil { urls.append(URL(string: "http://\(device.ip)")!) }
        if device.httpsPort == nil { urls.append(URL(string: "https://\(device.ip)")!) }
        return urls
    }

    private static func basicDeviceInfo(_ base: URL, _ credentials: Credentials?) async -> VAPIXResult {
        var request = URLRequest(url: base.appendingPathComponent("axis-cgi/basicdeviceinfo.cgi"), timeoutInterval: 4)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let method = credentials == nil ? "getAllUnrestrictedProperties" : "getAllProperties"
        request.httpBody = Data(#"{"apiVersion":"1.0","method":"\#(method)"}"#.utf8)
        return await perform(request, credentials, parse: parse)
    }

    /// One group per request: some Axis switches fail Digest auth when the URI contains a comma.
    private static func paramProperties(_ base: URL, _ credentials: Credentials?) async -> VAPIXResult {
        var combined = Data()
        var unauthorized = false
        for group in ["root.Brand", "root.Properties"] {
            var components = URLComponents(url: base.appendingPathComponent("axis-cgi/param.cgi"), resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "action", value: "list"), URLQueryItem(name: "group", value: group)]
            switch await fetch(URLRequest(url: components.url!, timeoutInterval: 4), credentials) {
            case .success(let data): combined.append(data); combined.append(0x0A)
            case .unauthorized: unauthorized = true
            case .failed: break
            }
        }
        if let info = parseParams(combined) { return .info(info) }
        return unauthorized ? .unauthorized : .unavailable
    }

    private static func perform(_ request: URLRequest, _ credentials: Credentials?, parse: (Data) -> VAPIXInfo?) async -> VAPIXResult {
        switch await fetch(request, credentials) {
        case .success(let data): return parse(data).map(VAPIXResult.info) ?? .unavailable
        case .unauthorized: return .unauthorized
        case .failed: return .unavailable
        }
    }

    private enum FetchResult {
        case success(Data)
        case unauthorized
        case failed
    }

    private static func fetch(_ request: URLRequest, _ credentials: Credentials?) async -> FetchResult {
        let delegate = credentials.map(AuthDelegate.init)
        do {
            let (data, response) = try await LocalHTTP.session.data(for: request, delegate: delegate)
            guard let http = response as? HTTPURLResponse else { return .failed }
            if http.statusCode == 401 || http.statusCode == 403 { return .unauthorized }
            return http.statusCode == 200 ? .success(data) : .failed
        } catch let error as URLError where error.code == .userCancelledAuthentication || error.code == .userAuthenticationRequired {
            return .unauthorized
        } catch {
            return .failed
        }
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

    static func parseParams(_ data: Data) -> VAPIXInfo? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        var values: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let eq = line.firstIndex(of: "=") else { continue }
            values[String(line[..<eq])] = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
        }
        let info = VAPIXInfo(
            brand: values["root.Brand.Brand"] ?? "",
            model: values["root.Brand.ProdNbr"] ?? "",
            fullName: values["root.Brand.ProdFullName"] ?? "",
            deviceType: values["root.Brand.ProdType"] ?? "",
            serial: values["root.Properties.System.SerialNumber"] ?? "",
            firmware: values["root.Properties.Firmware.Version"] ?? ""
        )
        return info.firmware.isEmpty && info.model.isEmpty ? nil : info
    }

    /// Answers Digest challenges (and Basic only over HTTPS, so passwords never cross the LAN in clear text).
    private final class AuthDelegate: NSObject, URLSessionTaskDelegate {
        let credentials: Credentials
        init(_ credentials: Credentials) { self.credentials = credentials }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            let space = challenge.protectionSpace
            switch space.authenticationMethod {
            case NSURLAuthenticationMethodServerTrust:
                return LocalHTTP.trustDecision(for: challenge)
            case NSURLAuthenticationMethodHTTPDigest,
                 NSURLAuthenticationMethodHTTPBasic where space.protocol == "https":
                guard challenge.previousFailureCount == 0 else { return (.rejectProtectionSpace, nil) }
                return (.useCredential, URLCredential(user: credentials.username, password: credentials.password, persistence: .none))
            default:
                return (.rejectProtectionSpace, nil)
            }
        }
    }
}

/// Shared session for talking to devices on the LAN. Cameras ship self-signed certificates,
/// so TLS trust is relaxed — only for private-range IPv4 hosts.
enum LocalHTTP {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 8
        config.httpMaximumConnectionsPerHost = 2
        config.urlCache = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config, delegate: TrustLocalDelegate(), delegateQueue: nil)
    }()

    static func trustDecision(for challenge: URLAuthenticationChallenge) -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              isPrivateIPv4(challenge.protectionSpace.host) else {
            return (.performDefaultHandling, nil)
        }
        return (.useCredential, URLCredential(trust: trust))
    }

    private final class TrustLocalDelegate: NSObject, URLSessionDelegate {
        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            LocalHTTP.trustDecision(for: challenge)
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
