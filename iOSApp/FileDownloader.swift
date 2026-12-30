import DashCamCore
import Foundation

enum DownloadError: Error {
    case http(status: Int)
    /// The connection closed before the whole file arrived.
    case incomplete(received: Int64, expected: Int64)
    /// The transfer broke off after `received` bytes. `reason` is the system's description with its error code.
    case interrupted(reason: String?, received: Int64)
}

/// Downloads one file to a temporary place and reports the progress on the way.
final class FileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private struct Job {
        let target: String
        let began = Date()
        let expectedSize: Int64
        let progress: @Sendable (Double) -> Void
        let continuation: CheckedContinuation<URL, Error>
        var reported = 0.0
        /// Tenths of the file the log already tells of.
        var logged = 0
        var result: Result<URL, Error>?
    }

    private let log: EventLog
    private let lock = NSLock()
    // Keyed by the task itself: its number repeats from one session to the next.
    private var jobs: [ObjectIdentifier: Job] = [:]
    /// Tasks cancelled before their job was registered; such a task is never started.
    private var cancelledEarly: Set<ObjectIdentifier> = []

    init(log: EventLog) {
        self.log = log
        super.init()
    }

    /// The downloaded file, which the caller moves or deletes. `session` must have this object as its delegate.
    /// `progress` gets fractions from 0 to 1, a step of one percent at least, on a background queue.
    /// `expectedSize` is the size the camera lists for the file.
    ///
    /// A cancelled download ends here and now, whatever the session reports later: the caller holds the camera
    /// for the length of this call.
    func download(
        _ url: URL,
        in session: URLSession,
        expectedSize: Int64,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: CameraLink.downloadTimeout)
        let task = session.downloadTask(with: request)
        let id = ObjectIdentifier(task)
        let target = url.target
        let log = log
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
                jobs[id] = Job(target: target, expectedSize: expectedSize, progress: progress, continuation: continuation)
                lock.unlock()
                log.add(.http, "GET \(target) begins as a download, \(expectedSize) B listed")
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
            log.add(.http, "GET \(target) cancelled after \(job.began.elapsed), \(task.countOfBytesReceived) B arrived")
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
        let id = ObjectIdentifier(downloadTask)
        lock.lock()
        guard var job = jobs[id] else {
            lock.unlock()
            return
        }
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : job.expectedSize
        let fraction = total > 0 ? min(1, Double(totalBytesWritten) / Double(total)) : 0
        let isStep = fraction - job.reported >= 0.01
        let tenth = Int(fraction * 10)
        let isLogStep = tenth > job.logged
        if isStep {
            job.reported = fraction
        }
        if isLogStep {
            job.logged = tenth
        }
        if isStep || isLogStep {
            jobs[id] = job
        }
        lock.unlock()
        if isStep {
            job.progress(fraction)
        }
        if isLogStep {
            log.add(.http, "GET \(job.target): \(tenth * 10) %, \(totalBytesWritten) B after \(job.began.elapsed)")
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let id = ObjectIdentifier(downloadTask)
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
        let job = jobs.removeValue(forKey: ObjectIdentifier(task))
        lock.unlock()
        guard let job else { return }

        var outcome = "the file is whole"
        if let error {
            outcome = EventLog.text(of: error)
        } else if case .failure(let failure)? = job.result {
            outcome = EventLog.text(of: failure)
        } else if job.result == nil {
            outcome = "no file was handed over"
        }
        let arrived = "\(task.countOfBytesReceived) B of \(job.expectedSize) B"
        log.add(.http, "GET \(job.target) ended after \(job.began.elapsed): \(Self.head(of: task.response)), \(arrived), \(outcome)")

        if let error {
            if (error as? URLError)?.code == .cancelled {
                job.continuation.resume(throwing: CancellationError())
            } else {
                let cause = error as NSError
                let reason = "\(cause.localizedDescription) (\(cause.domain) \(cause.code))"
                job.continuation.resume(throwing: DownloadError.interrupted(reason: reason, received: task.countOfBytesReceived))
            }
        } else if let result = job.result {
            job.continuation.resume(with: result)
        } else {
            job.continuation.resume(throwing: DownloadError.interrupted(reason: nil, received: task.countOfBytesReceived))
        }
    }

    /// Writes down how a request travelled when that tells something: it opened a socket, it failed, or it
    /// carried a file. A command on the socket already open adds nothing.
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        let isTelling = task.error != nil || task is URLSessionDownloadTask
        for transaction in metrics.transactionMetrics where isTelling || !transaction.isReusedConnection {
            var facts = [transaction.isReusedConnection ? "the open socket" : "a new socket"]
            if let from = transaction.localAddress, let to = transaction.remoteAddress {
                facts.append("\(from) -> \(to)")
            }
            if transaction.isCellular {
                facts.append("over mobile data")
            }
            if let name = transaction.networkProtocolName {
                facts.append(name)
            }
            if let start = transaction.connectStartDate, let end = transaction.connectEndDate {
                facts.append(String(format: "connected in %.2f s", end.timeIntervalSince(start)))
            }
            if let asked = transaction.requestStartDate, let answered = transaction.responseStartDate {
                facts.append(String(format: "first byte after %.2f s", answered.timeIntervalSince(asked)))
            }
            facts.append("\(transaction.countOfResponseBodyBytesReceived) B of body")
            log.add(.http, "GET \(transaction.request.url?.target ?? "?") travelled on \(facts.joined(separator: ", "))")
        }
    }

    private static func head(of response: URLResponse?) -> String {
        guard let http = response as? HTTPURLResponse else { return "no response" }
        let fields = http.allHeaderFields.map { "\($0.key): \($0.value)" }.sorted().joined(separator: "; ")
        return "HTTP \(http.statusCode) [\(fields)]"
    }
}
