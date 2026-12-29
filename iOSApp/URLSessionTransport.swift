import DashCamCore
import Foundation

/// The app's HTTP session with the camera. Commands and downloads share it, so the app holds one socket to the
/// camera at most.
final class CameraLink: @unchecked Sendable {
    /// Seconds a command may stay without an answer. Stopping a recording makes the camera close the clip before
    /// it answers.
    static let commandTimeout: TimeInterval = 15
    /// Seconds a download may stay without new data.
    static let downloadTimeout: TimeInterval = 30

    private let lock = NSLock()
    private let delegate: any URLSessionDelegate
    private var current: URLSession?

    /// `delegate` gets the events of every task of the session, those of the commands included.
    init(delegate: any URLSessionDelegate) {
        self.delegate = delegate
    }

    var session: URLSession {
        lock.withLock {
            if let current {
                return current
            }
            let configuration = URLSessionConfiguration.ephemeral
            // The camera's Wi-Fi has no internet, and without the ban on mobile data iOS may send the requests there.
            configuration.allowsCellularAccess = false
            configuration.waitsForConnectivity = false
            configuration.timeoutIntervalForRequest = Self.downloadTimeout
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.httpMaximumConnectionsPerHost = 1
            let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
            current = session
            return session
        }
    }

    /// Closes the socket once the requests on their way are answered; the next request opens a new one.
    func hangUp() {
        let session = lock.withLock {
            let session = current
            current = nil
            return session
        }
        session?.finishTasksAndInvalidate()
    }
}

struct URLSessionTransport: CameraTransport {
    let link: CameraLink

    func get(_ url: URL) async throws -> Data {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: CameraLink.commandTimeout)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await link.session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CameraError.unreachable
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw CameraError.http(status: http.statusCode)
        }
        return data
    }
}
