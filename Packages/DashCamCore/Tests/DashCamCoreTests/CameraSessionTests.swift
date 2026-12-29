@testable import DashCamCore
import Foundation
import Testing

/// A camera that starts recording by itself when it returns to movie mode and refuses a start while recording.
private actor SelfStartingCamera: CameraTransport {
    private var isRecording = true
    private(set) var commands: [Int] = []

    func get(_ url: URL) async throws -> Data {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let command = items.first { $0.name == "cmd" }?.value.flatMap { Int($0) } ?? 0
        let par = items.first { $0.name == "par" }?.value.flatMap { Int($0) }
        commands.append(command)
        var status = 0
        var extra = ""
        switch command {
        case 2001 where par == 1 && isRecording: status = -22
        case 2001: isRecording = par == 1
        case 3001: isRecording = par == 1
        case 2016: extra = "<Value>\(isRecording ? 5 : 0)</Value>"
        default: break
        }
        return Data("<Function><Cmd>\(command)</Cmd><Status>\(status)</Status>\(extra)</Function>".utf8)
    }
}

/// A camera without the recording-time command that refuses every start and stop.
private actor RefusingCamera: CameraTransport {
    private(set) var queries: [String] = []

    func get(_ url: URL) async throws -> Data {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery ?? ""
        queries.append(query)
        return Data("<Function><Status>\(query.contains("cmd=3001") ? 0 : -256)</Status></Function>".utf8)
    }
}

/// Fails the n-th request as if the camera had gone away, and behaves like the demo camera otherwise.
private actor DroppingCamera: CameraTransport {
    private let camera = DemoCamera()
    private var remaining: Int

    init(failingRequest: Int) {
        remaining = failingRequest
    }

    func get(_ url: URL) async throws -> Data {
        remaining -= 1
        if remaining == 0 { throw CameraError.unreachable }
        return try await camera.get(url)
    }

    var isRecording: Bool {
        get async { await camera.isRecording }
    }
}

/// The demo camera, answering each request after a pause.
private struct SlowCamera: CameraTransport {
    let camera: DemoCamera

    func get(_ url: URL) async throws -> Data {
        try await Task.sleep(nanoseconds: 10_000_000)
        return try await camera.get(url)
    }
}

struct CameraSessionTests {
    private let stop = "custom=1&cmd=2001&par=0"
    private let start = "custom=1&cmd=2001&par=1"
    private let playback = "custom=1&cmd=3001&par=2"
    private let movie = "custom=1&cmd=3001&par=1"
    private let seconds = "custom=1&cmd=2016"
    private let liveViewOff = "custom=1&cmd=2015&par=0"
    private let liveViewOn = "custom=1&cmd=2015&par=1"

    private func queries(_ camera: DemoCamera) async -> [String] {
        await camera.requests.map { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.percentEncodedQuery ?? "" }
    }

    @Test func browsingStopsTheRecordingAndEndingStartsIt() async throws {
        let camera = DemoCamera()
        let session = CameraSession(client: CameraClient(transport: camera))

        try await session.beginBrowsing()
        #expect(await camera.mode == .playback)
        #expect(await camera.isRecording == false)
        #expect(await session.mustRestore)

        try await session.endBrowsing()
        #expect(await camera.mode == .movie)
        #expect(await camera.isRecording)
        #expect(await session.mustRestore == false)
        #expect(await queries(camera) == [seconds, stop, playback, movie, start])
    }

    @Test func theMenuOpensInMovieModeWithoutLiveView() async throws {
        let camera = DemoCamera()
        let session = CameraSession(client: CameraClient(transport: camera))
        try await session.beginBrowsing()

        try await session.openMenu()
        try await session.openMenu()

        #expect(await camera.mode == .movie)
        #expect(await camera.isRecording == false)
        #expect(await camera.isLiveViewOn == false)
        #expect(await queries(camera) == [seconds, stop, playback, movie, stop, liveViewOff])
    }

    @Test func theMenuLeadsBackToTheFiles() async throws {
        let camera = DemoCamera()
        let session = CameraSession(client: CameraClient(transport: camera))
        try await session.beginBrowsing()
        try await session.openMenu()

        try await session.beginBrowsing()

        #expect(await camera.mode == .playback)
        #expect(await queries(camera).suffix(2) == [liveViewOn, playback])
    }

    @Test func endingFromTheMenuStartsTheRecording() async throws {
        let camera = DemoCamera()
        let session = CameraSession(client: CameraClient(transport: camera))
        try await session.beginBrowsing()
        try await session.openMenu()

        try await session.endBrowsing()

        #expect(await camera.isRecording)
        #expect(await session.mustRestore == false)
        #expect(await queries(camera).suffix(2) == [liveViewOn, start])
    }

    @Test func stepsOfTwoCallsDoNotMix() async throws {
        let camera = DemoCamera()
        let session = CameraSession(client: CameraClient(transport: SlowCamera(camera: camera)))
        let menu = Task { try await session.openMenu() }
        try await Task.sleep(nanoseconds: 15_000_000)
        try await session.beginBrowsing()
        try await menu.value

        #expect(await queries(camera) == [seconds, stop, movie, stop, liveViewOff, liveViewOn, playback])
        #expect(await camera.mode == .playback)
    }

    @Test func theMenuOpenedFirstOwesTheRecordingToo() async throws {
        let camera = DemoCamera()
        let session = CameraSession(client: CameraClient(transport: camera))

        try await session.openMenu()
        #expect(await session.mustRestore)
        #expect(await camera.isRecording == false)

        try await session.endBrowsing()
        #expect(await camera.isRecording)
    }

    @Test func aCameraFoundIdleRecordsAfterwardsToo() async throws {
        let camera = DemoCamera(isRecording: false)
        let session = CameraSession(client: CameraClient(transport: camera))
        try await session.beginBrowsing()
        try await session.endBrowsing()
        #expect(await camera.isRecording)
    }

    @Test func beginAndEndRunOnce() async throws {
        let camera = DemoCamera()
        let session = CameraSession(client: CameraClient(transport: camera))
        try await session.endBrowsing()
        #expect(await camera.requests.isEmpty)
        try await session.beginBrowsing()
        try await session.beginBrowsing()
        #expect(await camera.requests.count == 3)
    }

    @Test func aDebtFromAnEarlierRunIsPaidWithoutBrowsing() async throws {
        let camera = DemoCamera(isRecording: false)
        let session = CameraSession(client: CameraClient(transport: camera), mustRestore: true)
        try await session.endBrowsing()
        #expect(await camera.isRecording)
        #expect(await session.mustRestore == false)
        #expect(await queries(camera) == [movie, start])
    }

    @Test func aRefusedStartIsFineWhenTheCameraAlreadyRecords() async throws {
        let camera = SelfStartingCamera()
        let session = CameraSession(client: CameraClient(transport: camera))
        try await session.beginBrowsing()
        try await session.endBrowsing()
        #expect(await session.mustRestore == false)
        #expect(await camera.commands == [2016, 2001, 3001, 3001, 2001, 2016])
    }

    @Test func aRefusedStartThatLeavesTheCameraIdleIsAnError() async throws {
        let camera = RefusingCamera()
        let session = CameraSession(client: CameraClient(transport: camera))
        try await session.beginBrowsing()
        await #expect(throws: CameraError.rejected(command: .record, status: -256)) {
            try await session.endBrowsing()
        }
        #expect(await session.mustRestore)
    }

    @Test func browsingAgainAfterARefusedStartReturnsToPlayback() async throws {
        let camera = RefusingCamera()
        let session = CameraSession(client: CameraClient(transport: camera))
        try await session.beginBrowsing()
        try? await session.endBrowsing()
        try await session.beginBrowsing()
        #expect(await camera.queries.filter { $0 == playback }.count == 2)
    }

    @Test func aBeginThatFailsHalfWayIsUndoneByEnding() async throws {
        // Requests: 2016, stop, then playback mode fails with the recording already stopped.
        let camera = DroppingCamera(failingRequest: 3)
        let session = CameraSession(client: CameraClient(transport: camera))
        await #expect(throws: CameraError.unreachable) {
            try await session.beginBrowsing()
        }
        #expect(await camera.isRecording == false)
        #expect(await session.mustRestore)

        try await session.endBrowsing()
        #expect(await camera.isRecording)
        #expect(await session.mustRestore == false)
    }

    @Test func endingCanBeRepeatedAfterTheCameraDroppedOut() async throws {
        // Requests: 2016, stop, playback, then movie mode fails.
        let camera = DroppingCamera(failingRequest: 4)
        let session = CameraSession(client: CameraClient(transport: camera))
        try await session.beginBrowsing()
        await #expect(throws: CameraError.unreachable) {
            try await session.endBrowsing()
        }
        #expect(await session.mustRestore)

        try await session.endBrowsing()
        #expect(await session.mustRestore == false)
        #expect(await camera.isRecording)
    }
}
