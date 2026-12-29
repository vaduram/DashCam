import Foundation

enum DownloadError: Error {
    case http(status: Int)
    /// The connection closed before the whole file arrived.
    case incomplete(received: Int64, expected: Int64)
    case interrupted
}

/// Downloads one file to a temporary place and reports the progress on the way.
final class FileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private struct Job {
        let expectedSize: Int64
        let progress: @Sendable (Double) -> Void
        let continuation: CheckedContinuation<URL, Error>
        var reported = 0.0
        var result: Result<URL, Error>?
    }

    private let lock = NSLock()
    private var jobs: [Int: Job] = [:]
    /// Tasks cancelled before their job was registered; such a task is never started.
    private var cancelledEarly: Set<Int> = []
    private lazy var session = URLSession(configuration: .camera(requestTimeout: 30), delegate: self, delegateQueue: nil)

    /// The downloaded file, which the caller moves or deletes. `progress` gets fractions from 0 to 1, a step of
    /// one percent at least, on a background queue. `expectedSize` is the size the camera lists for the file.
    ///
    /// A cancelled download ends here and now, whatever the session reports later: the caller holds the camera
    /// for the length of this call.
    func download(_ url: URL, expectedSize: Int64, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let task = session.downloadTask(with: url)
        let id = task.taskIdentifier
        defer {
            lock.withLock { _ = cancelledEarly.remove(id) }
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if cancelledEarly.contains(id) {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                jobs[id] = Job(expectedSize: expectedSize, progress: progress, continuation: continuation)
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            lock.lock()
            let job = jobs.removeValue(forKey: id)
            if job == nil {
                cancelledEarly.insert(id)
            }
            lock.unlock()
            task.cancel()
            guard let job else { return }
            if case .success(let file)? = job.result {
                try? FileManager.default.removeItem(at: file)
            }
            job.continuation.resume(throwing: CancellationError())
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let id = downloadTask.taskIdentifier
        lock.lock()
        guard var job = jobs[id] else {
            lock.unlock()
            return
        }
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : job.expectedSize
        let fraction = total > 0 ? min(1, Double(totalBytesWritten) / Double(total)) : 0
        let isStep = fraction - job.reported >= 0.01
        if isStep {
            job.reported = fraction
            jobs[id] = job
        }
        lock.unlock()
        if isStep {
            job.progress(fraction)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let id = downloadTask.taskIdentifier
        lock.lock()
        let expected = jobs[id]?.expectedSize
        lock.unlock()
        guard let expected else { return }

        let result: Result<URL, Error>
        do {
            if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw DownloadError.http(status: http.statusCode)
            }
            let attributes = try FileManager.default.attributesOfItem(atPath: location.path)
            let received = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            if received < expected {
                throw DownloadError.incomplete(received: received, expected: expected)
            }
            // The system deletes `location` as soon as this method returns.
            let kept = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: location, to: kept)
            result = .success(kept)
        } catch {
            result = .failure(error)
        }

        lock.lock()
        let isWanted = jobs[id] != nil
        jobs[id]?.result = result
        lock.unlock()
        if !isWanted, case .success(let file) = result {
            try? FileManager.default.removeItem(at: file)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let job = jobs.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        guard let job else { return }

        if let error {
            let isCancelled = (error as? URLError)?.code == .cancelled
            job.continuation.resume(throwing: isCancelled ? CancellationError() : DownloadError.interrupted)
        } else if let result = job.result {
            job.continuation.resume(with: result)
        } else {
            job.continuation.resume(throwing: DownloadError.interrupted)
        }
    }
}
