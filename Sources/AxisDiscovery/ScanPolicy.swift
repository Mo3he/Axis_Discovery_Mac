import Foundation

/// When a device leaves the list and when it is asked for its details again.
struct ScanPolicy {
    enum Outcome { case answered, locked, failed }

    static let missesBeforeRemoval = 2
    static let refreshAfter: TimeInterval = 300
    static let retryAfter: TimeInterval = 60

    private var queries: [String: (outcome: Outcome, date: Date)] = [:]
    private var misses: [String: Int] = [:]

    /// A locked device is not asked again by itself: every wrong login counts on the device.
    func shouldQuery(_ ip: String, now: Date = .now) -> Bool {
        guard let query = queries[ip] else { return true }
        switch query.outcome {
        case .answered: return now.timeIntervalSince(query.date) >= Self.refreshAfter
        case .failed: return now.timeIntervalSince(query.date) >= Self.retryAfter
        case .locked: return false
        }
    }

    mutating func queried(_ ip: String, _ outcome: Outcome, now: Date = .now) {
        queries[ip] = (outcome, now)
    }

    /// The device answered a scan. One that was away may have restarted with new firmware.
    mutating func seen(_ ip: String) {
        if misses.removeValue(forKey: ip) != nil, queries[ip]?.outcome != .locked { forget(ip) }
    }

    /// The device did not answer a whole scan. Returns true when it should leave the list.
    mutating func missed(_ ip: String) -> Bool {
        let count = (misses[ip] ?? 0) + 1
        guard count >= Self.missesBeforeRemoval else {
            misses[ip] = count
            return false
        }
        misses[ip] = nil
        forget(ip)
        return true
    }

    mutating func forget(_ ip: String) { queries[ip] = nil }
    mutating func forgetAll() { queries.removeAll() }
}
