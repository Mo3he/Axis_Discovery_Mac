import SwiftUI

struct LoginRequest: Identifiable {
    let id = UUID()
    let devices: [Device]
}

/// Per-device login override, stored in the Keychain.
struct DeviceLoginSheet: View {
    let request: LoginRequest
    @Environment(DiscoveryEngine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    @State private var username = "root"
    @State private var password = ""

    private var title: String {
        request.devices.count == 1
            ? "Login for \(request.devices[0].name.isEmpty ? request.devices[0].ip : request.devices[0].name)"
            : "Login for \(request.devices.count) Devices"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.headline)
            Text("Used to read device information (model, serial, firmware), and for the live stream if you turn that on in Settings. Stored in your Keychain. The app sends it with Digest authentication, or with Basic over HTTPS to the certificate this device showed the first time.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Form {
                TextField("Username", text: $username)
                SecureField("Password", text: $password)
            }
            HStack {
                if request.devices.contains(where: { CredentialStore.deviceCredentials(for: $0) != nil }) {
                    Button("Remove Login", role: .destructive) {
                        save(nil)
                    }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    save(Credentials(username: username, password: password))
                }
                .keyboardShortcut(.defaultAction)
                .disabled(username.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear {
            if request.devices.count == 1, let existing = CredentialStore.deviceCredentials(for: request.devices[0]) {
                username = existing.username
                password = existing.password
            }
        }
    }

    private func save(_ credentials: Credentials?) {
        request.devices.forEach { CredentialStore.setDeviceCredentials(credentials, for: $0) }
        engine.retryLogin(for: Set(request.devices.map(\.ip)))
        dismiss()
    }
}

/// Shared logins, tried in order on every Axis device.
struct LoginsView: View {
    var showsDoneButton = true
    @Environment(DiscoveryEngine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    @State private var logins: [Credentials] = []
    @State private var newUsername = "root"
    @State private var newPassword = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsDoneButton {
                Text("Logins").font(.headline)
            }
            Text("The logins are tried in order on each Axis device until one works. A wrong login counts as a failed attempt on the device and is not tried there again until you press Refresh. The app sends these logins only with Digest authentication; if a device needs more, right-click it and choose Set Login. Logins are stored in your Keychain and used to read model, serial and firmware, and for the live stream if you turn that on in Settings.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            List {
                ForEach(logins) { login in
                    HStack {
                        Image(systemName: "person.crop.circle")
                            .foregroundStyle(.secondary)
                        Text(login.username)
                        Text(String(repeating: "•", count: min(max(login.password.count, 4), 12)))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            logins.removeAll { $0.id == login.id }
                            save()
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .help("Remove this login")
                    }
                }
                .onMove { from, to in
                    logins.move(fromOffsets: from, toOffset: to)
                    save()
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .frame(minHeight: 120)
            .overlay {
                if logins.isEmpty {
                    Text("No logins yet").foregroundStyle(.tertiary)
                }
            }

            HStack {
                // Inside the Settings form, fields would otherwise show their label as text beside a bare, right-aligned value.
                Group {
                    TextField("Username", text: $newUsername, prompt: Text("Username"))
                        .frame(maxWidth: 140)
                    SecureField("Password", text: $newPassword, prompt: Text("Password"))
                        .onSubmit(add)
                }
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                Button("Add", action: add)
                    .disabled(newUsername.isEmpty)
            }

            HStack {
                let locked = engine.lockedCount
                if locked > 0 {
                    Label("\(locked) device\(locked == 1 ? "" : "s") still need\(locked == 1 ? "s" : "") a login", systemImage: "lock.fill")
                        .foregroundStyle(.secondary)
                } else {
                    Label("No device is missing a login", systemImage: "lock.open")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if showsDoneButton {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .font(.callout)
        }
        .padding(showsDoneButton ? 20 : 0)
        .frame(width: showsDoneButton ? 460 : nil)
        .onAppear { logins = CredentialStore.logins }
    }

    private func add() {
        guard !newUsername.isEmpty else { return }
        let login = Credentials(username: newUsername, password: newPassword)
        if !logins.contains(where: { $0.sameLogin(as: login) }) {
            logins.append(login)
            save()
        }
        newPassword = ""
    }

    private func save() {
        CredentialStore.logins = logins
        engine.retryLogin()
    }
}
