import Darwin
import Foundation

struct UDPResponse {
    let data: Data
    let senderIP: String
}

/// Sends a multicast datagram out of every active IPv4 interface and collects unicast replies.
/// Plain BSD sockets are used because Network.framework multicast groups need an Apple entitlement.
enum UDPMulticast {
    static func probe(payloads: [Data], group: String, port: UInt16, listenFor duration: TimeInterval) async -> [UDPResponse] {
        await Task.detached(priority: .userInitiated) {
            probeSync(payloads: payloads, group: group, port: port, duration: duration)
        }.value
    }

    private static func probeSync(payloads: [Data], group: String, port: UInt16, duration: TimeInterval) -> [UDPResponse] {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return [] }
        defer { close(fd) }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var ttl: UInt8 = 4
        setsockopt(fd, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, socklen_t(MemoryLayout<UInt8>.size))
        var timeout = timeval(tv_sec: 0, tv_usec: 200_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var local = sockaddr_in()
        local.sin_family = sa_family_t(AF_INET)
        local.sin_addr.s_addr = INADDR_ANY
        local.sin_port = 0
        let bound = withUnsafePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { return [] }

        var dest = sockaddr_in()
        dest.sin_family = sa_family_t(AF_INET)
        dest.sin_port = port.bigEndian
        inet_pton(AF_INET, group, &dest.sin_addr)

        func sendAll() {
            let interfaces = activeIPv4Interfaces()
            for iface in interfaces.isEmpty ? [in_addr(s_addr: INADDR_ANY)] : interfaces {
                var ifAddr = iface
                setsockopt(fd, IPPROTO_IP, IP_MULTICAST_IF, &ifAddr, socklen_t(MemoryLayout<in_addr>.size))
                for payload in payloads {
                    payload.withUnsafeBytes { buf in
                        withUnsafePointer(to: &dest) {
                            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                                _ = sendto(fd, buf.baseAddress, buf.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                            }
                        }
                    }
                }
            }
        }

        // UDP is lossy; send once now and again shortly after.
        sendAll()
        var resent = false
        let start = Date()
        var results: [UDPResponse] = []
        var buffer = [UInt8](repeating: 0, count: 65_536)

        while Date().timeIntervalSince(start) < duration, !Task.isCancelled {
            if !resent, Date().timeIntervalSince(start) > 0.6 {
                sendAll()
                resent = true
            }
            var from = sockaddr_in()
            var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &buffer, buffer.count, 0, $0, &fromLen)
                }
            }
            guard n > 0 else { continue }
            var addrBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &from.sin_addr, &addrBuf, socklen_t(INET_ADDRSTRLEN))
            results.append(UDPResponse(data: Data(buffer[0..<n]), senderIP: String(cString: addrBuf)))
        }
        return results
    }

    static func activeIPv4Interfaces() -> [in_addr] {
        var result: [in_addr] = []
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return [] }
        defer { freeifaddrs(ifap) }
        var seen = Set<UInt32>()
        for ptr in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(ptr.pointee.ifa_flags)
            guard let sa = ptr.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0, flags & IFF_MULTICAST != 0 else { continue }
            let addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            if seen.insert(addr.s_addr).inserted { result.append(addr) }
        }
        return result
    }
}
