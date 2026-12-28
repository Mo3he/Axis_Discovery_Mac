import AppKit
import SwiftUI

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

enum AutoRefresh: Int, CaseIterable, Identifiable {
    case off = 0, s15 = 15, s30 = 30, m1 = 60, m5 = 300
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .off: "Off"
        case .s15: "Every 15 seconds"
        case .s30: "Every 30 seconds"
        case .m1: "Every minute"
        case .m5: "Every 5 minutes"
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched via `swift run` (no bundle): become a regular foreground app.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        let stored = UserDefaults.standard.string(forKey: "appearance") ?? AppAppearance.system.rawValue
        (AppAppearance(rawValue: stored) ?? .system).apply()
    }
}

@main
struct AxisDiscoveryApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var engine = DiscoveryEngine()
    @State private var updates = UpdateChecker()
    @State private var exported = ExportedDevices()

    var body: some Scene {
        Window("Axis Discovery", id: "main") {
            ContentView()
                .environment(engine)
                .environment(updates)
                .environment(exported)
                .frame(minWidth: 760, minHeight: 360)
        }
        .defaultSize(width: 1100, height: 560)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Task { await updates.checkFromMenu() } }
            }
            CommandGroup(replacing: .importExport) {
                ExportButton(exported: exported)
            }
            CommandGroup(replacing: .newItem) {
                Button("Refresh") { Task { await engine.scan(forceEnrich: true) } }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }

        Settings {
            SettingsView()
                .environment(engine)
        }
    }
}

struct SettingsView: View {
    @AppStorage("appearance") private var appearance: AppAppearance = .system
    @AppStorage("autoRefresh") private var autoRefresh: AutoRefresh = .s30
    @AppStorage("axisOnly") private var axisOnly = true
    @AppStorage(BrowserChoice.defaultsKey) private var browser = BrowserChoice.systemDefault
    @AppStorage(UpdateCheck.automaticKey) private var checkForUpdates = true
    @AppStorage(LoginPolicy.streamLoginKey) private var streamLogin = false
    @State private var browsers: [Browser] = []

    var body: some View {
        Form {
            Picker("Appearance", selection: $appearance) {
                ForEach(AppAppearance.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.inline)
            Picker("Auto-refresh", selection: $autoRefresh) {
                ForEach(AutoRefresh.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Show only Axis devices", isOn: $axisOnly)
            Picker("Open web pages in", selection: browserSelection) {
                Text("Default browser").tag(BrowserChoice.systemDefault)
                Divider()
                ForEach(browsers) { Text($0.name).tag($0.id) }
            }
            Toggle("Check for updates automatically", isOn: $checkForUpdates)
                .help("Asks github.com once a day whether there is a newer version")
            Section("Live stream") {
                Toggle("Pass the login to the video player", isOn: $streamLogin)
                Label {
                    Text("**Not secure:** the password is visible to the player and its history, and may be sent over the network unencrypted.")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Text("Uses the login you set for the device, or the shared login that works on it. Otherwise, and when this is off, the player asks for the login itself.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Logins") {
                LoginsView(showsDoneButton: false)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .onChange(of: appearance) { _, new in new.apply() }
        .onAppear { browsers = LinkOpener.installedBrowsers() }
        // Browsers may have been added or removed while the app was in the background.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            browsers = LinkOpener.installedBrowsers()
        }
    }

    private var browserSelection: Binding<String> {
        Binding { BrowserChoice.selection(stored: browser, installed: browsers) } set: { browser = $0 }
    }
}
