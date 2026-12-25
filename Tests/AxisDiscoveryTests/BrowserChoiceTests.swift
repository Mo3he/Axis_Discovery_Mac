import XCTest
@testable import AxisDiscovery

final class BrowserChoiceTests: XCTestCase {
    private let safari = URL(fileURLWithPath: "/Applications/Safari.app")
    private let firefox = URL(fileURLWithPath: "/Applications/Firefox.app")
    private let terminal = URL(fileURLWithPath: "/Applications/Terminal.app")
    private let oldCopy = URL(fileURLWithPath: "/Users/x/Downloads/Firefox.app")
    private let trashed = URL(fileURLWithPath: "/Users/x/.Trash/Opera.app")
    private let page = URL(string: "http://192.168.1.5")!

    private func describe(_ app: URL) -> Browser? {
        let name = app.deletingPathExtension().lastPathComponent
        return Browser(id: "test.\(name.lowercased())", name: name)
    }

    func testListKeepsBrowsersOnlyOncePerAppSortedByName() {
        let list = BrowserChoice.browsers(
            httpsApps: [safari, terminal, firefox, oldCopy, trashed],
            htmlApps: [firefox, safari, oldCopy, trashed],
            describe: describe)
        XCTAssertEqual(list.map(\.name), ["Firefox", "Safari"])
    }

    func testDefaultBrowserIsLeftToMacOS() {
        XCTAssertNil(BrowserChoice.application(for: page, chosen: BrowserChoice.systemDefault) { _ in self.firefox })
    }

    func testChosenBrowserOpensHTTPAndHTTPS() {
        for address in ["http://192.168.1.5", "https://192.168.1.5:8443"] {
            let app = BrowserChoice.application(for: URL(string: address)!, chosen: "test.firefox") { _ in self.firefox }
            XCTAssertEqual(app, firefox)
        }
    }

    func testStreamAndSSHLinksIgnoreTheBrowser() {
        for address in ["rtsp://192.168.1.5/axis-media/media.amp", "ssh://root@192.168.1.5"] {
            XCTAssertNil(BrowserChoice.application(for: URL(string: address)!, chosen: "test.firefox") { _ in self.firefox })
        }
    }

    func testRemovedBrowserFallsBackToDefault() {
        XCTAssertNil(BrowserChoice.application(for: page, chosen: "test.gone") { _ in nil })
        XCTAssertNil(BrowserChoice.application(for: page, chosen: "test.opera") { _ in self.trashed })
    }

    func testPickerShowsDefaultForRemovedBrowser() {
        let installed = [Browser(id: "test.firefox", name: "Firefox")]
        XCTAssertEqual(BrowserChoice.selection(stored: "test.firefox", installed: installed), "test.firefox")
        XCTAssertEqual(BrowserChoice.selection(stored: "test.gone", installed: installed), BrowserChoice.systemDefault)
    }
}
