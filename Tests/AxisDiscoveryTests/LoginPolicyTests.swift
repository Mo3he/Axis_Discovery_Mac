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

    func testLoginSavedUnderIPIsStillFoundOnceTheSerialIsKnown() {
        XCTAssertEqual(LoginPolicy.deviceAccounts(serial: "", ip: "10.0.0.2"), ["device:10.0.0.2"])
        XCTAssertEqual(LoginPolicy.deviceAccounts(serial: "accc8e000001", ip: "10.0.0.2"),
                       ["device:ACCC8E000001", "device:10.0.0.2"])
    }
}
