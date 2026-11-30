import Foundation

/// ONVIF WS-Discovery probe (finds cameras, encoders and AXIS Camera Station servers).
enum WSDiscoveryScanner {
    static func scan(duration: TimeInterval = 3) async -> [Device] {
        let types = [
            ("dn", "http://www.onvif.org/ver10/network/wsdl", "NetworkVideoTransmitter"),
            ("tds", "http://www.onvif.org/ver10/device/wsdl", "Device"),
        ]
        let payloads = types.map { prefix, ns, type in
            Data("""
            <?xml version="1.0" encoding="UTF-8"?>\
            <s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" \
            xmlns:a="http://schemas.xmlsoap.org/ws/2004/08/addressing" \
            xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery" xmlns:\(prefix)="\(ns)">\
            <s:Header><a:MessageID>uuid:\(UUID().uuidString.lowercased())</a:MessageID>\
            <a:To s:mustUnderstand="1">urn:schemas-xmlsoap-org:ws:2005:04:discovery</a:To>\
            <a:Action s:mustUnderstand="1">http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</a:Action>\
            </s:Header><s:Body><d:Probe><d:Types>\(prefix):\(type)</d:Types></d:Probe></s:Body></s:Envelope>
            """.utf8)
        }
        let responses = await UDPMulticast.probe(payloads: payloads, group: "239.255.255.250", port: 3702, listenFor: duration)

        var devices: [String: Device] = [:]
        for response in responses {
            guard let device = parseProbeMatch(response.data, senderIP: response.senderIP) else { continue }
            if devices[device.ip] == nil { devices[device.ip] = device } else { devices[device.ip]!.merge(device) }
        }
        return Array(devices.values)
    }

    static func parseProbeMatch(_ data: Data, senderIP: String) -> Device? {
        let fields = XMLFields.firstValues(in: data, for: ["XAddrs", "Scopes"])
        guard fields["XAddrs"] != nil || fields["Scopes"] != nil else { return nil }

        var device = Device(ip: senderIP)
        device.sources = [.onvif]

        let xaddrs = (fields["XAddrs"] ?? "").split(separator: " ").compactMap { URL(string: String($0)) }
        // Prefer the XAddr matching the sender; it's the address that actually answered.
        if let match = xaddrs.first(where: { $0.host == senderIP }) ?? xaddrs.first(where: { isIPv4($0.host) }) {
            if let host = match.host, host != senderIP, isIPv4(host) { device.ip = host }
            if match.scheme == "https" { device.httpsPort = match.port ?? 443 }
            else { device.httpPort = match.port ?? 80 }
        }

        for scope in (fields["Scopes"] ?? "").split(whereSeparator: \.isWhitespace) {
            let value = String(scope)
            func tail(_ key: String) -> String? {
                guard let range = value.range(of: "onvif://www.onvif.org/\(key)/") else { return nil }
                return value[range.upperBound...].removingPercentEncoding ?? String(value[range.upperBound...])
            }
            if let name = tail("name"), device.name.isEmpty { device.name = name }
            if let hw = tail("hardware"), device.model.isEmpty { device.model = hw }
            if let mac = tail("MAC") ?? tail("macaddress"), device.serial.isEmpty {
                device.serial = mac.uppercased().filter(\.isHexDigit)
            }
        }
        if device.name.lowercased().hasPrefix("axis") { device.manufacturer = "AXIS" }
        return device
    }

    private static func isIPv4(_ host: String?) -> Bool {
        guard let host else { return false }
        var addr = in_addr()
        return inet_pton(AF_INET, host, &addr) == 1
    }
}
