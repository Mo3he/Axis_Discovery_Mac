import Foundation

/// SSDP / UPnP discovery: M-SEARCH, then fetch each device description XML.
enum SSDPScanner {
    static func scan(duration: TimeInterval = 3) async -> [Device] {
        let targets = ["urn:axis-com:service:BasicService:1", "upnp:rootdevice"]
        let payloads = targets.map { st in
            Data("""
            M-SEARCH * HTTP/1.1\r
            HOST: 239.255.255.250:1900\r
            MAN: "ssdp:discover"\r
            MX: 2\r
            ST: \(st)\r
            \r

            """.utf8)
        }
        let responses = await UDPMulticast.probe(payloads: payloads, group: "239.255.255.250", port: 1900, listenFor: duration)

        var locations: [String: URL] = [:] // ip -> description URL
        for response in responses {
            guard let text = String(data: response.data, encoding: .utf8),
                  let location = parseHeaders(text)["location"], let url = URL(string: location) else { continue }
            if locations[response.senderIP] == nil { locations[response.senderIP] = url }
        }

        return await withTaskGroup(of: Device?.self) { group in
            for (ip, url) in locations {
                group.addTask { await fetchDescription(ip: ip, url: url) }
            }
            var devices: [Device] = []
            for await device in group { if let device { devices.append(device) } }
            return devices
        }
    }

    static func parseHeaders(_ response: String) -> [String: String] {
        var headers: [String: String] = [:]
        for line in response.components(separatedBy: "\r\n").dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return headers
    }

    private static func fetchDescription(ip: String, url: URL) async -> Device? {
        var request = URLRequest(url: url, timeoutInterval: 3)
        request.httpMethod = "GET"
        guard let (data, _) = try? await LocalHTTP.session.data(for: request) else { return nil }
        let fields = XMLFields.firstValues(in: data, for: ["friendlyName", "manufacturer", "modelName", "modelNumber", "serialNumber", "presentationURL"])

        var device = Device(ip: ip)
        device.name = fields["friendlyName"] ?? ""
        device.manufacturer = fields["manufacturer"] ?? ""
        device.model = fields["modelNumber"] ?? fields["modelName"] ?? ""
        device.serial = fields["serialNumber"] ?? ""
        if let presentation = fields["presentationURL"].flatMap(URL.init(string:)), presentation.host != nil {
            if presentation.scheme == "https" { device.httpsPort = presentation.port ?? 443 }
            else { device.httpPort = presentation.port ?? 80 }
        }
        device.sources = [.ssdp]
        return device
    }
}

/// Collects the first text value of selected XML elements, ignoring namespaces.
final class XMLFields: NSObject, XMLParserDelegate {
    private let wanted: Set<String>
    private var current: String?
    private var buffer = ""
    private(set) var values: [String: String] = [:]

    private init(wanted: Set<String>) { self.wanted = wanted }

    static func firstValues(in data: Data, for names: Set<String>) -> [String: String] {
        let collector = XMLFields(wanted: names)
        let parser = XMLParser(data: data)
        parser.delegate = collector
        parser.parse()
        return collector.values
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if wanted.contains(local), values[local] == nil {
            current = local
            buffer = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if current != nil { buffer += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
        if local == current {
            let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty { values[local] = value }
            current = nil
        }
    }
}
