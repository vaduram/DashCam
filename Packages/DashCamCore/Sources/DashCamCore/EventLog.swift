import Foundation

/// A running record of what the app did, one line per event, for finding the cause of a failure afterwards.
/// It holds the newest lines only. With a file it keeps them from one run of the app to the next.
public final class EventLog: @unchecked Sendable {
    public enum Topic: String, Sendable {
        /// What the app decided and what it showed.
        case app
        /// A request to the camera and its outcome.
        case http
        /// The network the phone is on.
        case net
        /// The video player.
        case play
        /// What the user did and which screen showed.
        case user
    }

    private let lock = NSLock()
    private let file: URL?
    private let capacity: Int
    private let calendar: Calendar
    private let now: @Sendable () -> Date
    private var kept: [String]

    /// `capacity` is the number of lines that survive; the file may run a quarter over it before it is cut.
    public init(
        file: URL? = nil,
        capacity: Int = 10_000,
        timeZone: TimeZone = .current,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.file = file
        self.capacity = max(1, capacity)
        self.calendar = calendar
        self.now = now
        let stored = file.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        kept = stored.split(separator: "\n").map(String.init)
        if kept.count > self.capacity {
            cut()
        }
    }

    /// The lines, oldest first.
    public var lines: [String] {
        lock.withLock { kept }
    }

    public func add(_ topic: Topic, _ text: String) {
        let oneLine = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        lock.withLock {
            let name = topic.rawValue.padding(toLength: 4, withPad: " ", startingAt: 0)
            let line = "\(stamp(now())) \(name) \(oneLine)"
            kept.append(line)
            if kept.count > capacity + capacity / 4 {
                cut()
            } else {
                append(line)
            }
        }
    }

    private func cut() {
        kept.removeFirst(kept.count - capacity)
        guard let file else { return }
        try? Data((kept.joined(separator: "\n") + "\n").utf8).write(to: file, options: .atomic)
    }

    private func append(_ line: String) {
        guard let file else { return }
        let data = Data((line + "\n").utf8)
        guard let handle = try? FileHandle(forWritingTo: file) else {
            try? data.write(to: file)
            return
        }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
        try? handle.close()
    }

    private func stamp(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond], from: date)
        func padded(_ number: Int?, to length: Int = 2) -> String {
            let digits = String(number ?? 0)
            return String(repeating: "0", count: max(0, length - digits.count)) + digits
        }
        let day = "\(padded(parts.year, to: 4))-\(padded(parts.month))-\(padded(parts.day))"
        let time = "\(padded(parts.hour)):\(padded(parts.minute)):\(padded(parts.second))"
        return "\(day) \(time).\(padded((parts.nanosecond ?? 0) / 1_000_000, to: 3))"
    }

    // MARK: - Wording

    /// A reply body on one line: text as it came, its white space squeezed, cut at `limit` characters. Anything
    /// else is named by its kind alone.
    public static func digest(of body: Data, limit: Int = 1200) -> String {
        if body.isEmpty {
            return "empty"
        }
        if body.starts(with: [0xFF, 0xD8]) {
            return "JPEG"
        }
        let head = body.prefix(limit * 4)
        guard !head.contains(where: { $0 < 0x09 || (0x0E..<0x20).contains($0) }) else { return "binary" }
        let text = String(decoding: head, as: UTF8.self).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if text.count > limit {
            return String(text.prefix(limit)) + "…"
        }
        return head.count < body.count ? text + "…" : text
    }

    /// An error as the system knows it: domain, code, words, what it adds about the connection, and the errors
    /// underneath. An error type of the app shows its case.
    public static func text(of error: Error) -> String {
        let cause = error as NSError
        // A Swift error type bridges with its own name as the domain and has no words; its case says more.
        guard cause.domain != String(reflecting: type(of: error)) else { return String(describing: error) }
        return text(of: cause, depth: 0)
    }

    private static func text(of cause: NSError, depth: Int) -> String {
        var text = "\(cause.domain) \(cause.code) \"\(cause.localizedDescription)\""
        for key in noteworthyKeys {
            if let value = cause.userInfo[key] {
                text += ", \(key)=\(value)"
            }
        }
        if depth < 3, let underlying = cause.userInfo[NSUnderlyingErrorKey] as? NSError {
            text += " <- " + Self.text(of: underlying, depth: depth + 1)
        }
        return text
    }

    /// Where the system says why a connection failed or why a clip does not play.
    private static let noteworthyKeys = [
        "NSLocalizedFailureReason",
        "NSDebugDescription",
        "NSURLErrorNetworkUnavailableReasonKey",
        "_NSURLErrorNWPathKey",
        "_kCFStreamErrorDomainKey",
        "_kCFStreamErrorCodeKey",
    ]
}
