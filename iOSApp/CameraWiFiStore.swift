import DashCamCore
import Foundation
import NetworkExtension
import Security

/// Keeps the camera's Wi-Fi on the phone and asks iOS to join it.
enum CameraWiFiStore {
    enum JoinResult: Equatable {
        /// iOS took the request, or the iPhone is on that network already.
        case accepted
        /// The user said no in the system's question.
        case declined
        case failed(String)
    }

    private static let nameKey = "cameraWiFiName"

    private static var item: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Bundle.main.bundleIdentifier ?? "DashCam",
            kSecAttrAccount as String: "camera-wifi",
        ]
    }

    static func load() -> CameraWiFi? {
        guard let name = UserDefaults.standard.string(forKey: nameKey) else { return nil }
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
              let data = found as? Data,
              let password = String(data: data, encoding: .utf8)
        else { return nil }
        return CameraWiFi(name: name, password: password)
    }

    /// The name goes to the app's settings and the password to the keychain; false when the keychain refused it.
    static func save(_ wifi: CameraWiFi) -> Bool {
        _ = SecItemDelete(item as CFDictionary)
        var fresh = item
        fresh[kSecValueData as String] = Data(wifi.password.utf8)
        fresh[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(fresh as CFDictionary, nil) == errSecSuccess else { return false }
        UserDefaults.standard.set(wifi.name, forKey: nameKey)
        return true
    }

    static func forget() {
        UserDefaults.standard.removeObject(forKey: nameKey)
        _ = SecItemDelete(item as CFDictionary)
    }

    /// iOS answers before the join is over, so `accepted` does not tell that the iPhone is on the network.
    static func join(_ wifi: CameraWiFi) async -> JoinResult {
        let configuration = NEHotspotConfiguration(ssid: wifi.name, passphrase: wifi.password, isWEP: false)
        // iOS keeps such a network only while the app is on screen and never joins it on its own later.
        configuration.joinOnce = true
        do {
            try await NEHotspotConfigurationManager.shared.apply(configuration)
            return .accepted
        } catch {
            let failure = error as NSError
            guard failure.domain == NEHotspotConfigurationErrorDomain else {
                return .failed(EventLog.text(of: error))
            }
            switch failure.code {
            case NEHotspotConfigurationError.alreadyAssociated.rawValue:
                return .accepted
            case NEHotspotConfigurationError.userDenied.rawValue:
                return .declined
            default:
                return .failed(EventLog.text(of: error))
            }
        }
    }

    /// Takes the iPhone off the network the app joined. A network joined in Settings stays.
    static func leave(_ wifi: CameraWiFi) {
        NEHotspotConfigurationManager.shared.removeConfiguration(forSSID: wifi.name)
    }
}
