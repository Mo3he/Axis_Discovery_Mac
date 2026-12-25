import Foundation

struct Browser: Identifiable, Equatable {
    /// Bundle identifier.
    let id: String
    let name: String
}

/// Which browser opens a device's web page. Kept free of AppKit so it can be tested without a screen.
enum BrowserChoice {
    static let defaultsKey = "browser"
    /// Stored value for "use the default browser of macOS".
    static let systemDefault = ""

    /// Browsers are the apps that open both https links and HTML files; other apps that only
    /// claim https links are left out. One entry per bundle identifier, sorted by name.
    static func browsers(httpsApps: [URL], htmlApps: [URL], describe: (URL) -> Browser?) -> [Browser] {
        let htmlPaths = Set(htmlApps.map(\.path))
        var seen = Set<String>()
        return httpsApps
            .filter { htmlPaths.contains($0.path) && !$0.path.contains("/.Trash/") }
            .compactMap(describe)
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The app to open `url` with, or nil to leave it to macOS: not a web page,
    /// default browser chosen, or the chosen browser is gone.
    static func application(for url: URL, chosen: String, locate: (String) -> URL?) -> URL? {
        guard chosen != systemDefault, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        guard let app = locate(chosen), !app.path.contains("/.Trash/") else { return nil }
        return app
    }

    /// What the picker shows. The stored choice is kept, so a reinstalled browser is used again.
    static func selection(stored: String, installed: [Browser]) -> String {
        installed.contains { $0.id == stored } ? stored : systemDefault
    }
}
