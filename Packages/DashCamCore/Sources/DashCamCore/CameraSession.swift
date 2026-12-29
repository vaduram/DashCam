/// Takes the camera out of recording to browse its files or change its menu, and puts it back afterwards.
///
/// The camera lists files only in playback mode, and it does not record there. Whoever starts browsing therefore
/// owes the camera a call to `endBrowsing()`, which always leaves it recording: a dash camera that was found idle
/// is started too, because "zero seconds recorded" is also what it reports in the first second of a clip.
public actor CameraSession {
    private enum Stage {
        /// Movie mode as far as known: before browsing, after it, or after a step failed half-way.
        case elsewhere
        case playback
        /// Movie mode with recording and live view stopped.
        case menu
    }

    public let client: CameraClient
    /// The camera was taken out of recording and has not been put back yet. True from the first change
    /// `beginBrowsing()` or `openMenu()` makes, also when it fails half-way, until `endBrowsing()` succeeds.
    public private(set) var mustRestore: Bool
    private var stage = Stage.elsewhere
    /// An actor lets a second call in while the first one waits for the camera; the steps of two must not mix.
    private let turns = SerialGate()

    /// `mustRestore`: an earlier run of the app left the camera without ending.
    public init(client: CameraClient, mustRestore: Bool = false) {
        self.client = client
        self.mustRestore = mustRestore
    }

    public func beginBrowsing() async throws {
        try await turns.run { try await self.enterPlayback() }
    }

    /// Readies the camera for menu commands: it takes those of the movie group in movie mode only, and none
    /// while it records or shows live view. `beginBrowsing()` leads back to the files.
    public func openMenu() async throws {
        try await turns.run { try await self.enterMenu() }
    }

    public func endBrowsing() async throws {
        try await turns.run { try await self.resumeRecording() }
    }

    private func enterPlayback() async throws {
        switch stage {
        case .playback:
            return
        case .menu:
            try await setLiveView(true)
        case .elsewhere:
            try await stopRecording()
        }
        try await client.setMode(.playback)
        stage = .playback
    }

    private func enterMenu() async throws {
        guard stage != .menu else { return }
        if stage == .elsewhere {
            try await stopRecording()
        }
        stage = .elsewhere
        try await client.setMode(.movie)
        do {
            try await client.setRecording(false)
        } catch CameraError.rejected {
            // Only a camera that began recording by itself on the mode change has something to stop.
        }
        try await setLiveView(false)
        stage = .menu
    }

    private func resumeRecording() async throws {
        guard mustRestore else { return }
        if stage == .menu {
            try await setLiveView(true)
        } else {
            try await client.setMode(.movie)
        }
        stage = .elsewhere
        do {
            try await client.setRecording(true)
        } catch let error as CameraError {
            // A camera that started recording by itself on the mode change refuses a second start.
            guard case .rejected = error, (try? await client.recordingSeconds()) ?? 0 > 0 else { throw error }
        }
        mustRestore = false
    }

    private func stopRecording() async throws {
        var seconds = 0
        do {
            seconds = try await client.recordingSeconds()
        } catch CameraError.rejected {
            // A camera without this command is treated like one that reports zero.
        }
        mustRestore = true
        do {
            try await client.setRecording(false)
        } catch CameraError.rejected where seconds == 0 {
            // Nothing to stop.
        }
    }

    private func setLiveView(_ isOn: Bool) async throws {
        do {
            try await client.setLiveView(isOn)
        } catch CameraError.rejected {
            // A camera without live view has none to switch.
        }
    }
}
