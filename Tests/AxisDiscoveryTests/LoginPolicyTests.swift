import XCTest
@testable import AxisDiscovery

final class LoginPolicyTests: XCTestCase {
    private let own = Credentials(username: "root", password: "own")
    private let shared = [Credentials(username: "root", password: "a"), Credentials(username: "root", password: "own")]

    func testSharedLoginsOnlyGoToAxisDevices() {
        XCTAssertTrue(LoginPolicy.candidates(own: nil, shared: shared, isAxis: false).isEmpty)
        XCTAssertEqual(LoginPolicy.candidates(own: own, shared: shared, isAxis: false).map(\.login.password), ["own"])
    }

    func testOwnLoginIsFirstAndNotRepeated() {
        let list = LoginPolicy.candidates(own: own, shared: shared, isAxis: true)
        XCTAssertEqual(list.map(\.login.password), ["own", "a"])
        XCTAssertEqual(list.map(\.isOwn), [true, false])
    }

    func testBasicNeedsOwnLoginHTTPSAndTheSameCertificate() {
        XCTAssertTrue(LoginPolicy.allowsBasic(isOwn: true, scheme: "https", pinned: nil, presented: "aa"))
        XCTAssertTrue(LoginPolicy.allowsBasic(isOwn: true, scheme: "https", pinned: "aa", presented: "aa"))
        XCTAssertFalse(LoginPolicy.allowsBasic(isOwn: true, scheme: "https", pinned: "aa", presented: "bb"))
        XCTAssertFalse(LoginPolicy.allowsBasic(isOwn: false, scheme: "https", pinned: nil, presented: "aa"))
        XCTAssertFalse(LoginPolicy.allowsBasic(isOwn: true, scheme: "http", pinned: nil, presented: "aa"))
        XCTAssertFalse(LoginPolicy.allowsBasic(isOwn: true, scheme: "https", pinned: nil, presented: nil))
    }

    func testStreamLoginIsOffByDefaultAndNeverAGuess() {
        XCTAssertNil(LoginPolicy.streamLogin(enabled: false, own: own, opened: shared[0], isAxis: true))
        XCTAssertEqual(LoginPolicy.streamLogin(enabled: true, own: own, opened: shared[0], isAxis: true), own)
        XCTAssertEqual(LoginPolicy.streamLogin(enabled: true, own: nil, opened: shared[0], isAxis: true), shared[0])
        XCTAssertNil(LoginPolicy.streamLogin(enabled: true, own: nil, opened: shared[0], isAxis: false))
        XCTAssertNil(LoginPolicy.streamLogin(enabled: true, own: nil, opened: nil, isAxis: true))
    }

    func testStreamAddressEncodesTheLogin() throws {
        let device = Device(ip: "10.0.0.2")
        XCTAssertEqual(device.rtspURL()?.absoluteString, "rtsp://10.0.0.2/axis-media/media.amp")
        let login = Credentials(username: "op er@tor", password: "p@ss:w/ö rd%?#+&")
        let url = try XCTUnwrap(device.rtspURL(login: login))
        XCTAssertEqual(url.absoluteString, "rtsp://op%20er%40tor:p%40ss%3Aw%2F%C3%B6%20rd%25%3F%23%2B%26@10.0.0.2/axis-media/media.amp")
        XCTAssertEqual(url.host, "10.0.0.2")
        XCTAssertEqual(url.password(percentEncoded: false), login.password)
    }

    func testLoginSavedUnderIPIsStillFoundOnceTheSerialIsKnown() {
        XCTAssertEqual(LoginPolicy.deviceAccounts(serial: "", ip: "10.0.0.2"), ["device:10.0.0.2"])
        XCTAssertEqual(LoginPolicy.deviceAccounts(serial: "accc8e000001", ip: "10.0.0.2"),
                       ["device:ACCC8E000001", "device:10.0.0.2"])
    }
}
