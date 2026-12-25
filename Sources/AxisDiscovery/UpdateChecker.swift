import AppKit
import Observation
import SwiftUI

/// Asks GitHub whether there is a newer release. Nothing is downloaded or installed.
@MainActor
@Observable
final class UpdateChecker {
    private(set) var notice: AvailableUpdate?

    /// Its own session, with the normal certificate checks: the one for cameras trusts
    /// self-signed certificates and must not be used here. No cookies, cache or logins.
    @ObservationIgnored private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 10
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        // Replace the defaults, which name the macOS network version and the user's languages.
        config.httpAdditionalHeaders = [
            "User-Agent": "update-check",
            "Accept": "application/vnd.github+json",
            "Accept-Language": "en",
        ]
        return URLSession(configuration: config)
    }()

    private var defaults: UserDefaults { .standard }
    private var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    /// Runs as long as the window: shows what is already known and, if allowed, checks once a day.
    func run(automatic: Bool) async {
        guard automatic else {
            notice = nil
            return
        }
        updateNotice()
        while !Task.isCancelled {
            if UpdateCheck.isDue(last: defaults.object(forKey: UpdateCheck.lastCheckKey) as? Date) {
                _ = await check()
            }
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    /// The menu command: always says what came of it.
    func checkFromMenu() async {
        let answer = await check()
        let alert = NSAlert()
        switch answer {
        case .newer(let update):
            alert.messageText = "Axis Discovery \(update.version) is available"
            alert.informativeText = "You have version \(currentVersion)."
            alert.addButton(withTitle: "Open Release Page")
            alert.addButton(withTitle: "Later")
            if alert.runModal() == .alertFirstButtonReturn { LinkOpener.open(update.page) }
            return
        case .upToDate:
            alert.messageText = "Axis Discovery is up to date"
            alert.informativeText = "Version \(currentVersion) is the newest release."
        case .unusable:
            alert.messageText = "Could not check for updates"
            alert.informativeText = "Check the internet connection and try again later."
        }
        alert.runModal()
    }

    func dismiss() {
        defaults.set(notice?.version, forKey: UpdateCheck.dismissedKey)
        notice = nil
    }

    private func check() async -> UpdateCheck.Answer {
        // Noted before asking, so a failed check is not repeated until the next day.
        defaults.set(Date.now, forKey: UpdateCheck.lastCheckKey)
        guard let (data, response) = try? await session.data(from: UpdateCheck.latestRelease),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return .unusable }
        let answer = UpdateCheck.read(data, current: currentVersion)
        switch answer {
        case .newer(let update):
            defaults.set(update.version, forKey: UpdateCheck.foundVersionKey)
            defaults.set(update.page.absoluteString, forKey: UpdateCheck.foundPageKey)
        case .upToDate:
            defaults.removeObject(forKey: UpdateCheck.foundVersionKey)
            defaults.removeObject(forKey: UpdateCheck.foundPageKey)
        case .unusable:
            break
        }
        if defaults.object(forKey: UpdateCheck.automaticKey) as? Bool ?? true { updateNotice() }
        return answer
    }

    private func updateNotice() {
        notice = UpdateCheck.notice(
            version: defaults.string(forKey: UpdateCheck.foundVersionKey),
            page: defaults.string(forKey: UpdateCheck.foundPageKey),
            current: currentVersion,
            dismissed: defaults.string(forKey: UpdateCheck.dismissedKey))
    }
}

/// The small bar above the status bar.
struct UpdateNotice: View {
    let update: AvailableUpdate
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(.tint)
            Text("Axis Discovery \(update.version) is available")
            Button("Open Release Page") { LinkOpener.open(update.page) }
                .controlSize(.small)
            Spacer()
            Button(action: onDismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .help("Don't show this version again")
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}
