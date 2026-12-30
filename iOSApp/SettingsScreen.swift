import DashCamCore
import SwiftUI

/// The camera's own menu. The camera lists its items itself; the ones known here get a readable name and a
/// symbol, the others show the camera's name.
struct SettingsScreen: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                switch model.settingsState {
                case .closed, .opening, .closing:
                    WaitingView(text: "Reading the camera's settings…")
                case .failed(let text):
                    StateView(systemImage: "exclamationmark.triangle", text: Text(verbatim: text)) {
                        Button("Try again") {
                            model.log.add(.user, "tap Try again")
                            Task { await model.openSettings() }
                        }
                        .buttonStyle(.action(.primary))
                    }
                case .open:
                    ForEach(SettingGroup.allCases, id: \.self) { group in
                        SettingSection(group: group)
                    }
                }
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle("Settings")
        .logged(as: "Settings")
        .onAppear {
            Task { await model.openSettings() }
        }
        .onDisappear {
            Task { await model.closeSettings() }
        }
    }
}

private enum SettingGroup: CaseIterable {
    case video
    case protection
    case camera

    var title: LocalizedStringKey {
        switch self {
        case .video: "Video"
        case .protection: "Protection"
        case .camera: "Camera"
        }
    }
}

private struct SettingLook {
    let title: Text
    let symbol: String
    let group: SettingGroup

    init(_ title: Text, _ symbol: String, _ group: SettingGroup) {
        self.title = title
        self.symbol = symbol
        self.group = group
    }

    static func of(_ name: String) -> SettingLook {
        switch name {
        case CameraSetting.movieSizeName: SettingLook(Text("Resolution"), "film", .video)
        case "MOVIE_CYCLIC_REC": SettingLook(Text("Loop length"), "repeat", .video)
        case "MOVIE_WDR": SettingLook(Text(verbatim: "WDR"), "circle.lefthalf.filled", .video)
        case "MOVIE_HDR": SettingLook(Text(verbatim: "HDR"), "circle.lefthalf.filled", .video)
        case "EV": SettingLook(Text("Exposure"), "sun.max", .video)
        case "MOVIE_AUDIO": SettingLook(Text("Sound"), "mic", .video)
        case "MOVIE_DATEIMPRINT": SettingLook(Text("Date in the video"), "calendar", .video)
        case "GSENSOR": SettingLook(Text("G-sensor"), "bolt", .protection)
        case "MOVIE_MOTION_DET": SettingLook(Text("Motion detection"), "figure.walk", .protection)
        case "AUTO_POWER_OFF": SettingLook(Text("Auto power off"), "power", .camera)
        case "LANGUAGE": SettingLook(Text("Camera language"), "globe", .camera)
        case "PHOTO_SIZE": SettingLook(Text("Photo size"), "photo", .camera)
        case "TV_MODE": SettingLook(Text("TV format"), "tv", .camera)
        default: SettingLook(Text(verbatim: name.replacingOccurrences(of: "_", with: " ").capitalized), "gearshape", .camera)
        }
    }

    static func label(_ option: CameraSetting.Option) -> Text {
        if let size = option.frameSize, let rate = option.frameRate {
            // Some cameras give both sides (`3840*2160`), some the height alone (`2160`).
            let picture = Int(size).map { ClipText.picture(height: $0) } ?? size.replacingOccurrences(of: "*", with: " × ")
            return Text(verbatim: "\(picture), \(rate) fps")
        }
        let name = option.name.uppercased()
        switch name {
        case "ON": return Text("On")
        case "OFF": return Text("Off")
        case "LOW": return Text("Low")
        case "MED", "MIDDLE", "MEDIUM": return Text("Medium")
        case "HIGH": return Text("High")
        default: break
        }
        if name.hasSuffix("MIN"), let minutes = Int(name.dropLast(3)) {
            return Text(verbatim: ClipText.length(TimeInterval(minutes * 60)))
        }
        return Text(verbatim: option.name)
    }
}

private struct SettingSection: View {
    @Environment(AppModel.self) private var model
    let group: SettingGroup

    var body: some View {
        let items = model.settings.filter { SettingLook.of($0.name).group == group }
        if !items.isEmpty || group == .camera {
            VStack(alignment: .leading, spacing: 8) {
                Text(group.title).font(.title3.bold()).accessibilityAddTraits(.isHeader).padding(.horizontal, 4)
                VStack(spacing: 0) {
                    ForEach(items) { setting in
                        SettingRow(setting: setting, isFirst: setting.id == items.first?.id)
                    }
                    if group == .camera {
                        ClockRow(isFirst: items.isEmpty)
                        if let freeSpace = model.freeSpace {
                            InfoRow(title: "Free space", symbol: "sdcard", value: ClipText.size(freeSpace))
                        }
                        if let firmware = model.firmware {
                            InfoRow(title: "Firmware", symbol: "cpu", value: firmware)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Corner.card, style: .continuous))
            }
        }
    }
}

/// One line of the list: a symbol, a name and what belongs at the trailing edge.
private struct RowFrame<Content: View>: View {
    let symbol: String
    let isFirst: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            if !isFirst {
                Divider().overlay(Theme.divider).padding(.leading, 42)
            }
            HStack(spacing: 12) {
                IconTile(systemImage: symbol)
                content
            }
            .frame(minHeight: 54)
        }
    }
}

private struct SettingRow: View {
    @Environment(AppModel.self) private var model
    let setting: CameraSetting
    let isFirst: Bool

    var body: some View {
        let look = SettingLook.of(setting.name)
        RowFrame(symbol: look.symbol, isFirst: isFirst) {
            if let indexes = setting.switchIndexes {
                Toggle(isOn: Binding(
                    get: { setting.selected == indexes.on },
                    set: { isOn in
                        model.log.add(.user, "switch \(setting.name) \(isOn ? "on" : "off")")
                        Task { await model.change(setting, to: isOn ? indexes.on : indexes.off) }
                    }
                )) {
                    look.title
                }
            } else {
                look.title
                Spacer(minLength: 8)
                if model.settingInFlight == setting.id {
                    ProgressView()
                }
                Picker(selection: Binding(
                    get: { setting.selected ?? -1 },
                    set: { index in
                        model.log.add(.user, "pick choice \(index) of \(setting.name)")
                        Task { await model.change(setting, to: index) }
                    }
                )) {
                    ForEach(setting.options, id: \.index) { option in
                        SettingLook.label(option).tag(option.index)
                    }
                } label: {
                    look.title
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
        }
        .disabled(model.settingInFlight != nil)
    }
}

private struct ClockRow: View {
    @Environment(AppModel.self) private var model
    let isFirst: Bool

    var body: some View {
        RowFrame(symbol: "clock", isFirst: isFirst) {
            Text("Camera clock")
            Spacer(minLength: 8)
            if model.clockWasSet {
                Label("Set", systemImage: "checkmark").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            } else {
                Button("Set from iPhone") {
                    model.log.add(.user, "tap Set from iPhone")
                    Task { await model.setCameraClock() }
                }
                .buttonStyle(.action(.secondary))
            }
        }
    }
}

private struct InfoRow: View {
    let title: LocalizedStringKey
    let symbol: String
    let value: String

    var body: some View {
        RowFrame(symbol: symbol, isFirst: false) {
            Text(title)
            Spacer(minLength: 8)
            Text(verbatim: value).monospacedDigit().foregroundStyle(Theme.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
