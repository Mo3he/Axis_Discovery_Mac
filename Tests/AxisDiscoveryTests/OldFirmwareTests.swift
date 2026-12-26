import Network
import XCTest
@testable import AxisDiscovery

/// A small HTTP server on this Mac stands in for a device; no real camera is involved.
final class OldFirmwareTests: XCTestCase {
    private let login = Credentials(username: "root", password: "made-up")

    func testMissingBasicDeviceInfoAsksParamCgiAndReportsThatALoginIsNeeded() async throws {
        let server = try await FakeDevice { path, _ in path.contains("param.cgi") ? 401 : 404 }
        guard case .unauthorized = await VAPIXClient.deviceInfo(for: server.device) else { return XCTFail("a login should be asked for") }
        // macOS may repeat a refused request by itself, also without a login.
        XCTAssertEqual(Set(server.requests.map(\.path)), ["/axis-cgi/basicdeviceinfo.cgi", "/axis-cgi/param.cgi?action=list&group=root.Brand"])
        XCTAssertFalse(server.requests.contains(where: \.hasLogin))
    }

    func testOldFirmwareIsReadWithALogin() async throws {
        let server = try await FakeDevice { path, hasLogin in path.contains("param.cgi") ? (hasLogin ? 200 : 401) : 404 }
        let attempt = LoginAttempt(login, isOwn: false)
        guard case .info(let info) = await VAPIXClient.deviceInfo(for: server.device, attempt: attempt) else { return XCTFail("no info") }
        XCTAssertEqual(info.model, "M1054")
        XCTAssertEqual(info.firmware, "6.50.5")
    }

    func testAWrongLoginIsSentOnce() async throws {
        let server = try await FakeDevice { path, _ in path.contains("param.cgi") ? 401 : 404 }
        let attempt = LoginAttempt(login, isOwn: false)
        guard case .unauthorized = await VAPIXClient.deviceInfo(for: server.device, attempt: attempt) else { return XCTFail("should be refused") }
        XCTAssertTrue(attempt.sent)
        XCTAssertEqual(server.requests.filter(\.hasLogin).count, 1)
    }

    func testPartOfTheParametersWithoutALoginStillNeedsOne() async throws {
        let server = try await FakeDevice { path, _ in path.contains("root.Brand") ? 200 : path.contains("param.cgi") ? 401 : 404 }
        guard case .unauthorized = await VAPIXClient.deviceInfo(for: server.device) else { return XCTFail("a login should be asked for") }
    }

    func testDeviceWithNeitherPageNeedsNoLogin() async throws {
        let server = try await FakeDevice { _, _ in 404 }
        guard case .unavailable = await VAPIXClient.deviceInfo(for: server.device) else { return XCTFail("nothing asked for a login") }
        XCTAssertEqual(server.requests.count, 2)
    }

    func testFirstLoginTheDeviceAcceptsIsFound() async throws {
        let wrong = Credentials(username: "wrong", password: "made-up")
        let server = try await FakeDevice(accepts: "root") { path, _ in path.contains("param.cgi") ? 401 : 404 }
        let trial = await VAPIXClient.tryLogins([(wrong, false), (login, false)], on: server.device)
        XCTAssertEqual(trial.accepted?.credentials, login)
        XCTAssertEqual(trial.refused, [wrong.id])
        XCTAssertEqual(server.requests.filter { $0.user == "wrong" }.count, 1)
    }

    func testALoginNobodyAskedForIsNoProof() async throws {
        let server = try await FakeDevice { path, _ in path.contains("param.cgi") ? 200 : 404 }
        let trial = await VAPIXClient.tryLogins([(login, false)], on: server.device)
        XCTAssertNil(trial.accepted)
        XCTAssertTrue(trial.refused.isEmpty)
        XCTAssertFalse(server.requests.contains(where: \.hasLogin))
    }

    func testUnreachableDeviceNeedsNoLogin() async throws {
        let server = try await FakeDevice { _, _ in 404 }
        let device = server.device
        server.stop()
        guard case .unavailable = await VAPIXClient.deviceInfo(for: device) else { return XCTFail("nothing asked for a login") }
        XCTAssertTrue(server.requests.isEmpty)
    }
}

private final class FakeDevice: @unchecked Sendable {
    struct Request { let path: String; let hasLogin: Bool; let user: String? }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "fake-device")
    private let status: (String, Bool) -> Int
    private let accepted: String?
    private var log: [Request] = []

    var requests: [Request] { queue.sync { log } }
    var device: Device {
        var device = Device(ip: "127.0.0.1")
        device.httpPort = Int(listener.port!.rawValue)
        // Both ports are known, so only this server is asked.
        device.httpsPort = device.httpPort
        return device
    }

    init(accepts accepted: String? = nil, status: @escaping (String, Bool) -> Int) async throws {
        self.accepted = accepted
        self.status = status
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] in self?.serve($0) }
        await withCheckedContinuation { ready in
            listener.stateUpdateHandler = { if case .ready = $0 { ready.resume() } }
            listener.start(queue: queue)
        }
    }

    deinit { listener.cancel() }
    func stop() { listener.cancel(); queue.sync {} }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            guard let self, let text = data.flatMap({ String(data: $0, encoding: .utf8) }), text.contains(" HTTP/1.1") else {
                return connection.cancel() // the TLS attempt
            }
            let path = String(text.split(separator: " ")[1])
            let hasLogin = text.contains("Authorization: Digest")
            let user = text.components(separatedBy: "username=\"").dropFirst().first?.components(separatedBy: "\"").first
            log.append(Request(path: path, hasLogin: hasLogin, user: user))
            let code = accepted != nil && user == accepted ? 200 : status(path, hasLogin)
            let body = code != 200 ? "" : path.contains("root.Brand")
                ? "root.Brand.Brand=AXIS\nroot.Brand.ProdNbr=M1054\n" : "root.Properties.Firmware.Version=6.50.5\n"
            let ask = code == 401 ? "WWW-Authenticate: Digest realm=\"FAKE\", nonce=\"1\", qop=\"auth\"\r\n" : ""
            let reply = "HTTP/1.1 \(code) X\r\n\(ask)Content-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
