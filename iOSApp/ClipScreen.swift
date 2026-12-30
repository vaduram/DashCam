import AVKit
import DashCamCore
import Observation
import SwiftUI

/// A player for one clip that tells when the clip cannot be played and how tall its picture is.
@MainActor
@Observable
final class ClipPlayer {
    /// Seconds a clip gets to become playable. A player the camera does not answer waits without ever failing.
    static let patience = 30

    let player: AVPlayer
    private(set) var hasFailed = false
    /// The system's description of the failure with its error code; nil when the clip just never became playable.
    private(set) var failure: String?
    private(set) var pictureHeight: Int?
    private let log: EventLog
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var notices: [NSObjectProtocol] = []
    @ObservationIgnored private var watchdog: Task<Void, Never>?

    init(url: URL, log: EventLog) {
        self.log = log
        // The camera's Wi-Fi has no internet; without the ban the player may look for the camera over mobile data.
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: [AVURLAssetAllowsCellularAccessKey: false]))
        player = AVPlayer(playerItem: item)
        log.add(.play, "opens \(url.isFileURL ? url.lastPathComponent : url.absoluteString)")
        let buffering = Pace()
        let jumps = Pace()
        observations = [
            item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                let hasFailed = item.status == .failed
                let failure = (item.error as NSError?).map { "\($0.localizedDescription) (\($0.domain) \($0.code))" }
                let cause = item.error.map { ": " + EventLog.text(of: $0) } ?? ""
                log.add(.play, "the clip is \(statusName(item.status))\(cause)")
                Task { @MainActor [weak self] in
                    if hasFailed {
                        self?.failure = failure
                        self?.hasFailed = true
                    }
                }
            },
            item.observe(\.presentationSize, options: [.initial, .new]) { [weak self] item, _ in
                let height = Int(item.presentationSize.height)
                Task { @MainActor [weak self] in
                    if height > 0 {
                        self?.pictureHeight = height
                    }
                }
            },
            player.observe(\.timeControlStatus, options: [.new]) { player, _ in
                let reason = player.reasonForWaitingToPlay.map { ", \($0.rawValue)" } ?? ""
                log.add(.play, "the player is \(controlName(player.timeControlStatus))\(reason)")
            },
            item.observe(\.loadedTimeRanges, options: [.new]) { item, _ in
                guard let range = item.loadedTimeRanges.last?.timeRangeValue, buffering.allows(every: 1) else { return }
                let end = String(format: "%.1f", CMTimeRangeGetEnd(range).seconds)
                log.add(.play, "holds the clip up to \(end) s, enough to keep playing: \(item.isPlaybackLikelyToKeepUp)")
            },
        ]
        let center = NotificationCenter.default
        notices = [
            center.addObserver(forName: .AVPlayerItemNewErrorLogEntry, object: item, queue: nil) { notice in
                guard let event = (notice.object as? AVPlayerItem)?.errorLog()?.events.last else { return }
                let comment = event.errorComment ?? "no comment"
                log.add(.play, "error entry: \(event.errorDomain) \(event.errorStatusCode), \(comment), \(event.uri ?? "no address")")
            },
            center.addObserver(forName: .AVPlayerItemNewAccessLogEntry, object: item, queue: nil) { notice in
                guard let event = (notice.object as? AVPlayerItem)?.accessLog()?.events.last else { return }
                let requests = "\(event.numberOfMediaRequests) requests, \(event.numberOfBytesTransferred) B"
                log.add(.play, "access entry: \(requests), \(event.numberOfStalls) stalls, \(event.observedBitrate) bit/s seen")
            },
            center.addObserver(forName: .AVPlayerItemPlaybackStalled, object: item, queue: nil) { _ in
                log.add(.play, "the playback stalled")
            },
            center.addObserver(forName: .AVPlayerItemTimeJumped, object: item, queue: nil) { notice in
                // Dragging the slider sends dozens of these a second.
                guard let item = notice.object as? AVPlayerItem, jumps.allows(every: 1) else { return }
                log.add(.play, "the time jumped to \(String(format: "%.1f", item.currentTime().seconds)) s")
            },
            center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: nil) { _ in
                log.add(.play, "the clip played to its end")
            },
            center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: nil) { notice in
                let error = notice.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                log.add(.play, "the clip broke off: \(error.map { EventLog.text(of: $0) } ?? "no error given")")
            },
        ]
    }

    func start() {
        // The default audio session is silent while the ring switch is off.
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        player.play()
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(ClipPlayer.patience))
            guard let self, !Task.isCancelled, self.player.currentItem?.status != .readyToPlay else { return }
            let reason = self.player.reasonForWaitingToPlay?.rawValue ?? "no reason given"
            self.log.add(.play, "not playable after \(ClipPlayer.patience) s, the player waits: \(reason)")
            self.hasFailed = true
        }
    }

    /// Also lets go of the clip: a player that is only paused keeps its connection to the camera.
    func stop() {
        watchdog?.cancel()
        watchdog = nil
        observations = []
        for notice in notices {
            NotificationCenter.default.removeObserver(notice)
        }
        notices = []
        if let fetched = player.currentItem?.accessLog()?.events.last {
            let time = String(format: "%.1f", fetched.transferDuration)
            log.add(.play, "fetched \(fetched.numberOfBytesTransferred) B in \(time) s, \(fetched.numberOfStalls) stalls")
        }
        log.add(.play, "closes at \(String(format: "%.1f", player.currentTime().seconds)) s")
        player.pause()
        player.replaceCurrentItem(with: nil)
    }
}

/// Lets a line into the log once in a while, from whichever thread asks.
private final class Pace: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast

    func allows(every seconds: TimeInterval) -> Bool {
        lock.withLock {
            let now = Date()
            guard now.timeIntervalSince(last) >= seconds else { return false }
            last = now
            return true
        }
    }
}

private func statusName(_ status: AVPlayerItem.Status) -> String {
    switch status {
    case .readyToPlay: "ready to play"
    case .failed: "failed"
    default: "not ready yet"
    }
}

private func controlName(_ status: AVPlayer.TimeControlStatus) -> String {
    switch status {
    case .playing: "playing"
    case .paused: "paused"
    default: "waiting"
    }
}

/// A recording on the camera: played straight from it, with the ways to keep or delete it.
struct ClipScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let file: CameraFile
    @State private var clip: ClipPlayer?
    @State private var photo: UIImage?
    @State private var cannotPlay = false
    @State private var playFailure: String?
    @State private var asksToDelete = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                media
                VStack(alignment: .leading, spacing: 14) {
                    Text(verbatim: title).font(.title2.bold())
                    tiles
                    actions
                    note
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 16)
        }
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear(perform: stop)
        .logged(as: "recording \(file.name)")
        .onAppear {
            let offersPlay = file.kind == .video && model.canStream
            let transfer = model.transfers[file.id].map { "\($0)" } ?? "none"
            let kept = "on the iPhone \(model.isStored(file)), transfer \(transfer), read-only \(file.isReadOnly)"
            model.log.add(.user, "the recording \(file.name) is \(file.kind): Play offered \(offersPlay), \(kept)")
        }
        .task {
            if file.kind == .photo {
                photo = await model.photo(file)
            }
        }
        .onChange(of: asksToDelete) { _, asks in
            if !asks {
                model.log.add(.user, "the question about deleting closed")
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                stop()
            }
        }
        .onChange(of: clip?.hasFailed) { _, hasFailed in
            if hasFailed == true {
                playFailure = clip?.failure
                stop()
                cannotPlay = true
            }
        }
        .confirmationDialog("Delete this recording from the camera?", isPresented: $asksToDelete, titleVisibility: .visible) {
            Button("Delete from the camera", role: .destructive) {
                model.log.add(.user, "tap Delete from the camera for \(file.name)")
                stop()
                Task {
                    await model.delete(file)
                    if !model.cameraFiles.contains(file) {
                        dismiss()
                    }
                }
            }
        } message: {
            Text(verbatim: file.name)
        }
    }

    private var title: String {
        guard let startedAt = file.startedAt else { return file.name }
        return startedAt.formatted(date: .abbreviated, time: .shortened)
    }

    @ViewBuilder private var media: some View {
        if let clip {
            VideoPlayer(player: clip.player).aspectRatio(16 / 9, contentMode: .fit)
        } else if let photo {
            Image(uiImage: photo).resizable().scaledToFit()
        } else {
            poster.overlay {
                if file.kind == .video, !cannotPlay, model.canStream {
                    Button(action: start) {
                        Image(systemName: "play.fill")
                            .font(.title2)
                            .foregroundStyle(Color.white)
                            .frame(width: 64, height: 64)
                            .background(Color.black.opacity(0.6), in: Circle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Play")
                }
            }
        }
    }

    private var poster: some View {
        ClipThumbnail(image: model.thumbnails[file.id], isPhoto: file.kind == .photo, badge: file.badge, cornerRadius: 0)
    }

    private var tiles: some View {
        HStack(spacing: 10) {
            if let duration = file.duration {
                StatTile(label: "Length", value: ClipText.length(duration))
            }
            StatTile(label: "Size", value: ClipText.size(file.size))
            if let height = clip?.pictureHeight {
                StatTile(label: "Picture", value: ClipText.picture(height: height))
            }
        }
    }

    @ViewBuilder private var actions: some View {
        let transfer = model.transfers[file.id]
        if model.isStored(file) {
            QuietLine("Saved on the iPhone.", systemImage: "checkmark.circle.fill")
        } else if case .running(let fraction)? = transfer {
            let percent = fraction.formatted(.percent.precision(.fractionLength(0)))
            Button {} label: {
                HStack(spacing: 8) {
                    ProgressView().tint(Theme.onAccent)
                    Text("Downloading \(percent)").monospacedDigit()
                }
            }
            .buttonStyle(.action(.primary, wide: true))
            .disabled(true)
        } else if transfer == .waiting {
            Button {} label: {
                Label("Waiting to download", systemImage: "clock")
            }
            .buttonStyle(.action(.secondary, wide: true))
            .disabled(true)
        } else {
            let label: LocalizedStringKey = transfer == .failed ? "Download again" : "Download to the iPhone"
            Button {
                model.log.add(.user, "tap \(transfer == .failed ? "Download again" : "Download to the iPhone") on \(file.name)")
                stop()
                model.download(file)
            } label: {
                Label(label, systemImage: "arrow.down.to.line")
            }
            .buttonStyle(.action(.primary, wide: true))
        }
        if file.isReadOnly {
            QuietLine("Locked. The camera will not delete it.", systemImage: "lock.fill")
        } else {
            Button {
                model.log.add(.user, "tap Delete from the camera on \(file.name), the app asks first")
                asksToDelete = true
            } label: {
                Label("Delete from the camera", systemImage: "trash")
            }
            .buttonStyle(.action(.destructive, wide: true))
            .disabled(model.isDownloading)
        }
    }

    @ViewBuilder private var note: some View {
        if cannotPlay {
            QuietLine("The camera cannot play this recording directly. Download it.", systemImage: "exclamationmark.triangle")
            Group {
                if let playFailure {
                    Text(verbatim: playFailure)
                } else {
                    Text("The recording did not start within \(ClipPlayer.patience) seconds.")
                }
            }
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        } else if clip != nil {
            QuietLine("Playing straight from the camera.", systemImage: "wifi")
        } else if file.kind == .video, model.hasPendingTransfers {
            QuietLine("It can be played once the downloads finish.", systemImage: "arrow.down.circle")
        }
    }

    private func start() {
        model.log.add(.user, "tap Play on \(file.name)")
        guard file.kind == .video, clip == nil, !cannotPlay, let url = model.beginStreaming(file) else { return }
        let clip = ClipPlayer(url: url, log: model.log)
        self.clip = clip
        clip.start()
    }

    private func stop() {
        clip?.stop()
        clip = nil
        model.endStreaming()
    }
}
