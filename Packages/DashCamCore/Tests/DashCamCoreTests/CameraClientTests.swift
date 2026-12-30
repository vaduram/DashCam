@testable import DashCamCore
import Foundation
import Testing

/// Answers every request with a fixed body.
private struct FixedReply: CameraTransport {
    let body: String

    func get(_ url: URL) async throws -> Data {
        Data(body.utf8)
    }
}

private struct NoAnswer: CameraTransport {
    func get(_ url: URL) async throws -> Data {
        throw CameraError.unreachable
    }
}

/// Counts how many requests are in flight at once.
private actor Overlap: CameraTransport {
    private var inFlight = 0
    private(set) var most = 0

    func get(_ url: URL) async throws -> Data {
        inFlight += 1
        most = max(most, inFlight)
        try await Task.sleep(nanoseconds: 20_000_000)
        inFlight -= 1
        return Data("<Function><Cmd>3016</Cmd><Status>0</Status></Function>".utf8)
    }
}

struct CameraClientTests {
    @Test func readsValuesOfTheDemoCamera() async throws {
        let client = CameraClient(transport: DemoCamera())
        try await client.ping()
        #expect(try await client.recordingSeconds() == 42)
        #expect(try await client.freeSpace() == 5_159_288_832)
        #expect(try await client.firmwareVersion() == "DEMO.2026.12.28")
    }

    @Test func aCameraOfTheCommandSetIsPresent() async {
        #expect(await CameraClient(transport: DemoCamera()).isPresent())
        let refusing = FixedReply(body: "<Function><Cmd>2016</Cmd><Status>-256</Status></Function>")
        #expect(await CameraClient(transport: refusing).isPresent())
    }

    @Test func anythingElseAtTheAddressIsNoCamera() async {
        let router = FixedReply(body: "<html><body>Sign in to the router</body></html>")
        #expect(await CameraClient(transport: router).isPresent() == false)
        #expect(await CameraClient(transport: NoAnswer()).isPresent() == false)
    }

    @Test func listingOutsidePlaybackIsRefused() async throws {
        let client = CameraClient(transport: DemoCamera())
        await #expect(throws: CameraError.rejected(command: .fileList, status: NovatekStatus.noBuffer)) {
            try await client.files()
        }
    }

    @Test func listsAndDeletesInPlayback() async throws {
        let camera = DemoCamera()
        let client = CameraClient(transport: camera)
        try await client.setMode(.playback)
        let files = try await client.files()
        #expect(files.count == DemoCamera.sampleFiles.count)

        let plain = try #require(files.first { !$0.isReadOnly })
        try await client.delete(plain)
        #expect(try await client.files().contains(plain) == false)

        let locked = try #require(files.first { $0.isReadOnly })
        await #expect(throws: CameraError.rejected(command: .deleteFile, status: NovatekStatus.fileLocked)) {
            try await client.delete(locked)
        }
        #expect(await camera.files.count == DemoCamera.sampleFiles.count - 1)
    }

    @Test func thumbnailsComeInPlaybackOnly() async throws {
        let client = CameraClient(transport: DemoCamera())
        try await client.setMode(.playback)
        let clip = try #require(try await client.files().first { $0.kind == .video })
        #expect(try await client.thumbnail(of: clip).starts(with: [0xFF, 0xD8]))

        try await client.setMode(.movie)
        await #expect(throws: CameraError.rejected(command: .thumbnail, status: NovatekStatus.noBuffer)) {
            try await client.thumbnail(of: clip)
        }
    }

    @Test func aPhotoComesWhole() async throws {
        let client = CameraClient(transport: DemoCamera())
        try await client.setMode(.playback)
        let files = try await client.files()
        let photo = try #require(files.first { $0.kind == .photo })
        let clip = try #require(files.first { $0.kind == .video })
        #expect(try await client.contents(of: photo).starts(with: [0xFF, 0xD8]))
        await #expect(throws: CameraError.http(status: 404)) {
            try await client.contents(of: clip)
        }
    }

    @Test func aMissingFileHasNoThumbnail() async throws {
        let client = CameraClient(transport: DemoCamera())
        try await client.setMode(.playback)
        let gone = CameraFile(name: "gone.MOV", path: #"A:\CARDV\MOVIE\gone.MOV"#, size: 1, recordedAt: nil, attributes: 0x20)
        await #expect(throws: CameraError.rejected(command: .thumbnail, status: NovatekStatus.noFile)) {
            try await client.thumbnail(of: gone)
        }
    }

    @Test func anythingButAPictureIsNoThumbnail() async {
        let client = CameraClient(transport: FixedReply(body: "<html>hello</html>"))
        let clip = CameraFile(name: "a.MOV", path: #"A:\CARDV\MOVIE\a.MOV"#, size: 1, recordedAt: nil, attributes: 0x20)
        await #expect(throws: CameraError.unreadableReply) {
            try await client.thumbnail(of: clip)
        }
    }

    @Test func nonZeroStatusIsARejection() async {
        let client = CameraClient(transport: FixedReply(body: "<Function><Cmd>2001</Cmd><Status> -7</Status></Function>"))
        await #expect(throws: CameraError.rejected(command: .record, status: -7)) {
            try await client.setRecording(true)
        }
    }

    @Test func replyWithoutStatusIsUnreadable() async {
        let client = CameraClient(transport: FixedReply(body: "<html>hello</html>"))
        await #expect(throws: CameraError.unreadableReply) {
            try await client.ping()
        }
    }

    @Test func valueMissingFromAReplyIsUnreadable() async {
        let client = CameraClient(transport: FixedReply(body: "<Function><Cmd>3017</Cmd><Status>0</Status></Function>"))
        await #expect(throws: CameraError.unreadableReply) {
            try await client.freeSpace()
        }
    }

    @Test func requestsNeverOverlap() async throws {
        let transport = Overlap()
        let client = CameraClient(transport: transport)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask { try await client.ping() }
            }
            group.addTask {
                try await client.whileIdle { try await Task.sleep(nanoseconds: 20_000_000) }
            }
            try await group.waitForAll()
        }
        #expect(await transport.most == 1)
    }
}
