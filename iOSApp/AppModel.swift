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

    var tab = Tab.camera {
        didSet {
            if tab != oldValue {
                log.add(.user, "tab \(tab)")
            }
        }
    }
    /// Text of the alert on screen.
    var message: String? {
        didSet {
            if let message, message != oldValue {
                log.add(.app, "alert: \(message)")
            } else if message == nil, oldValue != nil {
                log.add(.user, "closed the alert")
            }
        }
    }
    private(set) var connection = Connection.disconnected {
        didSet {
            if connection != oldValue {
                log.add(.app, "connection: \(oldValue) -> \(connection)")
            }
        }
    }
    /// The camera has kept silent for so long that something other than the Wi-Fi may be in the way.
    private(set) var searchIsLong = false {
        didSet {
            if searchIsLong, !oldValue {
                log.add(.app, "the search takes long; the hint about Local Network shows")
            }
        }
    }
    /// The camera's Wi-Fi as the user typed it in; Connect asks iOS to join it.
    private(set) var cameraWiFi: CameraWiFi?
    /// iOS did not join that Wi-Fi during this search.
    private(set) var wifiJoinFailed = false
    private(set) var cameraFiles: [CameraFile] = []
    private(set) var stored: [StoredRecording] = []
    private(set) var transfers: [CameraFile.ID: Transfer] = [:]
    private(set) var firmware: String?
    private(set) var freeSpace: Int64?
    private(set) var thumbnails: [CameraFile.ID: UIImage] = [:]
    private(set) var settings: [CameraSetting] = []
    private(set) var settingsState = SettingsState.closed {
        didSet {
            if settingsState != oldValue {
                log.add(.app, "settings: \(oldValue) -> \(settingsState)")
            }
        }
    }
    /// The item whose change is on its way to the camera.
    private(set) var settingInFlight: CameraSetting.ID?
    private(set) var clockWasSet = false
    /// A clip plays straight from the camera. The player talks to it on its own, so the app sends nothing meanwhile.
    private(set) var isStreaming = false
    /// The camera was left in playback mode and could not be put back, so it may not be recording.
    private(set) var recordingNotRestored = false {
        didSet {
            if recordingNotRestored != oldValue {
                log.add(.app, "the camera may not be recording: \(recordingNotRestored)")
            }
        }
    }
    /// What the app did and what the camera answered, kept on the phone for finding the cause of a failure.
    let log: EventLog
    let logFile: URL

    private let isDemo: Bool
    private let client: CameraClient
    private let session: CameraSession
    private let library: RecordingLibrary
    private let downloader: FileDownloader
    private let link: CameraLink
    private var networkWatch: NetworkWatch?
    private var heartbeat: Task<Void, Never>?
    private var thumbnailWorker: Task<Void, Never>?
    /// Files the camera makes no picture of; asking again would only take its time.
    private var pictureless: Set<CameraFile.ID> = []
    private var searchAttempt = 0
    private var joinAttempt = 0
    private var settingsAttempt = 0
    private var waitingDownloads: [CameraFile] = []
    private var downloadWorker: Task<Void, Never>?
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid

    /// `-demo` runs the app against a camera in memory; `-screen camera` or `-screen downloads` opens that screen.
    init(arguments: [String]) {
        let isDemo = arguments.contains("-demo")
        let screen = arguments.firstIndex(of: "-screen").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        let logFile = Self.logFile
        let log = EventLog(file: logFile)
        let downloader = FileDownloader(log: log)
        let link = CameraLink(delegate: downloader)
        let transport: any CameraTransport = isDemo ? DemoCamera() : URLSessionTransport(link: link, log: log)
        let client = CameraClient(transport: transport)
        // Set while the camera is out of recording, so that a run which was killed in that state is noticed.
        let mustRestore = !isDemo && UserDefaults.standard.bool(forKey: Self.mustRestoreKey)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let system = ProcessInfo.processInfo.operatingSystemVersionString
        log.add(.app, "start: DashCam \(version) (\(build)), iOS \(system), demo \(isDemo), camera left out of recording \(mustRestore)")
        self.log = log
        self.logFile = logFile
        self.isDemo = isDemo
        self.client = client
        self.downloader = downloader
        self.link = link
        session = CameraSession(client: client, mustRestore: mustRestore)
        library = RecordingLibrary(directory: Self.recordingsDirectory)
        recordingNotRestored = mustRestore
        let wifi = isDemo ? nil : CameraWiFiStore.load()
        cameraWiFi = wifi
        log.add(.app, "the camera's Wi-Fi kept in the app: \(wifi?.name ?? "none")")
        networkWatch = NetworkWatch(log: log) { [weak self] in
            Task { @MainActor in
                self?.wifiLeft()
            }
        }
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
        guard connection == .disconnected else {
            skip("connecting")
            return
        }
        connection = .searching
        joinWiFi()
        guard await findCamera(), connection == .searching else { return }
        connection = .connecting
        remember(mustRestore: true)
        do {
            cameraFiles = try await openCamera()
        } catch {
            log.add(.app, "opening the camera failed: \(EventLog.text(of: error))")
            await leaveCamera()
            connection = .disconnected
            message = Self.text(for: error)
            return
        }
        log.add(.app, "the camera lists \(Self.summary(of: cameraFiles))")
        recordingNotRestored = false
        connection = .connected
        UIApplication.shared.isIdleTimerDisabled = true
        startHeartbeat()
        firmware = try? await client.firmwareVersion()
        freeSpace = try? await client.freeSpace()
        log.add(.app, "firmware \(firmware ?? "unknown"), free space \(freeSpace.map { "\($0) B" } ?? "unknown")")
        loadThumbnails()
    }

    func cancelConnect() {
        guard connection == .searching else {
            skip("calling the search off")
            return
        }
        log.add(.app, "the search was called off")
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
                log.add(.app, "the camera answered \(began.elapsed) after Connect")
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
        guard connection == .connected, !isDownloading, !isStreaming, settingsState == .closed else {
            skip("refreshing the list")
            return
        }
        do {
            let files = try await openCamera()
            guard connection == .connected else { return }
            cameraFiles = files
            log.add(.app, "refreshed: the camera lists \(Self.summary(of: files))")
            freeSpace = try? await client.freeSpace()
            loadThumbnails()
        } catch is CancellationError {
            return
        } catch {
            show(error, after: "refreshing the list")
        }
    }

    func disconnect() async {
        guard connection == .connected else {
            skip("leaving the camera")
            return
        }
        connection = .leaving
        stopWork()
        await leaveCamera()
        connection = .disconnected
        leaveWiFi()
    }

    /// Leaving the app must not leave the camera idle: it gets the time the system grants a background task.
    func leaveCameraInBackground() {
        guard connection != .disconnected, connection != .searching, backgroundTask == .invalid else { return }
        log.add(.app, "the app left the screen while \(connection); the camera goes back to recording")
        backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated {
                self?.log.add(.app, "the time the system gives in the background ran out")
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
        guard connection == .disconnected else {
            skip("starting the recording")
            return
        }
        connection = .leaving
        await returnToCamera()
        let failure = await leaveCamera()
        connection = .disconnected
        leaveWiFi()
        if let failure {
            message = Self.text(for: failure)
        }
    }

    // MARK: - The camera's Wi-Fi

    func save(_ wifi: CameraWiFi) {
        guard wifi.isUsable else {
            skip("saving a Wi-Fi with a name or a password of a wrong length")
            return
        }
        guard isDemo || CameraWiFiStore.save(wifi) else {
            log.add(.app, "the keychain did not take the Wi-Fi's password")
            message = String(localized: "The iPhone could not store the password.")
            return
        }
        cameraWiFi = wifi
        log.add(.app, "the camera's Wi-Fi is \(wifi.name) now; Connect joins it")
    }

    func forgetWiFi() {
        guard connection == .disconnected, let wifi = cameraWiFi else {
            skip("forgetting the camera's Wi-Fi")
            return
        }
        if !isDemo {
            CameraWiFiStore.forget()
            CameraWiFiStore.leave(wifi)
        }
        cameraWiFi = nil
        log.add(.app, "the camera's Wi-Fi \(wifi.name) is forgotten; Connect waits for a join in Settings")
    }

    /// Runs beside the search: iOS answers before the join is over, so only the camera's reply tells that it worked.
    private func joinWiFi() {
        wifiJoinFailed = false
        joinAttempt += 1
        guard !isDemo, let wifi = cameraWiFi else { return }
        let attempt = joinAttempt
        log.add(.net, "asks iOS to join the Wi-Fi \(wifi.name)")
        Task {
            switch await CameraWiFiStore.join(wifi) {
            case .accepted:
                log.add(.net, "iOS took the request to join \(wifi.name)")
            case .declined:
                log.add(.user, "said no to joining \(wifi.name)")
            case .failed(let reason):
                log.add(.net, "iOS did not join \(wifi.name): \(reason)")
                if attempt == joinAttempt, connection == .searching {
                    wifiJoinFailed = true
                }
            }
        }
    }

    /// The recording cannot be started from another network, so iOS is asked to go back to the camera's first,
    /// and the camera gets a moment to answer there.
    private func returnToCamera() async {
        guard !isDemo, let wifi = cameraWiFi else { return }
        log.add(.net, "asks iOS to join the Wi-Fi \(wifi.name) before starting the recording")
        let result = await CameraWiFiStore.join(wifi)
        log.add(.net, "iOS answered the request to join \(wifi.name): \(result)")
        guard result == .accepted else { return }
        for _ in 0..<4 {
            if await cameraAnswers(within: 3) { return }
        }
    }

    /// Once the camera records again the iPhone may go back to its usual network; until then it has to stay in reach.
    private func leaveWiFi() {
        guard !isDemo, !recordingNotRestored, let wifi = cameraWiFi else { return }
        log.add(.net, "takes the iPhone off the Wi-Fi \(wifi.name)")
        CameraWiFiStore.leave(wifi)
    }

    /// Tells the user about `error` and writes it into the log as the system knows it.
    private func show(_ error: Error, after action: String) {
        log.add(.app, "\(action) failed: \(EventLog.text(of: error))")
        message = Self.text(for: error)
    }

    /// Writes into the log that `action` is not carried out, with the state that decides it.
    private func skip(_ action: String) {
        let busy = "playing from the camera \(isStreaming), transfers \(transfers.count), demo \(isDemo)"
        log.add(.app, "\(action) is skipped: connection \(connection), settings \(settingsState), \(busy)")
    }

    func delete(_ file: CameraFile) async {
        guard connection == .connected, !isStreaming, settingsState == .closed else {
            skip("deleting \(file.path)")
            return
        }
        do {
            try await client.delete(file)
            log.add(.app, "deleted \(file.path)")
            cameraFiles.removeAll { $0.id == file.id }
            waitingDownloads.removeAll { $0.id == file.id }
            transfers[file.id] = nil
            thumbnails[file.id] = nil
        } catch is CancellationError {
            return
        } catch {
            show(error, after: "deleting \(file.path)")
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
        if let failure {
            log.add(.app, "starting the recording failed: \(EventLog.text(of: failure)); still owed \(mustRestore)")
        } else {
            log.add(.app, "the camera was sent back to recording; still owed \(mustRestore)")
        }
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
        pictureless = []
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
                // A clip that plays or downloads occupies the camera, and its own data tell that the camera is there.
                if self.isStreaming || self.isDownloading {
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
                    self.log.add(.app, "the heartbeat got no answer, \(misses) of 2")
                    if misses == 2 {
                        self.cameraLost(saying: String(localized: "The connection to the camera was lost."))
                        return
                    }
                } catch {
                    // Any other error is still an answer from the camera.
                    misses = 0
                }
            }
        }
    }

    private func cameraLost(saying text: String) {
        guard connection == .connected else { return }
        stopWork()
        connection = .disconnected
        recordingNotRestored = true
        message = text
    }

    /// Without a Wi-Fi the camera is out of reach, so the app says so at once and does not wait for the heartbeat.
    private func wifiLeft() {
        guard connection == .connected else { return }
        log.add(.app, "the iPhone is on no Wi-Fi any more; the camera is out of reach")
        cameraLost(saying: String(localized: "The iPhone left the camera's Wi-Fi."))
    }

    // MARK: - Thumbnails

    /// Fetches the pictures of the listed files one after another, newest first, skipping those already here.
    private func loadThumbnails() {
        thumbnailWorker?.cancel()
        guard connection == .connected, !isStreaming, settingsState == .closed else { return }
        let files = cameraFiles.filter { thumbnails[$0.id] == nil && !pictureless.contains($0.id) }
        log.add(.app, "pictures: \(files.count) of \(cameraFiles.count) to fetch, \(pictureless.count) without one")
        thumbnailWorker = Task { [weak self] in
            for file in files {
                guard let self, !Task.isCancelled else { return }
                guard self.thumbnails[file.id] == nil else { continue }
                do {
                    let data = try await self.client.thumbnail(of: file)
                    guard !Task.isCancelled else { return }
                    if let picture = UIImage(data: data) {
                        self.thumbnails[file.id] = picture
                    } else {
                        self.pictureless.insert(file.id)
                    }
                } catch CameraError.unreachable {
                    return
                } catch CameraError.rejected {
                    // The file keeps its placeholder.
                    self.pictureless.insert(file.id)
                } catch {
                    // A request cut short is asked again on the next round.
                }
            }
        }
    }

    /// The photo itself; nil when the camera does not hand it out now.
    func photo(_ file: CameraFile) async -> UIImage? {
        guard connection == .connected, !isStreaming, settingsState == .closed else {
            skip("fetching the photo \(file.name)")
            return nil
        }
        let photo = (try? await client.contents(of: file)).flatMap { UIImage(data: $0) }
        log.add(.app, "the photo \(file.name) \(photo == nil ? "did not come as a picture" : "is on screen")")
        return photo
    }

    // MARK: - Playing from the camera

    /// Whether a clip can play from the camera now: not while a transfer occupies it or its menu is open.
    var canStream: Bool {
        connection == .connected && settingsState == .closed && !isDemo && !hasPendingTransfers
    }

    /// The address `file` plays from, or nil when the camera is busy. Until `endStreaming()` the app keeps quiet.
    func beginStreaming(_ file: CameraFile) -> URL? {
        guard canStream else {
            skip("playing \(file.name) from the camera")
            return nil
        }
        isStreaming = true
        thumbnailWorker?.cancel()
        // The player opens sockets of its own; the app lets go of its idle one first.
        link.hangUp()
        log.add(.app, "\(file.name) plays from the camera; the app keeps quiet and has let go of its socket")
        return client.endpoint.fileURL(file)
    }

    func endStreaming() {
        guard isStreaming else { return }
        isStreaming = false
        log.add(.app, "playing from the camera ended")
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
        guard canOpenSettings, settingsState != .opening, settingsState != .open else {
            skip("opening the camera's menu")
            return
        }
        settingsState = .opening
        settingsAttempt += 1
        let attempt = settingsAttempt
        thumbnailWorker?.cancel()
        do {
            try await session.openMenu()
            let settings = try await client.settings()
            guard settingsState == .opening, attempt == settingsAttempt else { return }
            self.settings = settings
            let items = settings.map { "\($0.name)=\($0.selected.map(String.init) ?? "?") of \($0.options.count)" }
            log.add(.app, "the camera's menu: \(items.joined(separator: ", "))")
            settingsState = .open
        } catch {
            log.add(.app, "reading the camera's menu failed: \(EventLog.text(of: error))")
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
                log.add(.app, "returning to the files failed: \(EventLog.text(of: error))")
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
        else {
            let now = "its choice is \(setting.selected.map(String.init) ?? "?"), a change on its way \(settingInFlight != nil)"
            skip("changing \(setting.name) to \(index) (\(now))")
            return
        }
        settingInFlight = setting.id
        settings[position].selected = index
        log.add(.app, "\(setting.name): choice \(setting.selected.map(String.init) ?? "?") -> \(index)")
        do {
            try await client.change(setting, to: index)
        } catch {
            log.add(.app, "changing \(setting.name) failed: \(EventLog.text(of: error))")
            if settingsState == .open, let position = settings.firstIndex(where: { $0.id == setting.id }) {
                settings[position].selected = setting.selected
                message = Self.text(for: error)
            }
        }
        settingInFlight = nil
    }

    func setCameraClock() async {
        guard settingsState == .open else {
            skip("setting the clock")
            return
        }
        do {
            try await client.setClock(to: Date())
            log.add(.app, "the camera's clock was set to the iPhone's time")
            clockWasSet = settingsState == .open
        } catch {
            log.add(.app, "setting the clock failed: \(EventLog.text(of: error))")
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
        guard connection == .connected, !isDemo, !isStreaming, settingsState == .closed, !isStored(file) else {
            skip("downloading \(file.name) (on the iPhone already \(isStored(file)))")
            return
        }
        guard transfers[file.id] == nil || transfers[file.id] == .failed else {
            skip("downloading \(file.name) (it waits or runs already)")
            return
        }
        transfers[file.id] = .waiting
        waitingDownloads.append(file)
        log.add(.app, "\(file.name) waits to download, \(waitingDownloads.count) in the queue")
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
            log.add(.app, "\(file.name) is saved on the iPhone")
            reloadStored()
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            transfers[file.id] = .failed
            show(error, after: "downloading \(file.name)")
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
            let found = try library.recordings()
            if found.count != stored.count {
                log.add(.app, "\(found.count) recordings are on the iPhone")
            }
            stored = found
        } catch {
            show(error, after: "reading the downloaded recordings")
        }
    }

    func remove(_ recording: StoredRecording) {
        guard !isDemo else {
            skip("removing \(recording.fileName)")
            return
        }
        do {
            try library.remove(recording)
            log.add(.app, "removed \(recording.fileName) from the iPhone")
        } catch {
            show(error, after: "removing \(recording.fileName)")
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

    /// In `Library/Caches`: out of the Files app and out of the iCloud backup.
    private static var logFile: URL {
        let folders = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)
        let directory = folders.first ?? FileManager.default.temporaryDirectory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("DashCam-log.txt")
    }

    /// The number of files in each folder of the card, and how many of them are read-only.
    private static func summary(of files: [CameraFile]) -> String {
        var counts: [String: Int] = [:]
        for file in files {
            let folder = file.path.split(separator: "\\").dropLast().joined(separator: "\\")
            counts[folder, default: 0] += 1
        }
        let folders = counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }
        let locked = files.filter(\.isReadOnly).count
        return "\(files.count) files (\(folders.joined(separator: ", "))), \(locked) read-only"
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
