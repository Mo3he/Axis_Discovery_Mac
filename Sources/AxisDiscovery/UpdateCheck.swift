import Foundation

/// A release that is newer than the running app.
struct AvailableUpdate: Equatable {
    let version: String
    let page: URL
}

/// The rules of the update check, kept free of AppKit and the network so they can be tested.
enum UpdateCheck {
    static let automaticKey = "checkForUpdates"
    static let lastCheckKey = "lastUpdateCheck"
    static let foundVersionKey = "updateVersion"
    static let foundPageKey = "updatePage"
    static let dismissedKey = "dismissedUpdate"

    static let interval: TimeInterval = 24 * 60 * 60
    static let latestRelease = URL(string: "https://api.github.com/repos/Mo3he/Axis_Discovery_Mac/releases/latest")!

    enum Answer: Equatable {
        case newer(AvailableUpdate)
        case upToDate
        /// The answer can't be read, or points somewhere else.
        case unusable
    }

    /// "v1.10.0" or "1.10.0" as numbers; nil for anything else.
    static func numbers(_ version: String) -> [Int]? {
        var text = Substring(version)
        if text.first == "v" || text.first == "V" { text = text.dropFirst() }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count) else { return nil }
        let values = parts.compactMap { part in
            part.allSatisfy { ("0"..."9").contains($0) } ? Int(part) : nil
        }
        return values.count == parts.count ? values : nil
    }

    static func isNewer(_ version: String, than current: String) -> Bool {
        guard let a = numbers(version), let b = numbers(current) else { return false }
        let length = max(a.count, b.count)
        func padded(_ n: [Int]) -> [Int] { n + Array(repeating: 0, count: length - n.count) }
        return padded(b).lexicographicallyPrecedes(padded(a))
    }

    /// Only pages of this project on GitHub are ever opened.
    static func isProjectPage(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host == "github.com",
              parts.user == nil, parts.password == nil, parts.port == nil else { return false }
        let path = parts.percentEncodedPath
        return path.hasPrefix("/Mo3he/Axis_Discovery_Mac/")
            && !path.contains("%") && !path.split(separator: "/").contains("..")
    }

    /// Reads GitHub's "latest release" answer.
    static func read(_ data: Data, current: String) -> Answer {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String, numbers(tag) != nil, numbers(current) != nil,
              let address = json["html_url"] as? String, let page = URL(string: address),
              isProjectPage(page) else { return .unusable }
        if json["draft"] as? Bool == true || json["prerelease"] as? Bool == true { return .upToDate }
        guard isNewer(tag, than: current) else { return .upToDate }
        let version = tag.first == "v" || tag.first == "V" ? String(tag.dropFirst()) : tag
        return .newer(AvailableUpdate(version: version, page: page))
    }

    /// Once a day. A date in the future means the clock was moved, so check again.
    static func isDue(last: Date?, now: Date = .now) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= interval || last > now
    }

    /// The notice for a release found earlier, unless it was dismissed or is installed by now.
    static func notice(version: String?, page: String?, current: String, dismissed: String?) -> AvailableUpdate? {
        guard let version, version != dismissed, isNewer(version, than: current),
              let page, let url = URL(string: page), isProjectPage(url) else { return nil }
        return AvailableUpdate(version: version, page: url)
    }
}
