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
            Text("Used only to read device information (model, serial, firmware). Stored in your Keychain and sent with Digest authentication, or Basic over HTTPS only.")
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

/// Default login used for every device that has no override.
struct DefaultLoginSection: View {
    @Environment(DiscoveryEngine.self) private var engine
    @State private var username = ""
    @State private var password = ""
    @State private var stored: Credentials?

    private var saved: Bool {
        stored != nil && stored == Credentials(username: username, password: password)
    }

    var body: some View {
        Section {
            TextField("Username", text: $username, prompt: Text("root"))
            SecureField("Password", text: $password)
            HStack {
                if saved { Label("Saved", systemImage: "checkmark").foregroundStyle(.green) }
                Spacer()
                Button("Clear") {
                    CredentialStore.defaultCredentials = nil
                    username = ""; password = ""; stored = nil
                }
                Button("Save") {
                    let creds = Credentials(username: username, password: password)
                    CredentialStore.defaultCredentials = creds
                    stored = creds
                    engine.retryLogin()
                }
                .disabled(username.isEmpty)
            }
        } header: {
            Text("Default Login")
        } footer: {
            Text("Optional. Used only when a device refuses anonymous access, to read model, serial and firmware. Per-device logins (right-click a device) take precedence. Stored in the macOS Keychain.")
                .foregroundStyle(.secondary)
        }
        .onAppear {
            stored = CredentialStore.defaultCredentials
            username = stored?.username ?? ""
            password = stored?.password ?? ""
        }
    }
}
