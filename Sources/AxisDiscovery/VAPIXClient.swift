import CryptoKit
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

/// One login for one device, and what happened to it.
final class LoginAttempt: @unchecked Sendable {
    let credentials: Credentials
    let isOwn: Bool
    /// Certificate this device showed when its own login was first sent with Basic.
    private(set) var pinned: String?
    private(set) var sent = false

    init(_ credentials: Credentials, isOwn: Bool) {
        self.credentials = credentials
        self.isOwn = isOwn
        pinned = isOwn ? credentials.pinnedCertificate : nil
    }

    fileprivate func didSend(basicWith certificate: String?) {
        sent = true
        if let certificate { pinned = certificate }
    }
}

/// Read-only VAPIX device info. Tries anonymously first. Devices that lack basicdeviceinfo.cgi
/// (old firmware, some switches) are asked through param.cgi, which usually needs a login.
enum VAPIXClient {
    static func deviceInfo(for device: Device, attempt: LoginAttempt? = nil) async -> VAPIXResult {
        var sawUnauthorized = false
        for base in baseURLs(for: device) {
            var answered = false
            switch await basicDeviceInfo(base, attempt) {
            case .info(let info): return .info(info)
            case .unauthorized: sawUnauthorized = true
            case .noInfo: answered = true
            case .noAnswer: break
            }
            // Without a login this shows whether the device wants one: only a refusal here leads to a login being tried.
            if attempt != nil || answered {
                switch await paramProperties(base, attempt) {
                case .info(let info): return .info(info)
                case .unauthorized: sawUnauthorized = true
                case .unavailable: break
                }
            }
            // Stop once the device has refused us, so a wrong login counts only once. If the login
            // was held back (HTTPS offering only Basic), try the next address: HTTP offers Digest.
            if sawUnauthorized, attempt?.sent != false { break }
        }
        return sawUnauthorized ? .unauthorized : .unavailable
    }

    /// What came of trying logins on a device.
    struct LoginTrial {
        var result: VAPIXResult
        /// The login the device accepted.
        var accepted: LoginAttempt?
        /// Logins it was sent and refused.
        var refused: [UUID] = []
    }

    /// Tries logins in order; stops at the first that works or when the device stops answering.
    static func tryLogins(_ candidates: [(login: Credentials, isOwn: Bool)], on device: Device) async -> LoginTrial {
        var trial = LoginTrial(result: .unauthorized)
        for (login, isOwn) in candidates {
            let attempt = LoginAttempt(login, isOwn: isOwn)
            trial.result = await deviceInfo(for: device, attempt: attempt)
            switch trial.result {
            case .info:
                // A login the device never asked for is not proven to work.
                if attempt.sent { trial.accepted = attempt }
                return trial
            case .unauthorized:
                if attempt.sent { trial.refused.append(login.id) }
            case .unavailable:
                return trial
            }
        }
        return trial
    }

    private static func baseURLs(for device: Device) -> [URL] {
        var urls: [URL] = []
        if let p = device.httpsPort { urls.append(URL(string: "https://\(device.ip):\(p)")!) }
        if let p = device.httpPort { urls.append(URL(string: "http://\(device.ip):\(p)")!) }
        if device.httpPort == nil { urls.append(URL(string: "http://\(device.ip)")!) }
        if device.httpsPort == nil { urls.append(URL(string: "https://\(device.ip)")!) }
        return urls
    }

    private enum BasicInfoResult {
        case info(VAPIXInfo)
        case unauthorized
        /// The device answered, but not with device info: old firmware says 404.
        case noInfo
        case noAnswer
    }

    private static func basicDeviceInfo(_ base: URL, _ attempt: LoginAttempt?) async -> BasicInfoResult {
        var request = URLRequest(url: base.appendingPathComponent("axis-cgi/basicdeviceinfo.cgi"), timeoutInterval: 4)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let method = attempt == nil ? "getAllUnrestrictedProperties" : "getAllProperties"
        request.httpBody = Data(#"{"apiVersion":"1.0","method":"\#(method)"}"#.utf8)
        switch await fetch(request, attempt) {
        case .success(let data): return parse(data).map(BasicInfoResult.info) ?? .noInfo
        case .unauthorized: return .unauthorized
        case .otherStatus: return .noInfo
        case .failed: return .noAnswer
        }
    }

    /// One group per request: some Axis switches fail Digest auth when the URI contains a comma.
    private static func paramProperties(_ base: URL, _ attempt: LoginAttempt?) async -> VAPIXResult {
        var combined = Data()
        var unauthorized = false
        groups: for group in ["root.Brand", "root.Properties"] {
            var components = URLComponents(url: base.appendingPathComponent("axis-cgi/param.cgi"), resolvingAgainstBaseURL: false)!
            components.queryItems = [URLQueryItem(name: "action", value: "list"), URLQueryItem(name: "group", value: group)]
            switch await fetch(URLRequest(url: components.url!, timeoutInterval: 4), attempt) {
            case .success(let data): combined.append(data); combined.append(0x0A)
            case .unauthorized:
                // Asking again would count a wrong login twice.
                unauthorized = true
                break groups
            case .otherStatus, .failed:
                if attempt == nil { break groups }
            }
        }
        // Part of the answer without a login is not enough: the firmware may be in the refused part.
        if unauthorized, attempt == nil { return .unauthorized }
        if let info = parseParams(combined) { return .info(info) }
        return unauthorized ? .unauthorized : .unavailable
    }

    private enum FetchResult {
        case success(Data)
        case unauthorized
        case otherStatus
        case failed
    }

    private static func fetch(_ request: URLRequest, _ attempt: LoginAttempt?) async -> FetchResult {
        // With a login, use a fresh session: the certificate check then happens on the same
        // connection setup, and in the same delegate, as the password question.
        let session = attempt.map {
            URLSession(configuration: LocalHTTP.configuration, delegate: AuthDelegate($0, host: request.url?.host), delegateQueue: nil)
        } ?? LocalHTTP.session
        defer { if attempt != nil { session.finishTasksAndInvalidate() } }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .failed }
            if http.statusCode == 401 || http.statusCode == 403 { return .unauthorized }
            return http.statusCode == 200 ? .success(data) : .otherStatus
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

    /// Answers Digest challenges, and Basic only as LoginPolicy allows. Only task-level challenge
    /// handling is implemented, so certificate and password questions both arrive here.
    private final class AuthDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let attempt: LoginAttempt
        let host: String?
        private var certificate: String?

        init(_ attempt: LoginAttempt, host: String?) {
            self.attempt = attempt
            self.host = host
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            let space = challenge.protectionSpace
            switch space.authenticationMethod {
            case NSURLAuthenticationMethodServerTrust:
                certificate = space.serverTrust.flatMap(Self.fingerprint)
                return LocalHTTP.trustDecision(for: challenge)
            case NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodHTTPBasic:
                // A redirect must not take the login to another host.
                guard space.host == host, challenge.previousFailureCount == 0 else { return (.rejectProtectionSpace, nil) }
                let basic = space.authenticationMethod == NSURLAuthenticationMethodHTTPBasic
                if basic, !LoginPolicy.allowsBasic(isOwn: attempt.isOwn, scheme: space.protocol,
                                                   pinned: attempt.pinned, presented: certificate) {
                    return (.rejectProtectionSpace, nil)
                }
                attempt.didSend(basicWith: basic ? certificate : nil)
                let login = attempt.credentials
                return (.useCredential, URLCredential(user: login.username, password: login.password, persistence: .none))
            default:
                return (.rejectProtectionSpace, nil)
            }
        }

        private static func fingerprint(_ trust: SecTrust) -> String? {
            guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else { return nil }
            return SHA256.hash(data: SecCertificateCopyData(leaf) as Data).map { String(format: "%02x", $0) }.joined()
        }
    }
}

/// Shared session for talking to devices on the LAN. Cameras ship self-signed certificates,
/// so TLS trust is relaxed — only for private-range IPv4 hosts.
enum LocalHTTP {
    static let session = URLSession(configuration: configuration, delegate: TrustLocalDelegate(), delegateQueue: nil)

    static var configuration: URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 8
        config.httpMaximumConnectionsPerHost = 2
        config.urlCache = nil
        config.urlCredentialStorage = nil
        return config
    }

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
