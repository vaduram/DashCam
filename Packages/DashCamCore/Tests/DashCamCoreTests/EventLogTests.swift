@testable import DashCamCore
import Foundation
import Testing

/// Hands out moments one second apart, starting at 2026-12-30 14:03:07.250 UTC.
private final class Ticker: @unchecked Sendable {
    private let lock = NSLock()
    private var next = Date(timeIntervalSince1970: 1_798_639_387.25)

    func tick() -> Date {
        lock.withLock {
            defer { next += 1 }
            return next
        }
    }
}

struct EventLogTests {
    private static let utc = TimeZone(identifier: "UTC")!

    private static func log(file: URL? = nil, capacity: Int = 4000) -> EventLog {
        let ticker = Ticker()
        return EventLog(file: file, capacity: capacity, timeZone: utc, now: { ticker.tick() })
    }

    private static func scratchFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("eventlog-\(UUID().uuidString).txt")
    }

    @Test func aLineCarriesTheMomentAndTheTopic() {
        let log = Self.log()
        log.add(.http, "GET /?custom=1&cmd=3016 -> 200")
        log.add(.app, "connection: searching -> connecting")
        log.add(.user, "tap Connect")
        #expect(log.lines == [
            "2026-12-30 14:03:07.250 http GET /?custom=1&cmd=3016 -> 200",
            "2026-12-30 14:03:08.250 app  connection: searching -> connecting",
            "2026-12-30 14:03:09.250 user tap Connect",
        ])
    }

    @Test func aTextOfSeveralLinesStaysOneEntry() {
        let log = Self.log()
        log.add(.play, "first\nsecond\r\nthird")
        #expect(log.lines == ["2026-12-30 14:03:07.250 play first second third"])
    }

    @Test func theFileKeepsTheLinesForTheNextRun() throws {
        let file = Self.scratchFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let first = Self.log(file: file)
        first.add(.app, "one")
        first.add(.app, "two")

        let second = Self.log(file: file)
        second.add(.app, "three")

        #expect(second.lines.map { String($0.suffix(3)) } == ["one", "two", "ree"])
        let stored = try String(contentsOf: file, encoding: .utf8)
        #expect(stored.split(separator: "\n").map(String.init) == second.lines)
        #expect(stored.hasSuffix("\n"))
    }

    @Test func theOldestLinesGoOnceTheLogRunsOver() throws {
        let file = Self.scratchFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let log = Self.log(file: file, capacity: 8)
        for number in 1...11 {
            log.add(.app, "line \(number)")
        }
        // Ten lines fit before the cut; the eleventh brings the log back to eight.
        #expect(log.lines.count == 8)
        #expect(log.lines.first?.hasSuffix("line 4") == true)
        #expect(log.lines.last?.hasSuffix("line 11") == true)
        let stored = try String(contentsOf: file, encoding: .utf8)
        #expect(stored.split(separator: "\n").map(String.init) == log.lines)
    }

    @Test func aFileLongerThanTheLogIsCutOnOpening() throws {
        let file = Self.scratchFile()
        defer { try? FileManager.default.removeItem(at: file) }
        try Data((1...20).map { "old \($0)" }.joined(separator: "\n").utf8).write(to: file)

        let log = Self.log(file: file, capacity: 5)

        #expect(log.lines == ["old 16", "old 17", "old 18", "old 19", "old 20"])
        let stored = try String(contentsOf: file, encoding: .utf8)
        #expect(stored == "old 16\nold 17\nold 18\nold 19\nold 20\n")
    }

    @Test func aReplyIsDigestedToOneLine() {
        let reply = "<?xml version=\"1.0\" encoding=\"UTF-8\" ?>\r\n<Function>\r\n<Cmd>3016</Cmd>\r\n<Status>0</Status>\r\n</Function>\r\n"
        #expect(EventLog.digest(of: Data(reply.utf8))
            == "<?xml version=\"1.0\" encoding=\"UTF-8\" ?> <Function> <Cmd>3016</Cmd> <Status>0</Status> </Function>")
    }

    @Test func aLongReplyIsCut() {
        #expect(EventLog.digest(of: Data("abcdefghij".utf8), limit: 4) == "abcd…")
        let wide = Data((String(repeating: " ", count: 40) + "ab").utf8)
        #expect(EventLog.digest(of: wide, limit: 4) == "…")
    }

    @Test func aBodyThatIsNoTextIsNamedByItsKind() {
        #expect(EventLog.digest(of: Data()) == "empty")
        #expect(EventLog.digest(of: Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])) == "JPEG")
        #expect(EventLog.digest(of: Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70])) == "binary")
    }

    @Test func anErrorOfTheAppShowsItsCase() {
        #expect(EventLog.text(of: CameraError.unreachable) == "unreachable")
        #expect(EventLog.text(of: CameraError.http(status: 404)) == "http(status: 404)")
    }

    @Test func aSystemErrorShowsDomainCodeAndWhatLiesUnderneath() {
        let socket = NSError(domain: "NSPOSIXErrorDomain", code: 54, userInfo: [NSLocalizedDescriptionKey: "Connection reset by peer"])
        let error = NSError(domain: "NSURLErrorDomain", code: -1005, userInfo: [
            NSLocalizedDescriptionKey: "The network connection was lost.",
            NSUnderlyingErrorKey: socket,
            "_kCFStreamErrorCodeKey": 54,
            "NSErrorFailingURLStringKey": "http://192.168.1.254/",
        ])
        #expect(EventLog.text(of: error)
            == "NSURLErrorDomain -1005 \"The network connection was lost.\", _kCFStreamErrorCodeKey=54"
            + " <- NSPOSIXErrorDomain 54 \"Connection reset by peer\"")
    }
}
