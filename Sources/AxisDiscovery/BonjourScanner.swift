import Foundation

/// Bonjour/DNS-SD discovery of Axis services. NetService is used (rather than NWBrowser)
/// because it resolves both addresses and TXT records in one step. Must be used on the main thread.
final class BonjourScanner: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    static let serviceTypes = ["_axis-video._tcp.", "_vapix-http._tcp.", "_vapix-https._tcp."]

    var onDevice: ((Device) -> Void)?

    private var browsers: [NetServiceBrowser] = []
    private var services: [NetService] = []

    func start() {
        stop()
        for type in Self.serviceTypes {
            let browser = NetServiceBrowser()
            browser.delegate = self
            browser.searchForServices(ofType: type, inDomain: "local.")
            browsers.append(browser)
        }
    }

    func stop() {
        browsers.forEach { $0.stop() }
        services.forEach { $0.stop() }
        browsers.removeAll()
        services.removeAll()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 5)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard let ip = Self.preferredIPv4(from: sender.addresses ?? []) else { return }
        var device = Device(ip: ip)
        device.name = sender.name
        device.sources = [.bonjour]

        let parsed = parseAxisServiceName(sender.name)
        device.model = parsed.model
        device.serial = parsed.serial

        if let txtData = sender.txtRecordData() {
            let txt = NetService.dictionary(fromTXTRecord: txtData)
                .compactMapValues { String(data: $0, encoding: .utf8)?.trimmingCharacters(in: .whitespaces) }
            if let mac = txt["macaddress"], device.serial.isEmpty {
                device.serial = mac.uppercased().filter(\.isHexDigit)
            }
            // e.g. model="AXIS T8524", deviceDescr="AXIS T8524 Network Switch"
            if let model = txt["model"], !model.isEmpty {
                device.model = model.replacingOccurrences(of: "AXIS ", with: "", options: [.anchored, .caseInsensitive])
                device.manufacturer = "AXIS"
                if let descr = txt["deviceDescr"], descr.hasPrefix(model) {
                    device.deviceType = descr.dropFirst(model.count).trimmingCharacters(in: .whitespaces)
                }
            }
        }
        if sender.type.hasPrefix("_vapix-https") { device.httpsPort = sender.port }
        else if sender.port > 0 { device.httpPort = sender.port }
        if !parsed.serial.isEmpty || sender.name.lowercased().hasPrefix("axis") { device.manufacturer = "AXIS" }

        onDevice?(device)
    }

    /// Skips loopback; prefers routable addresses over 169.254.x.x link-local.
    static func preferredIPv4(from addresses: [Data]) -> String? {
        var ips: [String] = []
        for data in addresses {
            data.withUnsafeBytes { raw in
                guard let sa = raw.baseAddress?.assumingMemoryBound(to: sockaddr.self),
                      sa.pointee.sa_family == UInt8(AF_INET) else { return }
                var sin = raw.load(as: sockaddr_in.self)
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                inet_ntop(AF_INET, &sin.sin_addr, &buf, socklen_t(INET_ADDRSTRLEN))
                ips.append(String(cString: buf))
            }
        }
        let usable = ips.filter { !$0.hasPrefix("127.") }
        return usable.first { !$0.hasPrefix("169.254.") } ?? usable.first
    }
}
