import DashCamCore
import Foundation

extension URLSessionConfiguration {
    /// For talking to the camera: its Wi-Fi has no internet, and without the ban on mobile data iOS may send the
    /// requests there instead.
    static func camera(requestTimeout: TimeInterval) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.allowsCellularAccess = false
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 1
        return configuration
    }
}

struct URLSessionTransport: CameraTransport {
    // Stopping a recording makes the camera close the clip before it answers.
    private let session = URLSession(configuration: .camera(requestTimeout: 15))

    func get(_ url: URL) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(from: url)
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
