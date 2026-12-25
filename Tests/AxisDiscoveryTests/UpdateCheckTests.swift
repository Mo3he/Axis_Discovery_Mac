import XCTest
@testable import AxisDiscovery

final class UpdateCheckTests: XCTestCase {
    private let page = "https://github.com/Mo3he/Axis_Discovery_Mac/releases/tag/v1.2.0"

    private func answer(tag: String, page: String? = nil, extra: String = "") -> Data {
        Data(#"{"tag_name":"\#(tag)","html_url":"\#(page ?? self.page)"\#(extra)}"#.utf8)
    }

    func testVersionsCompareAsNumbers() {
        XCTAssertTrue(UpdateCheck.isNewer("1.10.0", than: "1.9.0"))
        XCTAssertTrue(UpdateCheck.isNewer("v1.1", than: "1.0.9"))
        XCTAssertFalse(UpdateCheck.isNewer("v1.1", than: "1.1.0"))
        XCTAssertFalse(UpdateCheck.isNewer("1.0.0", than: "1.1.0"))
        for nonsense in ["", "v", "latest", "1..2", "2.0.0-beta", "+2.0", "1.2.3.4.5", "99999999999999999999"] {
            XCTAssertFalse(UpdateCheck.isNewer(nonsense, than: "1.0.0"), nonsense)
        }
    }

    func testAnswerParsing() {
        XCTAssertEqual(UpdateCheck.read(answer(tag: "v1.2.0"), current: "1.1.0"),
                       .newer(AvailableUpdate(version: "1.2.0", page: URL(string: page)!)))
        XCTAssertEqual(UpdateCheck.read(answer(tag: "v1.1.0"), current: "1.1.0"), .upToDate)
        for flag in [#","draft":true"#, #","prerelease":true"#] {
            XCTAssertEqual(UpdateCheck.read(answer(tag: "v1.2.0", extra: flag), current: "1.1.0"), .upToDate)
        }
        for data in [Data("<html>".utf8), Data("[]".utf8), Data(#"{"message":"Not Found"}"#.utf8),
                     answer(tag: "nightly"), answer(tag: "v1.2.0", page: "https://example.com/x")] {
            XCTAssertEqual(UpdateCheck.read(data, current: "1.1.0"), .unusable)
        }
        XCTAssertEqual(UpdateCheck.read(answer(tag: "v1.2.0"), current: ""), .unusable)
    }

    func testOnlyProjectPagesAreAccepted() {
        XCTAssertTrue(UpdateCheck.isProjectPage(URL(string: page)!))
        for address in [
            "http://github.com/Mo3he/Axis_Discovery_Mac/releases",
            "https://github.com.example.com/Mo3he/Axis_Discovery_Mac/releases",
            "https://user@github.com/Mo3he/Axis_Discovery_Mac/releases",
            "https://github.com:8443/Mo3he/Axis_Discovery_Mac/releases",
            "https://github.com/Mo3he/Axis_Discovery_Mac_evil/releases",
            "https://github.com/someone/else",
            "https://github.com/Mo3he/Axis_Discovery_Mac/../../someone/else",
            "https://github.com/Mo3he/Axis_Discovery_Mac/%2e%2e/%2e%2e/someone",
            "file:///Applications",
        ] {
            XCTAssertFalse(UpdateCheck.isProjectPage(URL(string: address)!), address)
        }
    }

    func testOnceADay() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(UpdateCheck.isDue(last: nil, now: now))
        XCTAssertFalse(UpdateCheck.isDue(last: now - 86_399, now: now))
        XCTAssertTrue(UpdateCheck.isDue(last: now - 86_400, now: now))
        XCTAssertTrue(UpdateCheck.isDue(last: now + 3600, now: now))
    }

    func testNoticeForAFoundRelease() {
        XCTAssertNotNil(UpdateCheck.notice(version: "1.2.0", page: page, current: "1.1.0", dismissed: "1.1.5"))
        XCTAssertNil(UpdateCheck.notice(version: "1.2.0", page: page, current: "1.1.0", dismissed: "1.2.0"))
        XCTAssertNil(UpdateCheck.notice(version: "1.2.0", page: page, current: "1.2.0", dismissed: nil))
        XCTAssertNil(UpdateCheck.notice(version: "1.2.0", page: "https://example.com", current: "1.1.0", dismissed: nil))
    }
}
