import Foundation
import Observation

@MainActor
@Observable
final class DiscoveryEngine {
    private(set) var devices: [String: Device] = [:]
    private(set) var isScanning = false
    private(set) var lastScan: Date?

    @ObservationIgnored private let bonjour = BonjourScanner()
    @ObservationIgnored private var policy = ScanPolicy()
    @ObservationIgnored private var enriching: Set<String> = []
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    /// Devices whose saved login was looked for since the app started, the logins changed or the user pressed Refresh.
    @ObservationIgnored private var loginChecked: Set<String> = []
    /// Counts login changes, to notice one that happens while a device is being asked.
    @ObservationIgnored private var loginChanges = 0

    var deviceList: [Device] { Array(devices.values) }

    init() {
        bonjour.onDevice = { [weak self] device in
            MainActor.assumeIsolated { self?.ingest(device) }
        }
    }

    /// Rescans the network. Devices stay visible during the scan and are removed only after
    /// no protocol has reported them for two scans in a row, so auto-refresh doesn't flicker.
    func scan(forceEnrich: Bool = false) async {
        if let scanTask {
            await scanTask.value
            return
        }
        let task = Task { await performScan(forceEnrich: forceEnrich) }
        scanTask = task
        await task.value
        scanTask = nil
    }

    private func performScan(forceEnrich: Bool) async {
        isScanning = true
        defer { isScanning = false }
        let scanStart = Date()
        if forceEnrich {
            policy.forgetAll()
            loginChecked.removeAll()
            CredentialStore.forgetRefused()
        }
        // Ask known devices for their details again when they are due.
        for ip in devices.keys { enrichIfNeeded(ip) }

        bonjour.start()
        async let ssdp = SSDPScanner.scan()
        async let onvif = WSDiscoveryScanner.scan()

        for device in await ssdp { ingest(device) }
        for device in await onvif { ingest(device) }

        // Give Bonjour resolution a little longer than the UDP probes.
        try? await Task.sleep(for: .seconds(1.5))
        bonjour.stop()

        while !enriching.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }

        for (ip, device) in devices where device.lastSeen < scanStart {
            if policy.missed(ip) {
                devices[ip] = nil
                loginChecked.remove(CredentialStore.deviceKey(for: device))
            }
        }
        lastScan = .now
    }

    private func ingest(_ incoming: Device) {
        var device = incoming
        device.lastSeen = .now
        policy.seen(device.ip)
        if var existing = devices[device.ip] {
            let wasAxis = existing.isAxis
            existing.merge(device)
            // Bonjour carries the user-assigned name and TXT model, which beat SSDP/ONVIF defaults.
            // Devices may advertise both a custom and a default "AXIS <model> - <serial>" name; keep the custom one.
            if device.sources.contains(.bonjour) {
                let incomingIsDefault = device.name.lowercased().hasPrefix("axis ")
                let existingIsCustom = !existing.name.isEmpty && !existing.name.lowercased().hasPrefix("axis ")
                if !device.name.isEmpty, !(incomingIsDefault && existingIsCustom) { existing.name = device.name }
                if !device.model.isEmpty, !existing.sources.contains(.vapix) { existing.model = device.model }
            }
            devices[device.ip] = existing
            // Shared logins were held back while it was not known to be an Axis device.
            if !wasAxis, existing.isAxis, existing.authState == .needsLogin { policy.forget(device.ip) }
        } else {
            devices[device.ip] = device
        }
        enrichIfNeeded(device.ip)
    }

    private func enrichIfNeeded(_ ip: String) {
        guard let device = devices[ip], policy.shouldQuery(ip), !enriching.contains(ip) else { return }
        // Only query things that look like Axis or that we know nothing about.
        guard device.isAxis || device.manufacturer.isEmpty else { return }
        enriching.insert(ip)
        let changes = loginChanges
        Task {
            var result = await VAPIXClient.deviceInfo(for: device)
            var state: AuthState = .anonymous
            var triedAsAxis = true
            if case .unauthorized = result {
                let target = devices[ip] ?? device
                triedAsAxis = target.isAxis
                (result, state) = await tryLogins(on: target)
            }
            var fit: LoginFit?
            if case .info(let info) = result, state == .anonymous {
                var target = devices[ip] ?? device
                target.apply(info)
                let key = CredentialStore.deviceKey(for: target)
                if target.isAxis, !loginChecked.contains(key) {
                    fit = await findLogin(for: target)
                    if fit != nil { loginChecked.insert(key) }
                }
            }
            enriching.remove(ip)
            switch result {
            case .info: policy.queried(ip, .answered)
            case .unauthorized: policy.queried(ip, .locked)
            case .unavailable:
                policy.queried(ip, [.needsLogin, .loginFailed].contains(state) ? .locked : .failed)
            }
            // Whatever was found belongs to the old logins: look again.
            defer {
                if changes != loginChanges {
                    loginChecked.removeAll()
                    policy.forget(ip)
                    enrichIfNeeded(ip)
                }
            }
            guard var current = devices[ip] else { return }
            if let fit { current.loginFit = fit } else if state != .anonymous { current.loginFit = .unknown }
            if case .info(let info) = result {
                current.apply(info)
                current.authState = state
            } else if state != .anonymous {
                current.authState = state
            }
            devices[ip] = current
            // Identified as Axis while we were asking: try again at the next scan, now with shared logins.
            if !triedAsAxis, current.isAxis, state == .needsLogin { policy.forget(ip) }
        }
    }

    /// Tries the saved logins this device has not refused before.
    private func tryLogins(on device: Device) async -> (VAPIXResult, AuthState) {
        let (trial, known) = await runLogins(on: device)
        if trial.accepted != nil { return (trial.result, .authenticated) }
        switch trial.result {
        case .info: return (trial.result, .anonymous)
        case .unavailable: return (trial.result, .needsLogin)
        // Nothing sent means the user has to set a login for this device, not that one was wrong.
        case .unauthorized: return (trial.result, known ? .loginFailed : .needsLogin)
        }
    }

    /// Finds the saved login for a device that shows its details without one.
    /// Returns nil when the device stopped answering, so that it is checked again later.
    private func findLogin(for device: Device) async -> LoginFit? {
        let (trial, known) = await runLogins(on: device)
        if trial.accepted != nil { return .fits }
        switch trial.result {
        case .info: return .unknown
        case .unavailable: return nil
        case .unauthorized: return known ? .refused : .missing
        }
    }

    /// Also tells whether the device refused a login, now or before.
    private func runLogins(on device: Device) async -> (trial: VAPIXClient.LoginTrial, refused: Bool) {
        let before = CredentialStore.refused(by: device)
        let all = CredentialStore.candidates(for: device)
        let trial = await VAPIXClient.tryLogins(all.filter { !before.contains($0.login.id.uuidString) }, on: device)
        CredentialStore.rememberRefused(trial.refused, by: device)
        if let accepted = trial.accepted {
            // The serial number may be known only now.
            var opened = device
            if case .info(let info) = trial.result { opened.apply(info) }
            CredentialStore.rememberWorkingLogin(accepted.credentials, for: opened)
            if accepted.isOwn, let pinned = accepted.pinned, pinned != accepted.credentials.pinnedCertificate {
                CredentialStore.pinCertificate(pinned, for: opened)
            }
        }
        return (trial, !trial.refused.isEmpty || all.contains { before.contains($0.login.id.uuidString) })
    }

    var lockedCount: Int {
        devices.values.filter { $0.isAxis && $0.lacksLogin }.count
    }

    /// Re-query devices after credentials change: all that may use them, or specific devices.
    func retryLogin(for ips: Set<String>? = nil) {
        loginChanges += 1
        loginChecked.removeAll()
        let targets = ips ?? Set(devices.values.filter { $0.isAxis || $0.isLocked }.map(\.ip))
        for ip in targets {
            policy.forget(ip)
            enrichIfNeeded(ip)
        }
    }
}
