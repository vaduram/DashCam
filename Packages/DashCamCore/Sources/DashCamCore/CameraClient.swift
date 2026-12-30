import Foundation

/// Carries one HTTP GET to the camera.
public protocol CameraTransport: Sendable {
    /// The body of a 2xx answer. Throws `CameraError.unreachable` when nothing answers and `.http` for any other status.
    func get(_ url: URL) async throws -> Data
}

/// Talks to the camera one request at a time: its HTTP server handles a single request at once.
public struct CameraClient: Sendable {
    public let endpoint: CameraEndpoint
    private let transport: any CameraTransport
    private let gate = SerialGate()

    public init(endpoint: CameraEndpoint = .standard, transport: any CameraTransport) {
        self.endpoint = endpoint
        self.transport = transport
    }

    public func ping() async throws {
        try await send(.heartbeat)
    }

    /// Whether a camera of this command set answers at the address. Only asks, so the camera stays as it is.
    public func isPresent() async -> Bool {
        do {
            try await send(.recordingTime)
            return true
        } catch CameraError.rejected {
            return true
        } catch {
            return false
        }
    }

    /// Seconds the current clip has been recording; zero when the camera is not recording.
    public func recordingSeconds() async throws -> Int {
        let reply = try await send(.recordingTime)
        guard let seconds = reply.value.flatMap({ Int($0) }) else { throw CameraError.unreadableReply }
        return seconds
    }

    public func setRecording(_ isRecording: Bool) async throws {
        try await send(.record, par: isRecording ? 1 : 0)
    }

    public func setMode(_ mode: CameraMode) async throws {
        try await send(.changeMode, par: mode.rawValue)
    }

    /// Every file on the card, newest first. The camera answers only in playback mode.
    public func files(timeZone: TimeZone = .current) async throws -> [CameraFile] {
        try CameraFileList.parse(try await fetch(endpoint.commandURL(.fileList)), timeZone: timeZone)
    }

    public func delete(_ file: CameraFile) async throws {
        try await send(.deleteFile, str: file.path)
    }

    /// A small JPEG of `file`; of a video, its first frame. The camera makes one only in playback mode.
    public func thumbnail(of file: CameraFile) async throws -> Data {
        let data = try await fetch(endpoint.thumbnailURL(file))
        guard data.starts(with: [0xFF, 0xD8]) else {
            if let reply = CommandReply(data), reply.status != NovatekStatus.ok {
                throw CameraError.rejected(command: .thumbnail, status: reply.status)
            }
            throw CameraError.unreadableReply
        }
        return data
    }

    /// The whole of `file`. For a photo; a clip is too large to hold in memory.
    public func contents(of file: CameraFile) async throws -> Data {
        try await fetch(endpoint.fileURL(file))
    }

    /// The camera's menu: the movie size first, then its items in the camera's order, each with the choice in force.
    /// A camera that names the movie size among its items as well gets it once, from the list that carries the sizes.
    public func settings() async throws -> [CameraSetting] {
        var settings = try CameraMenu.items(try await fetch(endpoint.commandURL(.menuItems, str: "all")))
        if let sizes = try CameraMenu.movieSizes(try await fetch(endpoint.commandURL(.movieSizes))) {
            settings.removeAll { $0.command == sizes.command }
            settings.insert(sizes, at: 0)
        }
        let current = try CameraMenu.currentValues(try await fetch(endpoint.commandURL(.currentSettings)))
        for index in settings.indices {
            settings[index].selected = current[settings[index].command]
        }
        return settings
    }

    /// Chooses the option `index` of `setting` and has the camera store its menu, which it otherwise loses when
    /// its power is cut.
    public func change(_ setting: CameraSetting, to index: Int) async throws {
        try await send(setting.command, par: index)
        try await send(.saveSettings)
    }

    public func setLiveView(_ isOn: Bool) async throws {
        try await send(.liveView, par: isOn ? 1 : 0)
    }

    /// Sets the camera's clock to `date` as a clock in `timeZone` shows it.
    public func setClock(to date: Date, timeZone: TimeZone = .current) async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func padded(_ number: Int?, to length: Int = 2) -> String {
            let digits = String(number ?? 0)
            return String(repeating: "0", count: max(0, length - digits.count)) + digits
        }
        try await send(.setDate, str: "\(padded(parts.year, to: 4))-\(padded(parts.month))-\(padded(parts.day))")
        try await send(.setTime, str: "\(padded(parts.hour)):\(padded(parts.minute)):\(padded(parts.second))")
    }

    /// Free bytes on the card.
    public func freeSpace() async throws -> Int64 {
        let reply = try await send(.freeSpace)
        guard let bytes = reply.value.flatMap({ Int64($0) }) else { throw CameraError.unreadableReply }
        return bytes
    }

    public func firmwareVersion() async throws -> String {
        let reply = try await send(.firmwareVersion)
        guard let version = reply.string, !version.isEmpty else { throw CameraError.unreadableReply }
        return version
    }

    /// Runs `body` while no command is on its way, and holds commands back until it ends. For a file download,
    /// which occupies the camera's server like a command does.
    public func whileIdle<T: Sendable>(_ body: @Sendable () async throws -> T) async rethrows -> T {
        try await gate.run(body)
    }

    private func fetch(_ url: URL) async throws -> Data {
        try await gate.run { try await transport.get(url) }
    }

    @discardableResult
    private func send(_ command: NovatekCommand, par: Int? = nil, str: String? = nil) async throws -> CommandReply {
        let data = try await fetch(endpoint.commandURL(command, par: par, str: str))
        guard let reply = CommandReply(data) else { throw CameraError.unreadableReply }
        guard reply.status == NovatekStatus.ok else {
            throw CameraError.rejected(command: command, status: reply.status)
        }
        return reply
    }
}
