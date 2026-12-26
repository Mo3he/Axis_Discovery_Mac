import XCTest
@testable import AxisDiscovery

final class ParsingTests: XCTestCase {
    func testAxisServiceName() {
        let parsed = parseAxisServiceName("AXIS P3245-LVE - ACCC8E123456")
        XCTAssertEqual(parsed.model, "P3245-LVE")
        XCTAssertEqual(parsed.serial, "ACCC8E123456")
        XCTAssertEqual(parseAxisServiceName("Living room printer").serial, "")
        let custom = parseAxisServiceName("Rack 1 T8524 - ACCC8E000001")
        XCTAssertEqual(custom.model, "")
        XCTAssertEqual(custom.serial, "ACCC8E000001")
    }

    func testMacDerivedFromSerialAndIPSorting() {
        var a = Device(ip: "10.0.0.10"); a.serial = "ACCC8E0A0B0C"
        let b = Device(ip: "10.0.0.9")
        XCTAssertEqual(a.mac, "AC:CC:8E:0A:0B:0C")
        XCTAssertEqual(b.mac, "")
        XCTAssertLessThan(b.ipSortKey, a.ipSortKey)
    }

    func testDevicesWithoutALoginSortFirst() {
        func device(_ state: AuthState, _ fit: LoginFit) -> Device {
            var d = Device(ip: "10.0.0.1"); d.authState = state; d.loginFit = fit
            return d
        }
        for d in [device(.needsLogin, .unknown), device(.loginFailed, .unknown), device(.anonymous, .missing), device(.anonymous, .refused)] {
            XCTAssertEqual(d.loginSortKey, 0)
            XCTAssertFalse(d.hasLogin)
        }
        XCTAssertEqual(device(.authenticated, .unknown).loginSortKey, 1)
        XCTAssertEqual(device(.anonymous, .fits).loginSortKey, 1)
        XCTAssertEqual(device(.anonymous, .unknown).loginSortKey, 2)
    }

    func testWebURLPrefersHTTPSOnlyWhenNoHTTP() {
        var d = Device(ip: "192.168.1.5")
        d.httpsPort = 443
        XCTAssertEqual(d.webURL?.absoluteString, "https://192.168.1.5")
        d.httpPort = 80
        XCTAssertEqual(d.webURL?.absoluteString, "http://192.168.1.5")
    }

    func testHTTPSURLKeepsCustomPort() {
        var d = Device(ip: "192.168.1.5")
        XCTAssertEqual(d.httpsURL?.absoluteString, "https://192.168.1.5")
        d.httpsPort = 8443
        XCTAssertEqual(d.httpsURL?.absoluteString, "https://192.168.1.5:8443")
    }

    func testProbeMatchParsing() {
        let xml = """
        <s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery"><s:Body><d:ProbeMatches><d:ProbeMatch>
        <d:Scopes>onvif://www.onvif.org/name/AXIS%20Q1656 onvif://www.onvif.org/hardware/Q1656</d:Scopes>
        <d:XAddrs>http://192.168.1.20/onvif/device_service http://[fe80::1]/onvif/device_service</d:XAddrs>
        </d:ProbeMatch></d:ProbeMatches></s:Body></s:Envelope>
        """
        let d = WSDiscoveryScanner.parseProbeMatch(Data(xml.utf8), senderIP: "192.168.1.20")
        XCTAssertEqual(d?.name, "AXIS Q1656")
        XCTAssertEqual(d?.model, "Q1656")
        XCTAssertEqual(d?.httpPort, 80)
        XCTAssertTrue(d?.isAxis ?? false)
    }

    func testVAPIXParsingAndApply() throws {
        let json = #"{"apiVersion":"1.3","data":{"propertyList":{"Brand":"AXIS","ProdNbr":"M3106-L Mk II","ProdFullName":"AXIS M3106-L Mk II Network Camera","ProdType":"Network Camera","SerialNumber":"ACCC8E112233","Version":"11.11.73"}}}"#
        let info = try XCTUnwrap(VAPIXClient.parse(Data(json.utf8)))
        var d = Device(ip: "10.1.1.1"); d.model = "guess"
        d.apply(info)
        XCTAssertEqual(d.model, "M3106-L Mk II")
        XCTAssertEqual(d.firmware, "11.11.73")
        XCTAssertEqual(d.name, "AXIS M3106-L Mk II Network Camera")
        XCTAssertTrue(d.sources.contains(.vapix))
    }

    func testSSDPHeaders() {
        let h = SSDPScanner.parseHeaders("HTTP/1.1 200 OK\r\nLOCATION: http://10.0.0.2:49152/rootdesc1.xml\r\nST: upnp:rootdevice\r\n\r\n")
        XCTAssertEqual(h["location"], "http://10.0.0.2:49152/rootdesc1.xml")
    }

    func testParamCgiParsing() {
        let body = "root.Brand.Brand=AXIS\nroot.Brand.ProdNbr=T8524\nroot.Brand.ProdType=Network Switch\nroot.Properties.Firmware.Version=2.6.3\nroot.Properties.System.SerialNumber=ACCC8E000001\n"
        let info = VAPIXClient.parseParams(Data(body.utf8))
        XCTAssertEqual(info?.firmware, "2.6.3")
        XCTAssertEqual(info?.model, "T8524")
        XCTAssertNil(VAPIXClient.parseParams(Data("# Error: Error -1 getting param in group 'root.Brand'".utf8)))
    }

    func testLegacyCredentialsDecodeWithoutID() throws {
        let legacy = try JSONDecoder().decode(Credentials.self, from: Data(#"{"username":"root","password":"pw"}"#.utf8))
        XCTAssertEqual(legacy.username, "root")
        XCTAssertTrue(legacy.sameLogin(as: Credentials(username: "root", password: "pw")))
    }
}
