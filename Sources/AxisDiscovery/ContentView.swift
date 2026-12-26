import AppKit
import SwiftUI

struct ContentView: View {
    @Environment(DiscoveryEngine.self) private var engine
    @Environment(UpdateChecker.self) private var updates
    @AppStorage(UpdateCheck.automaticKey) private var checkForUpdates = true
    @AppStorage("appearance") private var appearance: AppAppearance = .system
    @AppStorage("autoRefresh") private var autoRefresh: AutoRefresh = .s30
    @AppStorage("axisOnly") private var axisOnly = true
    /// Order, visibility and widths. Not in SceneStorage: macOS drops that when the app quits.
    @AppStorage("columns") private var columns = TableColumnCustomization<Device>()

    @State private var search = ""
    @State private var selection = Set<Device.ID>()
    @State private var sortOrder = [KeyPathComparator(\Device.ipSortKey)]
    @State private var loginRequest: LoginRequest?
    @State private var showingLogins = false

    private var visibleDevices: [Device] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return engine.deviceList
            .filter { !axisOnly || $0.isAxis }
            .filter { device in
                query.isEmpty || [device.name, device.ip, device.model, device.deviceType,
                                  device.serial, device.mac, device.firmware]
                    .contains { $0.lowercased().contains(query) }
            }
            .sorted(using: sortOrder)
    }

    var body: some View {
        let rows = visibleDevices
        Table(rows, selection: $selection, sortOrder: $sortOrder, columnCustomization: $columns) {
            TableColumn("Name", value: \.name) { device in
                Value(device.name)
            }
            .width(min: 140, ideal: 220)
            .customizationID("name")

            TableColumn("IP Address", value: \.ipSortKey) { device in
                IPLink(device: device)
            }
            .width(min: 100, ideal: 120)
            .customizationID("ip")

            TableColumn("Model", value: \.model) { device in
                Value(device.model)
            }
            .width(min: 80, ideal: 130)
            .customizationID("model")

            TableColumn("Type", value: \.deviceType) { device in
                Value(device.deviceType)
            }
            .width(min: 80, ideal: 130)
            .customizationID("type")

            TableColumn("Serial", value: \.serial) { device in
                Value(device.serial, monospaced: true)
            }
            .width(min: 90, ideal: 120)
            .customizationID("serial")

            TableColumn("MAC Address", value: \.mac) { device in
                Value(device.mac, monospaced: true)
            }
            .width(min: 110, ideal: 140)
            .customizationID("mac")

            TableColumn("Firmware", value: \.firmware) { device in
                FirmwareCell(device: device) { showingLogins = true }
            }
            .width(min: 70, ideal: 110)
            .customizationID("firmware")

            TableColumn("Found via", value: \.sourceText) { device in
                SourceBadges(sources: device.sources)
            }
            .width(min: 90, ideal: 170)
            .customizationID("source")
        }
        .contextMenu(forSelectionType: Device.ID.self) { ids in
            contextMenu(for: devices(for: ids))
        } primaryAction: { ids in
            devices(for: ids).compactMap(\.webURL).forEach { LinkOpener.open($0) }
        }
        .overlay { emptyState(rowCount: rows.count) }
        .searchable(text: $search, placement: .toolbar, prompt: "Name, IP, model, serial, MAC")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if let update = updates.notice {
                    UpdateNotice(update: update) { updates.dismiss() }
                }
                statusBar(count: rows.count)
            }
        }
        .toolbar { toolbar }
        .navigationTitle("Axis Discovery")
        .sheet(item: $loginRequest) { DeviceLoginSheet(request: $0).environment(engine) }
        .sheet(isPresented: $showingLogins) { LoginsView().environment(engine) }
        .task(id: autoRefresh) { await refreshLoop() }
        .task(id: checkForUpdates) { await updates.run(automatic: checkForUpdates) }
        .onCopyCommand {
            let text = devices(for: selection).map(\.tabSeparated).joined(separator: "\n")
            return [NSItemProvider(object: text as NSString)]
        }
    }

    // MARK: - Pieces

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                Task { await engine.scan(forceEnrich: true) }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .help("Scan the network now (⌘R)")
            .disabled(engine.isScanning)

            Button {
                showingLogins = true
            } label: {
                Label("Logins", systemImage: engine.lockedCount > 0 ? "key.fill" : "key")
            }
            .help(engine.lockedCount > 0
                  ? "Logins: no login that works for \(engine.lockedCount) device\(engine.lockedCount == 1 ? "" : "s")"
                  : "Logins tried on each Axis device")

            Toggle(isOn: $axisOnly) {
                Label("Axis only", systemImage: "line.3.horizontal.decrease.circle")
            }
            .help(axisOnly ? "Showing Axis devices only" : "Showing all discovered devices")

            Menu {
                Picker("Auto-refresh", selection: $autoRefresh) {
                    ForEach(AutoRefresh.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Auto-refresh", systemImage: autoRefresh == .off ? "timer" : "arrow.triangle.2.circlepath")
            }
            .help("Auto-refresh: \(autoRefresh.title)")

            Menu {
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Appearance", systemImage: appearance.symbol)
            }
            .help("Appearance: \(appearance.title)")
            .onChange(of: appearance) { _, new in new.apply() }
        }
    }

    @ViewBuilder
    private func contextMenu(for devices: [Device]) -> some View {
        if let device = devices.first, devices.count == 1 {
            Button("Open in Browser") { open(device.webURL) }
            Button("Open HTTPS in Browser") { open(device.httpsURL) }
            Divider()
            let streamLogin = CredentialStore.streamLogin(for: device)
            Button(streamLogin == nil ? "Open Live Stream (RTSP)" : "Open Live Stream (RTSP) with Login, Not Secure") {
                open(device.rtspURL(login: streamLogin))
            }
            Button("SSH as root") { open(device.sshURL) }
            Divider()
            Button("Copy IP Address") { copy(device.ip) }
            Button("Copy Serial Number") { copy(device.serial) }.disabled(device.serial.isEmpty)
            Button("Copy MAC Address") { copy(device.mac) }.disabled(device.mac.isEmpty)
            Button("Copy Row") { copy(device.tabSeparated) }
            Divider()
            Button(CredentialStore.deviceCredentials(for: device) == nil ? "Set Login…" : "Edit Login…") {
                loginRequest = LoginRequest(devices: [device])
            }
        } else if !devices.isEmpty {
            Button("Open \(devices.count) Devices in Browser") { devices.forEach { open($0.webURL) } }
            Divider()
            Button("Copy IP Addresses") { copy(devices.map(\.ip).joined(separator: "\n")) }
            Button("Copy Rows") { copy(devices.map(\.tabSeparated).joined(separator: "\n")) }
            Divider()
            Button("Set Login for \(devices.count) Devices…") { loginRequest = LoginRequest(devices: devices) }
        }
    }

    @ViewBuilder
    private func emptyState(rowCount: Int) -> some View {
        if rowCount == 0 {
            if engine.isScanning {
                ProgressView("Scanning the local network…")
            } else if !search.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                ContentUnavailableView {
                    Label("No Devices Found", systemImage: "video.slash")
                } description: {
                    Text("Check that this Mac is on the same network and that Local Network access is allowed in System Settings → Privacy & Security.")
                } actions: {
                    Button("Scan Again") { Task { await engine.scan(forceEnrich: true) } }
                }
            }
        }
    }

    private func statusBar(count: Int) -> some View {
        HStack(spacing: 8) {
            if engine.isScanning {
                ProgressView().controlSize(.small)
                Text("Scanning…")
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                if let last = engine.lastScan {
                    Text("Last scan \(last.formatted(date: .omitted, time: .standard))")
                }
            }
            Spacer()
            if autoRefresh != .off {
                Text("Auto-refresh: \(autoRefresh.title.lowercased())")
                    .foregroundStyle(.secondary)
            }
            Text("\(count) device\(count == 1 ? "" : "s")")
                .monospacedDigit()
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: - Actions

    private func refreshLoop() async {
        if engine.lastScan == nil { await engine.scan() }
        guard autoRefresh != .off else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(autoRefresh.rawValue))
            if Task.isCancelled { break }
            await engine.scan()
        }
    }

    private func devices(for ids: Set<Device.ID>) -> [Device] {
        visibleDevices.filter { ids.contains($0.id) }
    }

    private func open(_ url: URL?) {
        if let url { LinkOpener.open(url) }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

// MARK: - Cells

/// Colored text can vanish on the highlight of a selected row, so there it takes the row's own text color.
private struct RowTint: ViewModifier {
    let style: AnyShapeStyle
    @Environment(\.backgroundProminence) private var prominence

    func body(content: Content) -> some View {
        content.foregroundStyle(prominence == .increased ? AnyShapeStyle(.primary) : style)
    }
}

private extension View {
    func rowTint(_ style: some ShapeStyle) -> some View {
        modifier(RowTint(style: AnyShapeStyle(style)))
    }
}

private struct Value: View {
    let text: String
    let monospaced: Bool

    init(_ text: String, monospaced: Bool = false) {
        self.text = text
        self.monospaced = monospaced
    }

    var body: some View {
        if text.isEmpty {
            Text("—").foregroundStyle(.tertiary)
        } else {
            Text(text)
                .fontDesign(monospaced ? .monospaced : .default)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(text)
        }
    }
}

private struct FirmwareCell: View {
    let device: Device
    let onLogin: () -> Void

    var body: some View {
        if !device.firmware.isEmpty {
            HStack(spacing: 4) {
                Value(device.firmware, monospaced: true)
                if device.authState == .authenticated || device.loginFit == .fits {
                    Image(systemName: "lock.open")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help(device.authState == .authenticated ? "Read using stored login" : "A saved login fits this device")
                } else if device.lacksLogin {
                    lockButton(titled: false)
                }
            }
        } else if device.isLocked {
            lockButton(titled: true)
        } else {
            Value("")
        }
    }

    /// Next to a firmware version read earlier there is only room for the symbol.
    @ViewBuilder
    private func lockButton(titled: Bool) -> some View {
        let failed = device.authState == .loginFailed || device.loginFit == .refused
        let label = Label(failed ? "Login failed" : "Login required", systemImage: failed ? "lock.trianglebadge.exclamationmark" : "lock.fill")
            .font(.caption)
            .rowTint(failed ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
        Button(action: onLogin) {
            if titled { label } else { label.labelStyle(.iconOnly) }
        }
        .buttonStyle(.plain)
        .help(help(titled: titled, failed: failed))
    }

    private func help(titled: Bool, failed: Bool) -> String {
        let outdated = device.isLocked && !titled ? "This firmware version was read earlier and may be out of date. " : ""
        if failed {
            return outdated + "None of the saved logins worked. Click to manage logins, or right-click the device to set its own login. Refresh tries them again."
        }
        return outdated + (device.isLocked
            ? "This device only reveals its firmware after login. Click to add logins, or right-click the device and choose Set Login."
            : "There is no login for this device yet. Click to add logins, or right-click the device and choose Set Login.")
    }
}

private struct IPLink: View {
    let device: Device
    @State private var hovering = false

    var body: some View {
        Button {
            if let url = device.webURL { LinkOpener.open(url) }
        } label: {
            Text(device.ip)
                .fontDesign(.monospaced)
                .underline(hovering)
                .rowTint(.link)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .help("Open \(device.webURL?.absoluteString ?? device.ip) in the browser")
    }
}

private struct SourceBadges: View {
    let sources: Set<DiscoverySource>

    var body: some View {
        HStack(spacing: 4) {
            ForEach(sources.sorted(), id: \.self) { source in
                Text(source.rawValue)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background { Capsule().rowTint(color(for: source)).opacity(0.18) }
                    .rowTint(color(for: source))
            }
        }
    }

    private func color(for source: DiscoverySource) -> Color {
        switch source {
        case .bonjour: .blue
        case .ssdp: .purple
        case .onvif: .orange
        case .vapix: .green
        }
    }
}
