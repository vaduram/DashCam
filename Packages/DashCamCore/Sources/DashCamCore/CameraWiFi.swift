import Foundation

/// The camera's Wi-Fi as its display shows it: the network's name and its password.
public struct CameraWiFi: Equatable, Sendable {
    public let name: String
    public let password: String

    /// Blanks around the name are dropped: a keyboard adds one after a word, a network name hardly ever has one.
    public init(name: String, password: String) {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.password = password
    }

    /// A network name takes 1 to 32 bytes and a WPA password 8 to 63 characters.
    public var isUsable: Bool {
        (1...32).contains(name.utf8.count) && (8...63).contains(password.utf8.count)
    }
}
