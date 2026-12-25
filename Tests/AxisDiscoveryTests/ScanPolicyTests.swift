import XCTest
@testable import AxisDiscovery

final class ScanPolicyTests: XCTestCase {
    private let ip = "192.168.1.5"
    private let start = Date(timeIntervalSince1970: 1_000_000)

    func testOneMissedScanKeepsTheDevice() {
        var policy = ScanPolicy()
        XCTAssertFalse(policy.missed(ip))
        policy.seen(ip)
        XCTAssertFalse(policy.missed(ip))
        XCTAssertTrue(policy.missed(ip))
    }

    func testRemovedOrReturningDeviceIsAskedAgain() {
        var policy = ScanPolicy()
        policy.queried(ip, .answered, now: start)
        _ = policy.missed(ip)
        policy.seen(ip)
        XCTAssertTrue(policy.shouldQuery(ip, now: start))

        policy.queried(ip, .locked, now: start)
        _ = policy.missed(ip)
        _ = policy.missed(ip)
        XCTAssertTrue(policy.shouldQuery(ip, now: start))
    }

    func testDetailsAreRefreshedAndFailuresRetried() {
        var policy = ScanPolicy()
        policy.queried(ip, .answered, now: start)
        XCTAssertFalse(policy.shouldQuery(ip, now: start + 299))
        XCTAssertTrue(policy.shouldQuery(ip, now: start + 300))
        policy.queried(ip, .failed, now: start)
        XCTAssertFalse(policy.shouldQuery(ip, now: start + 59))
        XCTAssertTrue(policy.shouldQuery(ip, now: start + 60))
    }

    func testLockedDeviceIsNotRetriedByItself() {
        var policy = ScanPolicy()
        policy.queried(ip, .locked, now: start)
        XCTAssertFalse(policy.shouldQuery(ip, now: start + 86_400))
        policy.seen(ip)
        XCTAssertFalse(policy.shouldQuery(ip, now: start + 86_400))
    }
}
