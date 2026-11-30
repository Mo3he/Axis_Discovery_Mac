import Foundation
import Observation

@MainActor
@Observable
final class DiscoveryEngine {
    private(set) var devices: [String: Device] = [:]
    private(set) var isScanning = false
    private(set) var lastScan: Date?

    @ObservationIgnored private let bonjour = BonjourScanner()
    @ObservationIgnored private var enriched: Set<String> = []
    @ObservationIgnored private var enriching: Set<String> = []
    @ObservationIgnored private var scanTask: Task<Void, Never>?

    var deviceList: [Device] { Array(devices.values) }

    init() {
        bonjour.onDevice = { [weak self] device in
            MainActor.assumeIsolated { self?.ingest(device) }
        }
    }

    /// Rescans the network. Devices stay visible during the scan and are removed afterwards
    /// only if no protocol reported them, so auto-refresh doesn't flicker.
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
        if forceEnrich { enriched.removeAll() }

        bonjour.start()
        async let ssdp = SSDPScanner.scan()
        async let onvif = WSDiscoveryScanner.scan()

        for device in await ssdp { ingest(device) }
        for device in await onvif { ingest(device) }

        // Give Bonjour resolution a little longer than the UDP probes.
        try? await Task.sleep(for: .seconds(1.5))
        bonjour.stop()

        while !enriching.isEmpty { try? await Task.sleep(for: .milliseconds(200)) }

        devices = devices.filter { $0.value.lastSeen >= scanStart }
        lastScan = .now
    }

    private func ingest(_ incoming: Device) {
        var device = incoming
        device.lastSeen = .now
        if var existing = devices[device.ip] {
            // Re-sightings refresh discovery data but keep VAPIX-verified fields.
            if existing.sources.contains(.vapix) {
                existing.merge(device)
            } else {
                device.merge(existing)
                device.sources.formUnion(existing.sources)
                existing = device
            }
            devices[device.ip] = existing
        } else {
            devices[device.ip] = device
        }
        enrichIfNeeded(device.ip)
    }

    private func enrichIfNeeded(_ ip: String) {
        guard let device = devices[ip], !enriched.contains(ip), !enriching.contains(ip) else { return }
        // Only query things that look like Axis or that we know nothing about.
        guard device.isAxis || device.manufacturer.isEmpty else { return }
        enriching.insert(ip)
        Task {
            let info = await VAPIXClient.basicDeviceInfo(for: device)
            enriching.remove(ip)
            enriched.insert(ip)
            if let info, var current = devices[ip] {
                current.apply(info)
                devices[ip] = current
            }
        }
    }
}
