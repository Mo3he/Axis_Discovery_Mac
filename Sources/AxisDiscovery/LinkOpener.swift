import AppKit
import UniformTypeIdentifiers

/// Every link the app opens goes through here.
enum LinkOpener {
    static func installedBrowsers() -> [Browser] {
        let workspace = NSWorkspace.shared
        return BrowserChoice.browsers(
            httpsApps: workspace.urlsForApplications(toOpen: URL(string: "https://example.com")!),
            htmlApps: workspace.urlsForApplications(toOpen: UTType.html)
        ) { app in
            guard let id = Bundle(url: app)?.bundleIdentifier else { return nil }
            var name = FileManager.default.displayName(atPath: app.path)
            if name.hasSuffix(".app") { name.removeLast(4) }
            return Browser(id: id, name: name)
        }
    }

    /// Web pages open in the chosen browser; other links (RTSP, SSH) in their usual app.
    static func open(_ url: URL) {
        let chosen = UserDefaults.standard.string(forKey: BrowserChoice.defaultsKey) ?? BrowserChoice.systemDefault
        let app = BrowserChoice.application(for: url, chosen: chosen) {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
        }
        guard let app else {
            NSWorkspace.shared.open(url)
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            // The browser could not be started, for example because it was just removed.
            if error != nil {
                NSWorkspace.shared.open(url)
            }
        }
    }
}
