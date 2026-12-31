import DashCamCore
import SwiftUI

struct CameraScreen: View {
    enum Route: Hashable {
        case clip(CameraFile)
        case settings
        case log
        case wifi
    }

    @Environment(AppModel.self) private var model
    @State private var path: [Route] = []

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                switch model.connection {
                case .disconnected:
                    ConnectView(path: $path)
                case .searching:
                    SearchingView()
                case .connecting:
                    WaitingView(text: "Connecting to the camera…")
                case .leaving:
                    WaitingView(text: "Starting the recording again…")
                case .connected:
                    CameraFilesView(path: $path)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.background)
            .navigationTitle("Camera")
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .clip(let file):
                    ClipScreen(file: file)
                case .settings:
                    SettingsScreen()
                case .log:
                    LogScreen()
                case .wifi:
                    WiFiScreen()
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.log.add(.user, "tap Log")
                        if path.last != .log {
                            path.append(.log)
                        }
                    } label: {
                        Image(systemName: "doc.text")
                    }
                    .accessibilityLabel("Log")
                }
            }
        }
        .onChange(of: model.connection) { _, connection in
            if connection != .connected {
                // The log needs no camera and stays open.
                path.removeAll { $0 != .log }
            }
        }
    }
}

private struct ConnectView: View {
    @Environment(AppModel.self) private var model
    @Binding var path: [CameraScreen.Route]

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Card {
                    VStack(spacing: 14) {
                        CameraDrawing(warns: model.recordingNotRestored)
                        if model.recordingNotRestored {
                            Text("The camera may not be recording").font(.headline)
                            Button {
                                model.log.add(.user, "tap Start recording")
                                Task { await model.retryRestore() }
                            } label: {
                                Label("Start recording", systemImage: "record.circle")
                            }
                            .buttonStyle(.action(.record, wide: true))
                        } else {
                            Text("Not connected").foregroundStyle(Theme.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                Card {
                    Step(number: 1, title: "Turn on Wi-Fi on the camera", hint: "Hold the Up button.")
                    if model.cameraWiFi == nil {
                        Step(number: 2, title: "Join the camera's Wi-Fi on the iPhone")
                        Step(number: 3, title: "Tap Connect")
                    } else {
                        Step(number: 2, title: "Tap Connect", hint: "The iPhone joins the camera's Wi-Fi by itself.")
                    }
                }
                Button {
                    model.log.add(.user, "tap Camera's Wi-Fi")
                    path.append(.wifi)
                } label: {
                    HStack(spacing: 12) {
                        IconTile(systemImage: "wifi.router")
                        Text("Camera's Wi-Fi")
                        Spacer(minLength: 8)
                        Group {
                            if let name = model.cameraWiFi?.name {
                                Text(verbatim: name).lineLimit(1)
                            } else {
                                Text("Not set")
                            }
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        }
                        .foregroundStyle(Theme.secondary)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 54)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Corner.row, style: .continuous))
                }
                .buttonStyle(.press)
                Button {
                    model.log.add(.user, "tap Connect")
                    Task { await model.connect() }
                } label: {
                    Label("Connect", systemImage: "wifi")
                }
                .buttonStyle(.action(model.recordingNotRestored ? .secondary : .primary, wide: true))
                if !model.recordingNotRestored {
                    QuietLine("The camera does not record while you browse.", systemImage: "info.circle")
                }
            }
            .padding(16)
        }
        .logged(as: "Camera, not connected")
    }
}

private struct SearchingView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 14) {
            WaitingView(text: "Looking for the camera…")
            if model.wifiJoinFailed {
                QuietLine("The iPhone did not join the camera's Wi-Fi. Join it in Settings.", systemImage: "wifi.exclamationmark")
            } else if model.cameraWiFi != nil {
                QuietLine("The iPhone is joining the camera's Wi-Fi.", systemImage: "wifi")
            } else {
                QuietLine("Join the camera's Wi-Fi on the iPhone. The app carries on by itself.", systemImage: "wifi")
            }
            if model.searchIsLong {
                QuietLine("Still nothing? Allow DashCam in Settings, Privacy & Security, Local Network.", systemImage: "lock.shield")
            }
            Button("Cancel") {
                model.log.add(.user, "tap Cancel")
                model.cancelConnect()
            }
            .buttonStyle(.action(.secondary, wide: true))
            .padding(.top, 8)
        }
        .padding(16)
        .logged(as: "Camera, looking for the camera")
    }
}

private struct Step: View {
    let number: Int
    let title: LocalizedStringKey
    var hint: LocalizedStringKey?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: String(number))
                .font(.subheadline.bold())
                .monospacedDigit()
                .frame(width: 30, height: 30)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let hint {
                    Text(hint).font(.footnote).foregroundStyle(Theme.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The camera with radio waves, or with a warning sign when it may stand idle.
private struct CameraDrawing: View {
    let warns: Bool

    var body: some View {
        HStack(spacing: 14) {
            if !warns {
                Image(systemName: "wave.3.left").font(.title).foregroundStyle(Theme.secondary)
            }
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.raised)
                .frame(width: 104, height: 72)
                .overlay {
                    Circle().fill(Theme.background).frame(width: 46, height: 46)
                    Circle().fill(Theme.parkingFill.opacity(0.5)).frame(width: 26, height: 26)
                }
                .overlay(alignment: .topTrailing) {
                    if warns {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title)
                            .foregroundStyle(Theme.alert)
                            .offset(x: 16, y: -14)
                    }
                }
            if !warns {
                Image(systemName: "wave.3.right").font(.title).foregroundStyle(Theme.secondary)
            }
        }
        .frame(height: 96)
        .accessibilityHidden(true)
    }
}

private struct CameraFilesView: View {
    @Environment(AppModel.self) private var model
    @Binding var path: [CameraScreen.Route]
    @State private var filter = ClipFilter.all
    @State private var fileToDelete: CameraFile?

    var body: some View {
        let files = model.cameraFiles.filter(filter.matches)
        List {
            Group {
                NotRecordingBanner()
                FilterChips(files: model.cameraFiles, selection: $filter)
                if files.isEmpty {
                    StateView(systemImage: "sdcard", text: Text("No recordings on the card")) {
                        EmptyView()
                    }
                }
                ForEach(RecordingDays.group(files, calendar: .current, date: \.startedAt)) { day in
                    DayHeader(day: day.day, bytes: day.items.reduce(0) { $0 + $1.size })
                    ForEach(day.items) { file in
                        CameraFileRow(file: file) {
                            model.log.add(.user, "tap the recording \(file.name)")
                            path.append(.clip(file))
                        }
                        .swipeActions(edge: .trailing) {
                            if !file.isReadOnly, !model.isDownloading {
                                Button {
                                    model.log.add(.user, "swipe Delete on \(file.name), the app asks first")
                                    fileToDelete = file
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                .tint(.red)
                            }
                        }
                        .swipeActions(edge: .leading) {
                            if !model.isStored(file), model.transfers[file.id] == nil {
                                Button {
                                    model.log.add(.user, "swipe Download on \(file.name)")
                                    model.download(file)
                                } label: {
                                    Label("Download", systemImage: "arrow.down.to.line")
                                }
                                .tint(Theme.switchOn)
                            }
                        }
                    }
                }
                if filter == .protected, !files.isEmpty {
                    QuietLine("The camera does not overwrite these. Formatting the card deletes them.", systemImage: "lock")
                        .padding(.top, 8)
                }
            }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable {
            model.log.add(.user, "pull the list to refresh it")
            await model.refresh()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    model.log.add(.user, "tap Camera settings")
                    path.append(.settings)
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .disabled(!model.canOpenSettings)
                .accessibilityLabel("Camera settings")
            }
        }
        .onChange(of: model.cameraFiles) { _, files in
            if !files.contains(where: filter.matches) {
                filter = .all
            }
        }
        .onChange(of: filter) { _, filter in
            model.log.add(.user, "filter \(filter)")
        }
        .onChange(of: fileToDelete) { _, file in
            if file == nil {
                model.log.add(.user, "the question about deleting closed")
            }
        }
        .logged(as: "Camera, recordings")
        .confirmationDialog(
            "Delete this recording from the camera?",
            isPresented: Binding(get: { fileToDelete != nil }, set: { if !$0 { fileToDelete = nil } }),
            titleVisibility: .visible,
            presenting: fileToDelete
        ) { file in
            Button("Delete from the camera", role: .destructive) {
                model.log.add(.user, "tap Delete from the camera for \(file.name)")
                Task { await model.delete(file) }
            }
        } message: { file in
            Text(verbatim: file.name)
        }
    }
}

private struct NotRecordingBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "pause.fill")
                .font(.subheadline.bold())
                .foregroundStyle(Theme.onAccent)
                .frame(width: 30, height: 30)
                .background(Theme.alertFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            Text("The camera is not recording").font(.subheadline.weight(.semibold))
            Spacer(minLength: 8)
            Button("Done") {
                model.log.add(.user, "tap Done")
                Task { await model.disconnect() }
            }
            .buttonStyle(.action(.primary))
        }
        .padding(10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Corner.row, style: .continuous))
    }
}

/// The filters that have clips behind them; none at all when the card holds one kind only.
private struct FilterChips: View {
    let files: [CameraFile]
    @Binding var selection: ClipFilter

    var body: some View {
        let shown = ClipFilter.allCases
            .map { filter in (filter: filter, count: files.filter(filter.matches).count) }
            .filter { $0.filter == .all || $0.count > 0 }
        if shown.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(shown, id: \.filter) { entry in
                        FilterChip(title: Self.title(entry.filter), count: entry.count, isSelected: entry.filter == selection) {
                            selection = entry.filter
                        }
                    }
                }
            }
        }
    }

    private static func title(_ filter: ClipFilter) -> LocalizedStringKey {
        switch filter {
        case .all: "All"
        case .protected: "Protected"
        case .parking: "Parking"
        case .photos: "Photos"
        }
    }
}

private struct CameraFileRow: View {
    @Environment(AppModel.self) private var model
    let file: CameraFile
    let open: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 12) {
                    ClipThumbnail(image: model.thumbnails[file.id], isPhoto: file.kind == .photo, badge: file.badge)
                        .frame(width: 112)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: ClipText.time(file.startedAt) ?? file.name)
                            .font(.title3.bold())
                            .monospacedDigit()
                            .foregroundStyle(Theme.text)
                        if model.transfers[file.id] == .failed {
                            Text("The download failed").font(.footnote).foregroundStyle(Theme.alert)
                        } else {
                            Text(verbatim: details).font(.footnote).monospacedDigit().foregroundStyle(Theme.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.press)
            status
                .frame(width: 44, height: 44)
        }
    }

    private var details: String {
        [file.duration.map(ClipText.length), ClipText.size(file.size)].compactMap { $0 }.joined(separator: "   ")
    }

    @ViewBuilder private var status: some View {
        let transfer = model.transfers[file.id]
        if model.isStored(file) {
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundStyle(Theme.accent)
                .accessibilityLabel("Downloaded")
        } else if case .running(let fraction)? = transfer {
            Circle()
                .stroke(Theme.raised, lineWidth: 4)
                .overlay {
                    Circle()
                        .trim(from: 0, to: fraction)
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 28, height: 28)
                .accessibilityElement()
                .accessibilityLabel("Downloading")
                .accessibilityValue(Text(verbatim: fraction.formatted(.percent.precision(.fractionLength(0)))))
        } else if transfer == .waiting {
            Image(systemName: "clock")
                .font(.title3)
                .foregroundStyle(Theme.secondary)
                .accessibilityLabel("Waiting to download")
        } else {
            let label: LocalizedStringKey = transfer == .failed ? "Download again" : "Download"
            Button {
                model.log.add(.user, "tap \(transfer == .failed ? "Download again" : "Download") on \(file.name)")
                model.download(file)
            } label: {
                Image(systemName: transfer == .failed ? "arrow.clockwise" : "arrow.down.to.line")
                    .font(.headline)
                    .foregroundStyle(transfer == .failed ? Theme.alert : Theme.accent)
                    .frame(width: 44, height: 44)
                    .background(Theme.raised, in: RoundedRectangle(cornerRadius: Corner.button, style: .continuous))
            }
            .buttonStyle(.press)
            .accessibilityLabel(label)
        }
    }
}
