import XCTest
@testable import AxisDiscovery

final class CSVExportTests: XCTestCase {
    private let english = Locale(identifier: "en_US")
    private let german = Locale(identifier: "de_DE")

    private func text(_ devices: [Device], locale: Locale? = nil) -> String {
        String(decoding: CSVExport.data(for: devices, locale: locale ?? english), as: UTF8.self)
    }

    private func nameCell(_ name: String, locale: Locale? = nil) -> String {
        let file = text([Device(ip: "10.0.0.1", name: name)], locale: locale)
        let row = file.components(separatedBy: "\"IP Address\"").last!
        let start = row.range(of: "\r\n")!.upperBound
        let end = row.range(of: "\(locale == german ? ";" : ",")\"10.0.0.1\"")!.lowerBound
        return String(row[start..<end])
    }

    func testHeaderAndRowsInTheGivenOrder() {
        var first = Device(ip: "10.0.0.9", name: "Door", model: "P3245", deviceType: "Network Camera",
                           serial: "00408C123456", firmware: "11.11.73")
        first.sources = [.vapix, .bonjour]
        let file = text([first, Device(ip: "10.0.0.1")])
        XCTAssertEqual(Array(file.utf8.prefix(3)), [0xEF, 0xBB, 0xBF])
        XCTAssertEqual(String(file.unicodeScalars.dropFirst()), """
            "Name","IP Address","Model","Type","Serial","MAC Address","Firmware","Found via"\r
            "Door","10.0.0.9","P3245","Network Camera","00408C123456","00:40:8C:12:34:56","11.11.73","Bonjour, VAPIX"\r
            "","10.0.0.1","","","","","",""\r

            """)
    }

    func testSemicolonWhereCommaIsTheDecimalSeparator() {
        XCTAssertTrue(text([], locale: german).contains("\"Name\";\"IP Address\""))
        XCTAssertTrue(text([]).contains("\"Name\",\"IP Address\""))
    }

    /// Excel for Mac ignores a region that differs from the one of the language.
    func testSeparatorIgnoresARegionOverride() {
        for (identifier, expected) in [("en_US@rg=sezzzz", ","), ("sv_SE@rg=uszzzz", ";"), ("en_SE", ";"), ("en_US", ","), ("sv_SE", ";")] {
            XCTAssertEqual(String(CSVExport.separator(for: Locale(identifier: identifier))), expected, identifier)
        }
    }

    func testQuotesCommasLineBreaksAndLetters() {
        XCTAssertEqual(nameCell("The \"big\" one, 2"), "\"The \"\"big\"\" one, 2\"")
        XCTAssertEqual(nameCell("a\r\nb\nc"), "\"a\r\nb\nc\"")
        XCTAssertEqual(nameCell("Entrée Åsa 入口"), "\"Entrée Åsa 入口\"")
    }

    func testFormulasAreMadeHarmless() {
        for value in ["=1+1", "+1", "-1", "@SUM(A1)", "\tx", "\rx", "\r\n=1", "＝1", "=\u{0301}"] {
            XCTAssertTrue(nameCell(value).hasPrefix("\"'"), value.debugDescription)
        }
        XCTAssertEqual(nameCell("=HYPERLINK(\"x\")"), "\"'=HYPERLINK(\"\"x\"\")\"")
        XCTAssertEqual(nameCell("  =1"), "\"  '=1\"")
        XCTAssertEqual(nameCell("Door - 1 = main"), "\"Door - 1 = main\"")
    }

    func testFormulaAfterAnotherSpreadsheetsSeparator() {
        XCTAssertEqual(nameCell("x;=1"), "\"x;'=1\"")
        XCTAssertEqual(nameCell("x\t =1"), "\"x\t '=1\"")
        XCTAssertEqual(nameCell("x,=1"), "\"x,=1\"")
        XCTAssertEqual(nameCell("x,=1", locale: german), "\"x,'=1\"")
    }

    func testNothingAboutLogins() {
        var device = Device(ip: "10.0.0.1")
        device.authState = .loginFailed
        device.loginFit = .refused
        XCTAssertEqual(text([device]), text([Device(ip: "10.0.0.1")]))
    }
}
