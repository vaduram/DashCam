import AVKit
import DashCamCore
import SwiftUI

struct DownloadsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var recordingToDelete: StoredRecording?

    private static let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible())]

    var body: some View {
        NavigationStack {
            ScrollView {
                if model.stored.isEmpty {
                    StateView(systemImage: "arrow.down.circle", text: Text("Nothing downloaded yet")) {
                        Button("Open the camera") {
                            model.log.add(.user, "tap Open the camera")
                            model.tab = .camera
                        }
                        .buttonStyle(.action(.primary))
                    }
                    .padding(.top, 48)
                } else {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(RecordingDays.group(model.stored, calendar: .current, date: \.startedAt)) { day in
                            DayHeader(day: day.day, bytes: day.items.reduce(0) { $0 + $1.size })
                            LazyVGrid(columns: Self.columns, spacing: 14) {
                                ForEach(day.items) { recording in
                                    NavigationLink(value: recording) {
                                        StoredCell(recording: recording)
                                    }
                                    .buttonStyle(.press)
                                    .contextMenu {
                                        ShareLink(item: model.url(of: recording))
                                        Button(role: .destructive) {
                                            model.log.add(.user, "tap Delete on \(recording.fileName), the app asks first")
                                            recordingToDelete = recording
                                        } label: {
                                            Label("Delete", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(16)
                }
            }
            .frame(maxWidth: .infinity)
            .background(Theme.background)
            .navigationTitle("Downloaded")
            .navigationDestination(for: StoredRecording.self) { recording in
                PlayerScreen(recording: recording)
            }
            .confirmationDialog(
                "Delete this recording from the iPhone?",
                isPresented: Binding(get: { recordingToDelete != nil }, set: { if !$0 { recordingToDelete = nil } }),
                titleVisibility: .visible,
                presenting: recordingToDelete
            ) { recording in
                Button("Delete from the iPhone", role: .destructive) {
                    model.log.add(.user, "tap Delete from the iPhone for \(recording.fileName)")
                    model.remove(recording)
                }
            } message: { recording in
                Text(verbatim: recording.fileName)
            }
            .onChange(of: recordingToDelete) { _, recording in
                if recording == nil {
                    model.log.add(.user, "the question about deleting closed")
                }
            }
            .logged(as: "Downloaded")
            .onAppear {
                model.reloadStored()
            }
        }
    }
}

private struct StoredCell: View {
    @Environment(AppModel.self) private var model
    let recording: StoredRecording
    @State private var image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ClipThumbnail(
                image: image,
                isPhoto: recording.kind == .photo,
                badge: recording.kind == .photo ? .photo : nil,
                length: recording.duration.map(ClipText.length),
                cornerRadius: Corner.row
            )
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: ClipText.time(recording.startedAt) ?? recording.fileName)
                    .font(.headline)
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(Theme.text)
                Spacer(minLength: 4)
                Text(verbatim: ClipText.size(recording.size)).font(.footnote).monospacedDigit().foregroundStyle(Theme.secondary)
            }
            .padding(.horizontal, 2)
        }
        .task(id: recording.id) {
            image = await StoredThumbnails.image(of: model.url(of: recording), kind: recording.kind)
        }
    }
}

/// Small pictures of the downloaded files, made once and kept while the app runs.
enum StoredThumbnails {
    private static let cache = NSCache<NSURL, UIImage>()
    private static let size = CGSize(width: 480, height: 270)

    static func image(of url: URL, kind: CameraFile.Kind) async -> UIImage? {
        if let known = cache.object(forKey: url as NSURL) {
            return known
        }
        let made: UIImage?
        switch kind {
        case .video:
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = size
            made = (try? await generator.image(at: .zero)).map { UIImage(cgImage: $0.image) }
        case .photo:
            made = await Task.detached { UIImage(contentsOfFile: url.path)?.preparingThumbnail(of: size) }.value
        case .other:
            made = nil
        }
        if let made {
            cache.setObject(made, forKey: url as NSURL)
        }
        return made
    }
}

/// A recording on the iPhone.
struct PlayerScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let recording: StoredRecording
    @State private var clip: ClipPlayer?
    @State private var asksToDelete = false

    var body: some View {
        let url = model.url(of: recording)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                media(url)
                VStack(alignment: .leading, spacing: 14) {
                    Text(verbatim: title).font(.title2.bold())
                    HStack(spacing: 10) {
                        if let duration = recording.duration {
                            StatTile(label: "Length", value: ClipText.length(duration))
                        }
                        StatTile(label: "Size", value: ClipText.size(recording.size))
                        if let height = clip?.pictureHeight {
                            StatTile(label: "Picture", value: ClipText.picture(height: height))
                        }
                    }
                    ShareLink(item: url) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.action(.primary, wide: true))
                    .simultaneousGesture(TapGesture().onEnded { _ in
                        model.log.add(.user, "tap Share on \(recording.fileName)")
                    })
                    Button {
                        model.log.add(.user, "tap Delete from the iPhone on \(recording.fileName), the app asks first")
                        asksToDelete = true
                    } label: {
                        Label("Delete from the iPhone", systemImage: "trash")
                    }
                    .buttonStyle(.action(.destructive, wide: true))
                    QuietLine("Saved on the iPhone, also in Files.", systemImage: "iphone")
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 16)
        }
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
        .logged(as: "downloaded recording \(recording.fileName)")
        .onChange(of: asksToDelete) { _, asks in
            if !asks {
                model.log.add(.user, "the question about deleting closed")
            }
        }
        .onAppear {
            guard recording.kind == .video, clip == nil else { return }
            let clip = ClipPlayer(url: url, log: model.log)
            self.clip = clip
            clip.start()
        }
        .onDisappear {
            clip?.stop()
            clip = nil
        }
        .confirmationDialog("Delete this recording from the iPhone?", isPresented: $asksToDelete, titleVisibility: .visible) {
            Button("Delete from the iPhone", role: .destructive) {
                model.log.add(.user, "tap Delete from the iPhone for \(recording.fileName)")
                clip?.stop()
                model.remove(recording)
                dismiss()
            }
        } message: {
            Text(verbatim: recording.fileName)
        }
    }

    private var title: String {
        guard let startedAt = recording.startedAt else { return recording.fileName }
        return startedAt.formatted(date: .abbreviated, time: .shortened)
    }

    @ViewBuilder private func media(_ url: URL) -> some View {
        if let clip, !clip.hasFailed {
            VideoPlayer(player: clip.player).aspectRatio(16 / 9, contentMode: .fit)
        } else if recording.kind == .photo, let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image).resizable().scaledToFit()
        } else if recording.kind == .video, clip == nil {
            Color.black.aspectRatio(16 / 9, contentMode: .fit)
        } else {
            let text: LocalizedStringKey = recording.kind == .photo ? "The photo cannot be opened" : "The recording cannot be played"
            StateView(systemImage: recording.kind == .photo ? "photo" : "video.slash", text: Text(text)) {
                EmptyView()
            }
        }
    }
}
