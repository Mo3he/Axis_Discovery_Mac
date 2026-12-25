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
        if forceEnrich { policy.forgetAll() }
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
            if policy.missed(ip) { devices[ip] = nil }
        }
        lastScan = .now
    }

    private func ingest(_ incoming: Device) {
        var device = incoming
        device.lastSeen = .now
        policy.seen(device.ip)
        if var existing = devices[device.ip] {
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
        Task {
            var result = await VAPIXClient.deviceInfo(for: device)
            var state: AuthState = .anonymous
            if case .unauthorized = result {
                (result, state) = await tryLogins(on: devices[ip] ?? device)
            }
            enriching.remove(ip)
            switch result {
            case .info: policy.queried(ip, .answered)
            case .unauthorized: policy.queried(ip, .locked)
            case .unavailable:
                policy.queried(ip, [.needsLogin, .loginFailed].contains(state) ? .locked : .failed)
            }
            guard var current = devices[ip] else { return }
            if case .info(let info) = result {
                current.apply(info)
                current.authState = state
            } else if state != .anonymous {
                current.authState = state
            }
            devices[ip] = current
        }
    }

    /// Tries each candidate login in order; stops at the first that works or when the device stops answering.
    private func tryLogins(on device: Device) async -> (VAPIXResult, AuthState) {
        let candidates = CredentialStore.candidates(for: device)
        guard !candidates.isEmpty else { return (.unauthorized, .needsLogin) }
        for creds in candidates {
            let result = await VAPIXClient.deviceInfo(for: device, credentials: creds)
            switch result {
            case .info:
                CredentialStore.rememberWorkingLogin(creds, for: device)
                return (result, .authenticated)
            case .unauthorized:
                continue
            case .unavailable:
                return (result, .needsLogin)
            }
        }
        return (.unauthorized, .loginFailed)
    }

    var lockedCount: Int {
        devices.values.filter { $0.isAxis && [.needsLogin, .loginFailed].contains($0.authState) }.count
    }

    /// Re-query devices after credentials change (all locked ones, or a specific device).
    func retryLogin(for ips: Set<String>? = nil) {
        let targets = ips ?? Set(devices.values
            .filter { [.needsLogin, .loginFailed].contains($0.authState) }
            .map(\.ip))
        for ip in targets {
            policy.forget(ip)
            enrichIfNeeded(ip)
        }
    }
}
