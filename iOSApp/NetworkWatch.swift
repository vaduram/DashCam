import DashCamCore
import Foundation
import Network

/// Writes every change of the network the iPhone is on into the log, with the address it holds on Wi-Fi, and tells
/// when the Wi-Fi is gone. It only listens to the system and sends nothing.
final class NetworkWatch: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    /// Touched on the monitor's queue only.
    private var hadWiFi = false

    /// `wifiLeft` is called off the main thread, each time the iPhone is on no Wi-Fi any more.
    init(log: EventLog, wifiLeft: @escaping @Sendable () -> Void) {
        monitor.pathUpdateHandler = { [weak self] path in
            var names: [String] = []
            var wifi: [String] = []
            for interface in path.availableInterfaces where !names.contains(interface.name) {
                names.append(interface.name)
                if interface.type == .wifi {
                    let addresses = NetworkWatch.addresses(of: interface.name)
                    wifi.append("\(interface.name) \(addresses.isEmpty ? "no address" : addresses.joined(separator: " "))")
                }
            }
            let interfaces = path.availableInterfaces.map { "\($0.name) \($0.type)" }.joined(separator: ", ")
            let held = wifi.isEmpty ? "no Wi-Fi" : "Wi-Fi " + wifi.joined(separator: ", ")
            log.add(.net, "\(path.status), interfaces: \(interfaces.isEmpty ? "none" : interfaces); \(held)")
            guard let self else { return }
            if self.hadWiFi, wifi.isEmpty {
                wifiLeft()
            }
            self.hadWiFi = !wifi.isEmpty
        }
        monitor.start(queue: DispatchQueue(label: "app.dashcam.network-watch"))
    }

    deinit {
        monitor.cancel()
    }

    /// The IPv4 addresses the interface `name` holds now.
    private static func addresses(of name: String) -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var found: [String] = []
        var entry = list
        while let current = entry {
            entry = current.pointee.ifa_next
            guard let address = current.pointee.ifa_addr,
                  address.pointee.sa_family == sa_family_t(AF_INET),
                  String(cString: current.pointee.ifa_name) == name
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let size = socklen_t(host.count)
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, size, nil, 0, NI_NUMERICHOST) == 0 {
                found.append(String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
            }
        }
        return found
    }
}
