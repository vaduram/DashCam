@testable import DashCamCore
import Foundation
import Testing

struct RecordingLibraryTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("DashCamCoreTests-\(UUID().uuidString)")

    private var library: RecordingLibrary {
        RecordingLibrary(directory: root.appendingPathComponent("Recordings"))
    }

    private func download(_ bytes: Int) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(UUID().uuidString)
        try Data(repeating: 7, count: bytes).write(to: url)
        return url
    }

    private func cameraFile(_ name: String, size: Int64, at seconds: TimeInterval?) -> CameraFile {
        CameraFile(
            name: name,
            path: "A:\\CARDV\\MOVIE\\\(name)",
            size: size,
            recordedAt: seconds.map { Date(timeIntervalSince1970: $0) },
            attributes: 0x20
        )
    }

    private func cleanUp() {
        try? FileManager.default.removeItem(at: root)
    }

    @Test func aMissingFolderIsAnEmptyLibrary() throws {
        #expect(try library.recordings().isEmpty)
    }

    @Test func addedFilesCarryTheCameraTimeAndComeNewestFirst() throws {
        defer { cleanUp() }
        let older = cameraFile("a.MOV", size: 10, at: 1_800_000_000)
        let newer = cameraFile("b.MOV", size: 20, at: 1_800_000_600)
        let source = try download(10)
        let stored = try library.add(fileAt: source, from: older)
        try library.add(fileAt: try download(20), from: newer)

        #expect(stored == StoredRecording(fileName: "a.MOV", size: 10, recordedAt: older.recordedAt))
        #expect(!FileManager.default.fileExists(atPath: source.path))
        #expect(try library.recordings() == [
            StoredRecording(fileName: "b.MOV", size: 20, recordedAt: newer.recordedAt),
            StoredRecording(fileName: "a.MOV", size: 10, recordedAt: older.recordedAt),
        ])
        #expect(try Data(contentsOf: library.url(of: stored)).count == 10)
    }

    @Test func aStoredClipStartsAtTheTimeInItsName() throws {
        let zone = try #require(TimeZone(secondsFromGMT: 3600))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let closed = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 17, minute: 48, second: 12)))
        let clip = StoredRecording(fileName: "2026_1228_174512_005.MOV", size: 1, recordedAt: closed, timeZone: zone)
        let photo = StoredRecording(fileName: "holiday.JPG", size: 1, recordedAt: closed, timeZone: zone)

        #expect(clip.startedAt == closed.addingTimeInterval(-180))
        #expect(clip.duration == 180)
        #expect(photo.startedAt == closed)
        #expect(photo.duration == nil)
    }

    @Test func aSecondDownloadReplacesTheFirst() throws {
        defer { cleanUp() }
        let file = cameraFile("a.MOV", size: 30, at: 1_800_000_000)
        try library.add(fileAt: try download(12), from: file)
        try library.add(fileAt: try download(30), from: file)
        #expect(try library.recordings().map(\.size) == [30])
    }

    @Test func holdsAFileOnlyWhenItIsComplete() throws {
        defer { cleanUp() }
        let file = cameraFile("a.MOV", size: 30, at: 1_800_000_000)
        try library.add(fileAt: try download(12), from: file)
        #expect(!library.holds(file, among: try library.recordings()))
        try library.add(fileAt: try download(30), from: file)
        #expect(library.holds(file, among: try library.recordings()))
        #expect(!library.holds(cameraFile("other.MOV", size: 30, at: nil), among: try library.recordings()))
    }

    @Test func otherFilesInTheFolderAreIgnored() throws {
        defer { cleanUp() }
        try library.add(fileAt: try download(5), from: cameraFile("a.MOV", size: 5, at: 1_800_000_000))
        try Data("x".utf8).write(to: library.directory.appendingPathComponent("notes.txt"))
        try Data("x".utf8).write(to: library.directory.appendingPathComponent(".hidden.MOV"))
        try FileManager.default.createDirectory(at: library.directory.appendingPathComponent("folder.MOV"), withIntermediateDirectories: true)
        #expect(try library.recordings().map(\.fileName) == ["a.MOV"])
    }

    @Test func removingDeletesTheFile() throws {
        defer { cleanUp() }
        let stored = try library.add(fileAt: try download(5), from: cameraFile("a.MOV", size: 5, at: 1_800_000_000))
        try library.remove(stored)
        #expect(try library.recordings().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: library.url(of: stored).path))
    }
}
