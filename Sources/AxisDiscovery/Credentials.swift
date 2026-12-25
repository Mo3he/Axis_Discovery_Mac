import Foundation

struct Credentials: Codable, Equatable, Identifiable {
    var id = UUID()
    var username: String
    var password: String
    /// Only on a device's own login: the certificate it was first sent to with Basic.
    var pinnedCertificate: String?

    var isEmpty: Bool { username.isEmpty }

    init(id: UUID = UUID(), username: String, password: String) {
        self.id = id
        self.username = username
        self.password = password
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        username = try c.decode(String.self, forKey: .username)
        password = try c.decode(String.self, forKey: .password)
        pinnedCertificate = try c.decodeIfPresent(String.self, forKey: .pinnedCertificate)
    }

    /// Same login regardless of list identity.
    func sameLogin(as other: Credentials) -> Bool {
        username == other.username && password == other.password
    }
}
