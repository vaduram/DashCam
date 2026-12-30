import DashCamCore
import Observation
import UIKit

@MainActor
@Observable
final class AppModel {
    enum Tab: Hashable {
        case camera
        case downloads
    }

    enum Connection: Equatable {
        case disconnected
        /// Asking until the camera answers; nothing sent so far changes it.
        case searching
        case connecting
        case connected
        /// Putting the camera back into recording.
        case leaving
    }

    enum Transfer: Equatable {
        case waiting
        case running(Double)
        case failed
    }

    enum SettingsState: Equatable {
        case closed
        case opening
        case open
        /// The camera is on its way back to playback mode.
        case closing
        case failed(String)
    }

    var tab = Tab.camera
    /// Text of the alert on screen.
    var message: String?
    private(set) var connection = Connection.disconnected
    /// The camera has kept silent for so long that something other than the Wi-Fi may be in the way.
    private(set) var searchIsLong = false
    private(set) var cameraFiles: [CameraFile] = []
    private(set) var stored: [StoredRecording] = []
    private(set) var transfers: [CameraFile.ID: Transfer] = [:]
    private(set) var firmware: String?
    private(set) var freeSpace: Int64?
    private(set) var thumbnails: [CameraFile.ID: UIImage] = [:]
    private(set) var settings: [CameraSetting] = []
    private(set) var settingsState = SettingsState.closed
    /// The item whose change is on its way to the camera.
    private(set) var settingInFlight: CameraSetting.ID?
    private(set) var clockWasSet = false
    /// A clip plays straight from the camera. The player talks to it on its own, so the app sends nothing meanwhile.
    private(set) var isStreaming = false
    /// The camera was left in playback mode and could not be put back, so it may not be recording.
    private(set) var recordingNotRestored = false

    private let isDemo: Bool
    private let client: CameraClient
    private let session: CameraSession
    private let library: RecordingLibrary
    private let downloader: FileDownloader
    private let link: CameraLink
    private var heartbeat: Task<Void, Never>?
    private var thumbnailWorker: Task<Void, Never>?
    private var searchAttempt = 0
    private var settingsAttempt = 0
    private var waitingDownloads: [CameraFile] = []
    private var downloadWorker: Task<Void, Never>?
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    /// `-demo` runs the app against a camera in memory; `-screen camera` or `-screen downloads` opens that screen.
    init(arguments: [String]) {
        let isDemo = arguments.contains("-demo")
        let screen = arguments.firstIndex(of: "-screen").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        let downloader = FileDownloader()
        let link = CameraLink(delegate: downloader)
        let transport: any CameraTransport = isDemo ? DemoCamera() : URLSessionTransport(link: link)
        let client = CameraClient(transport: transport)
        // Set while the camera is out of recording, so that a run which was killed in that state is noticed.
        let mustRestore = !isDemo && UserDefaults.standard.bool(forKey: Self.mustRestoreKey)
        self.isDemo = isDemo
        self.client = client
        self.downloader = downloader
        self.link = link
        session = CameraSession(client: client, mustRestore: mustRestore)
        library = RecordingLibrary(directory: Self.recordingsDirectory)
        recordingNotRestored = mustRestore
        reloadStored()
        guard isDemo else { return }
        if screen == "downloads" {
            tab = .downloads
        }
        if screen == "camera" {
            Task {
                await connect()
                if let file = cameraFiles.first(where: { !isStored($0) }) {
                    transfers[file.id] = .running(0.4)
                }
            }
        }
    }

    // MARK: - Camera

    /// Waits for the camera to answer, so the iPhone may join its Wi-Fi after the call as well as before it.
    func connect() async {
        guard connection == .disconnected else { return }
        connection = .searching
        guard await findCamera(), connection == .searching else { return }
        connection = .connecting
        remember(mustRestore: true)
        do {
            cameraFiles = try await openCamera()
        } catch {
            await leaveCamera()
            connection = .disconnected
            message = Self.text(for: error)
            return
        }
        recordingNotRestored = false
        connection = .connected
        UIApplication.shared.isIdleTimerDisabled = true
        startHeartbeat()
        firmware = try? await client.firmwareVersion()
        freeSpace = try? await client.freeSpace()
        loadThumbnails()
    }

    func cancelConnect() {
        guard connection == .searching else { return }
        connection = .disconnected
    }

    /// Asks until the camera answers; false when the search was called off meanwhile.
    private func findCamera() async -> Bool {
        searchAttempt += 1
        let attempt = searchAttempt
        let began = Date()
        searchIsLong = false
        while connection == .searching, attempt == searchAttempt {
            // A camera found while the app is off screen is left alone: leaving the app is what starts the
            // recording again, and that moment has passed.
            guard UIApplication.shared.applicationState == .active else {
                try? await Task.sleep(for: .milliseconds(300))
                continue
            }
            let answers = await cameraAnswers(within: 4)
            guard connection == .searching, attempt == searchAttempt else { return false }
            if answers, UIApplication.shared.applicationState == .active {
                return true
            }
            searchIsLong = Date().timeIntervalSince(began) > 20
            try? await Task.sleep(for: .seconds(2))
        }
        return false
    }

    /// On a Wi-Fi without the camera a request may hang for its whole timeout; the search asks again sooner.
    private func cameraAnswers(within seconds: Double) async -> Bool {
        let client = client
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                await client.isPresent()
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(seconds))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }

    private func openCamera() async throws -> [CameraFile] {
        try await session.beginBrowsing()
        do {
            return try await client.files()
        } catch CameraError.rejected {
            // After a lost connection the app still takes the camera for being in playback mode, while the
            // camera may have restarted since: enter the mode again.
            try await session.endBrowsing()
            try await session.beginBrowsing()
            return try await client.files()
        }
    }

    func refresh() async {
        guard connection == .connected, !isDownloading, !isStreaming, settingsState == .closed else { return }
        do {
            let files = try await openCamera()
            guard connection == .connected else { return }
            cameraFiles = files
            freeSpace = try? await client.freeSpace()
            loadThumbnails()
        } catch is CancellationError {
            return
        } catch {
            message = Self.text(for: error)
        }
    }

    func disconnect() async {
        guard connection == .connected else { return }
        connection = .leaving
        stopWork()
        await leaveCamera()
        connection = .disconnected
    }

    /// Leaving the app must not leave the camera idle: it gets the time the system grants a background task.
    func leaveCameraInBackground() {
        guard connection != .disconnected, connection != .searching, backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated {
                self?.endBackgroundTask()
            }
        }
        Task {
            while connection == .connecting {
                try? await Task.sleep(for: .milliseconds(200))
            }
            await disconnect()
            while connection == .leaving {
                try? await Task.sleep(for: .milliseconds(200))
            }
            endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    func retryRestore() async {
        guard connection == .disconnected else { return }
        connection = .leaving
        let failure = await leaveCamera()
        connection = .disconnected
        if let failure {
            message = Self.text(for: failure)
        }
    }

    func delete(_ file: CameraFile) async {
        guard connection == .connected, !isStreaming, settingsState == .closed else { return }
        do {
            try await client.delete(file)
            cameraFiles.removeAll { $0.id == file.id }
            waitingDownloads.removeAll { $0.id == file.id }
            transfers[file.id] = nil
            thumbnails[file.id] = nil
        } catch is CancellationError {
            return
        } catch {
            message = Self.text(for: error)
        }
    }

    /// Puts the camera back into recording; the error when that failed.
    @discardableResult
    private func leaveCamera() async -> Error? {
        var failure: Error?
        do {
            try await session.endBrowsing()
        } catch {
            failure = error
        }
        let mustRestore = await session.mustRestore
        recordingNotRestored = mustRestore
        remember(mustRestore: mustRestore)
        return failure
    }

    private func remember(mustRestore: Bool) {
        if !isDemo {
            UserDefaults.standard.set(mustRestore, forKey: Self.mustRestoreKey)
        }
    }

    private static let mustRestoreKey = "cameraMustRestore"

    private func stopWork() {
        heartbeat?.cancel()
        heartbeat = nil
        thumbnailWorker?.cancel()
        thumbnailWorker = nil
        thumbnails = [:]
        settings = []
        settingsState = .closed
        settingInFlight = nil
        clockWasSet = false
        isStreaming = false
        downloadWorker?.cancel()
        downloadWorker = nil
        waitingDownloads = []
        transfers = [:]
        cameraFiles = []
        firmware = nil
        freeSpace = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func startHeartbeat() {
        heartbeat = Task { [weak self] in
            var misses = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard let self, !Task.isCancelled else { return }
                if self.isStreaming {
                    misses = 0
                    continue
                }
                do {
                    try await self.client.ping()
                    misses = 0
                } catch is CancellationError {
                    return
                } catch CameraError.unreachable {
                    misses += 1
                    if misses == 3 {
                        self.cameraLost()
                        return
                    }
                } catch {
                    // Any other error is still an answer from the camera.
                    misses = 0
                }
            }
        }
    }

    private func cameraLost() {
        guard connection == .connected else { return }
        stopWork()
        connection = .disconnected
        recordingNotRestored = true
        message = String(localized: "The connection to the camera was lost.")
    }

    // MARK: - Thumbnails

    /// Fetches the pictures of the listed files one after another, newest first, skipping those already here.
    private func loadThumbnails() {
        thumbnailWorker?.cancel()
        guard connection == .connected, !isStreaming, settingsState == .closed else { return }
        let files = cameraFiles
        thumbnailWorker = Task { [weak self] in
            for file in files {
                guard let self, !Task.isCancelled else { return }
                guard self.thumbnails[file.id] == nil else { continue }
                do {
                    let data = try await self.client.thumbnail(of: file)
                    guard !Task.isCancelled else { return }
                    self.thumbnails[file.id] = UIImage(data: data)
                } catch CameraError.unreachable {
                    return
                } catch {
                    // A file the camera makes no picture of keeps its placeholder.
                }
            }
        }
    }

    /// The photo itself; nil when the camera does not hand it out now.
    func photo(_ file: CameraFile) async -> UIImage? {
        guard connection == .connected, !isStreaming, settingsState == .closed else { return nil }
        return (try? await client.contents(of: file)).flatMap { UIImage(data: $0) }
    }

    // MARK: - Playing from the camera

    /// Whether a clip can play from the camera now: not while a transfer occupies it or its menu is open.
    var canStream: Bool {
        connection == .connected && settingsState == .closed && !isDemo && !hasPendingTransfers
    }

    /// The address `file` plays from, or nil when the camera is busy. Until `endStreaming()` the app keeps quiet.
    func beginStreaming(_ file: CameraFile) -> URL? {
        guard canStream else { return nil }
        isStreaming = true
        thumbnailWorker?.cancel()
        // The player opens sockets of its own; the app lets go of its idle one first.
        link.hangUp()
        return client.endpoint.fileURL(file)
    }

    func endStreaming() {
        guard isStreaming else { return }
        isStreaming = false
        if connection == .connected {
            loadThumbnails()
        }
    }

    // MARK: - Camera settings

    /// The menu needs the camera out of playback mode, which would cut a transfer or a playing clip off.
    var canOpenSettings: Bool {
        connection == .connected && !isStreaming && !hasPendingTransfers
    }

    func openSettings() async {
        while settingsState == .closing {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard canOpenSettings, settingsState != .opening, settingsState != .open else { return }
        settingsState = .opening
        settingsAttempt += 1
        let attempt = settingsAttempt
        thumbnailWorker?.cancel()
        do {
            try await session.openMenu()
            let settings = try await client.settings()
            guard settingsState == .opening, attempt == settingsAttempt else { return }
            self.settings = settings
            settingsState = .open
        } catch {
            guard settingsState == .opening, attempt == settingsAttempt else { return }
            settingsState = .failed(Self.text(for: error))
        }
    }

    func closeSettings() async {
        guard settingsState != .closed, settingsState != .closing else { return }
        settingsState = .closing
        settings = []
        clockWasSet = false
        // A change on its way also stores the menu; the mode switch must not come between the two.
        while settingInFlight != nil {
            try? await Task.sleep(for: .milliseconds(50))
        }
        if connection == .connected {
            do {
                try await session.beginBrowsing()
            } catch {
                if connection == .connected {
                    message = Self.text(for: error)
                }
            }
        }
        guard settingsState == .closing else { return }
        settingsState = .closed
        loadThumbnails()
    }

    func change(_ setting: CameraSetting, to index: Int) async {
        guard settingsState == .open, settingInFlight == nil, setting.selected != index,
              let position = settings.firstIndex(where: { $0.id == setting.id })
        else { return }
        settingInFlight = setting.id
        settings[position].selected = index
        do {
            try await client.change(setting, to: index)
        } catch {
            if settingsState == .open, let position = settings.firstIndex(where: { $0.id == setting.id }) {
                settings[position].selected = setting.selected
                message = Self.text(for: error)
            }
        }
        settingInFlight = nil
    }

    func setCameraClock() async {
        guard settingsState == .open else { return }
        do {
            try await client.setClock(to: Date())
            clockWasSet = settingsState == .open
        } catch {
            if settingsState == .open {
                message = Self.text(for: error)
            }
        }
    }

    // MARK: - Downloads

    func isStored(_ file: CameraFile) -> Bool {
        library.holds(file, among: stored)
    }

    /// A download occupies the camera, so a command sent meanwhile waits for its end.
    var isDownloading: Bool {
        transfers.values.contains { transfer in
            if case .running = transfer { return true }
            return false
        }
    }

    /// A download runs or waits for its turn.
    var hasPendingTransfers: Bool {
        transfers.values.contains { $0 != .failed }
    }

    func download(_ file: CameraFile) {
        guard connection == .connected, !isDemo, !isStreaming, settingsState == .closed, !isStored(file) else { return }
        guard transfers[file.id] == nil || transfers[file.id] == .failed else { return }
        transfers[file.id] = .waiting
        waitingDownloads.append(file)
        if downloadWorker == nil {
            downloadWorker = Task { await runDownloads() }
        }
    }

    private func runDownloads() async {
        while !Task.isCancelled, let file = waitingDownloads.first {
            waitingDownloads.removeFirst()
            await fetch(file)
        }
        if !Task.isCancelled {
            downloadWorker = nil
        }
    }

    private func fetch(_ file: CameraFile) async {
        transfers[file.id] = .running(0)
        let url = client.endpoint.fileURL(file)
        let downloader = downloader
        let link = link
        do {
            let downloaded = try await client.whileIdle {
                try await downloader.download(url, in: link.session, expectedSize: file.size) { fraction in
                    Task { @MainActor in
                        self.report(fraction, for: file)
                    }
                }
            }
            do {
                try library.add(fileAt: downloaded, from: file)
            } catch {
                try? FileManager.default.removeItem(at: downloaded)
                throw error
            }
            transfers[file.id] = nil
            reloadStored()
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            transfers[file.id] = .failed
            message = Self.text(for: error)
        }
    }

    private func report(_ fraction: Double, for file: CameraFile) {
        if case .running? = transfers[file.id] {
            transfers[file.id] = .running(fraction)
        }
    }

    // MARK: - Downloaded recordings

    func url(of recording: StoredRecording) -> URL {
        library.url(of: recording)
    }

    func reloadStored() {
        if isDemo {
            stored = DemoCamera.sampleFiles.suffix(3).map { file in
                let name = file.path.split(separator: "\\").last.map(String.init) ?? file.path
                return StoredRecording(fileName: name, size: file.size, recordedAt: Self.demoTime.date(from: file.time))
            }
            return
        }
        do {
            stored = try library.recordings()
        } catch {
            message = error.localizedDescription
        }
    }

    func remove(_ recording: StoredRecording) {
        guard !isDemo else { return }
        do {
            try library.remove(recording)
        } catch {
            message = error.localizedDescription
        }
        reloadStored()
    }

    private static let demoTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy/MM/dd HH:mm:ss"
        return formatter
    }()

    /// `Documents/Recordings`, which the Files app shows under "On My iPhone". Kept out of the iCloud backup:
    /// the clips are large and the camera or the user holds the originals.
    private static var recordingsDirectory: URL {
        var directory = URL.documentsDirectory.appendingPathComponent("Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? directory.setResourceValues(values)
        return directory
    }

    // MARK: - Messages

    private static func text(for error: Error) -> String {
        if let error = error as? CameraError {
            switch error {
            case .unreachable:
                // iOS may refuse the very first request while its local network question is still on screen.
                return String(localized: "The camera does not answer. Check that the iPhone is on the camera's Wi-Fi and that DashCam is allowed in Settings, Privacy & Security, Local Network.")
            case .rejected(.deleteFile, NovatekStatus.fileLocked):
                return String(localized: "The camera keeps this recording locked and will not delete it.")
            case .rejected(let command, let status):
                return String(localized: "The camera refused the request (command \(command.rawValue), status \(status)).")
            case .http(let status):
                return String(localized: "The camera answered with an error (HTTP \(status)).")
            case .unreadableReply:
                return String(localized: "The camera sent a reply this app does not understand.")
            }
        }
        if let error = error as? DownloadError {
            switch error {
            case .http(let status):
                return String(localized: "The camera answered with an error (HTTP \(status)).")
            case .incomplete(let received, let expected):
                let got = received.formatted(.byteCount(style: .file))
                let whole = expected.formatted(.byteCount(style: .file))
                return String(localized: "The download stopped early: \(got) of \(whole) arrived.")
            case .interrupted(let reason, let received):
                let got = received.formatted(.byteCount(style: .file))
                guard let reason else {
                    return String(localized: "The download was interrupted after \(got).")
                }
                return String(localized: "The download was interrupted after \(got): \(reason)")
            }
        }
        return error.localizedDescription
    }
}
