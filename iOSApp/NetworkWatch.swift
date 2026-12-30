import DashCamCore
import Foundation
import Network

/// Writes every change of the network the iPhone is on into the log. It only listens to the system and sends
/// nothing.
final class NetworkWatch {
    private let monitor = NWPathMonitor()

    init(log: EventLog) {
        monitor.pathUpdateHandler = { path in
            let interfaces = path.availableInterfaces.map { "\($0.name) \($0.type)" }.joined(separator: ", ")
            log.add(.net, "\(path.status), interfaces: \(interfaces.isEmpty ? "none" : interfaces)")
        }
        monitor.start(queue: DispatchQueue(label: "app.dashcam.network-watch"))
    }

    deinit {
        monitor.cancel()
    }
}
