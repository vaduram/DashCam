import DashCamCore
import SwiftUI
import UIKit

/// The four corner radii of the app: the bigger the surface, the rounder.
enum Corner {
    static let card: CGFloat = 22
    static let row: CGFloat = 18
    static let button: CGFloat = 14
    static let chip: CGFloat = 12
}

struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Corner.card, style: .continuous))
    }
}

// MARK: Buttons

/// Rows and chips answer the finger: they dip a little and dim. Without the movement under Reduce Motion.
struct PressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PressLabel(configuration: configuration)
    }

    private struct PressLabel: View {
        let configuration: Configuration
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                // A custom style takes taps only where the label draws; the gaps inside a row would do nothing.
                .contentShape(Rectangle())
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
                .opacity(!isEnabled ? 0.5 : configuration.isPressed ? 0.75 : 1)
                .animation(configuration.isPressed ? .easeOut(duration: 0.08) : .spring(duration: 0.3, bounce: 0.35),
                           value: configuration.isPressed)
        }
    }
}

extension ButtonStyle where Self == PressButtonStyle {
    static var press: PressButtonStyle { PressButtonStyle() }
}

/// The filled button of a screen's actions: the accent for the screen's main one, grey for the others. The label
/// decides the width unless `wide`.
struct ActionButtonStyle: ButtonStyle {
    enum Tone {
        case primary
        case secondary
        /// Starting the recording.
        case record
        /// Deleting: never the filled colour, which belongs to the main action.
        case destructive

        var fill: Color {
            switch self {
            case .primary: Theme.accentFill
            case .record: Theme.alertFill
            case .secondary, .destructive: Theme.raised
            }
        }

        var text: Color {
            switch self {
            case .primary, .record: Theme.onAccent
            case .secondary: Theme.accent
            case .destructive: Theme.alert
            }
        }
    }

    let tone: Tone
    /// The screen's button across its whole width.
    var wide = false

    func makeBody(configuration: Configuration) -> some View {
        ActionLabel(configuration: configuration, tone: tone, wide: wide)
    }

    private struct ActionLabel: View {
        let configuration: Configuration
        let tone: Tone
        let wide: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(wide ? .headline : .subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(tone.text)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: wide ? .infinity : nil, minHeight: wide ? 52 : 44)
                .background(tone.fill, in: RoundedRectangle(cornerRadius: Corner.button, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: Corner.button, style: .continuous))
                .brightness(configuration.isPressed ? -0.1 : 0)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
                .opacity(isEnabled ? 1 : 0.5)
                .animation(configuration.isPressed ? .easeOut(duration: 0.08) : .spring(duration: 0.35, bounce: 0.45),
                           value: configuration.isPressed)
                .sensoryFeedback(.impact(weight: .light), trigger: configuration.isPressed) { _, pressed in pressed }
        }
    }
}

extension ButtonStyle where Self == ActionButtonStyle {
    static func action(_ tone: ActionButtonStyle.Tone, wide: Bool = false) -> ActionButtonStyle {
        ActionButtonStyle(tone: tone, wide: wide)
    }
}

// MARK: Pieces

/// A filter with the number of clips behind it. The selected one is filled and carries a check mark, so colour
/// is not the only sign.
struct FilterChip: View {
    let title: LocalizedStringKey
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isSelected {
                    Image(systemName: "checkmark").font(.footnote.bold())
                }
                Text(title).font(.subheadline.weight(.semibold))
                Text(verbatim: String(count)).font(.subheadline).monospacedDigit().opacity(0.7)
            }
            .foregroundStyle(isSelected ? Theme.onAccent : Theme.text)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(isSelected ? Theme.accentFill : Theme.surface, in: RoundedRectangle(cornerRadius: Corner.chip, style: .continuous))
        }
        .buttonStyle(.press)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A big number with a small unit.
struct StatTile: View {
    let label: LocalizedStringKey
    /// A number with its unit as a formatter wrote it: `296 MB`.
    let value: String

    var body: some View {
        let parts = Self.split(value)
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.footnote).foregroundStyle(Theme.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: parts.number).font(.title2.bold()).monospacedDigit()
                if let unit = parts.unit {
                    Text(verbatim: unit).font(.footnote.weight(.semibold)).foregroundStyle(Theme.secondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Corner.row, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private static func split(_ text: String) -> (number: String, unit: String?) {
        guard let gap = text.lastIndex(where: \.isWhitespace) else { return (text, nil) }
        return (String(text[..<gap]), String(text[text.index(after: gap)...]))
    }
}

struct ClipBadge: View {
    enum Kind {
        case protected
        case parking
        case photo
    }

    let kind: Kind

    var body: some View {
        HStack(spacing: 3) {
            if kind == .protected {
                Image(systemName: "lock.fill")
            }
            Text(title)
        }
        .font(.caption2.bold())
        .foregroundStyle(kind == .photo ? Color.white : Theme.onAccent)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(fill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private var title: LocalizedStringKey {
        switch kind {
        case .protected: "Locked"
        case .parking: "Parking"
        case .photo: "Photo"
        }
    }

    private var fill: Color {
        switch kind {
        case .protected: Theme.lockedFill
        case .parking: Theme.parkingFill
        case .photo: Color.black.opacity(0.7)
        }
    }
}

extension CameraFile {
    var badge: ClipBadge.Kind? {
        if kind == .photo { return .photo }
        if isParking { return .parking }
        return isProtected ? .protected : nil
    }
}

/// A 16:9 picture of a clip, or a placeholder until there is one.
struct ClipThumbnail: View {
    let image: UIImage?
    let isPhoto: Bool
    var badge: ClipBadge.Kind?
    /// The clip's length, written in the corner.
    var length: String?
    var cornerRadius = Corner.chip

    var body: some View {
        Color.clear
            .aspectRatio(16 / 9, contentMode: .fit)
            .background {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Theme.raised.overlay {
                        Image(systemName: isPhoto ? "photo" : "video.fill").font(.title3).foregroundStyle(Theme.secondary)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(alignment: .topLeading) {
                if let badge {
                    ClipBadge(kind: badge).padding(6)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let length {
                    Text(verbatim: length)
                        .font(.caption2.bold())
                        .monospacedDigit()
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .padding(6)
                }
            }
    }
}

/// A day's name, its date and how much its clips take.
struct DayHeader: View {
    let day: Date?
    let bytes: Int64

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: Self.name(day)).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            if let day {
                Text(verbatim: day.formatted(.dateTime.day().month())).font(.subheadline).foregroundStyle(Theme.secondary)
            }
            Spacer()
            Text(verbatim: ClipText.size(bytes)).font(.subheadline).monospacedDigit().foregroundStyle(Theme.secondary)
        }
        .padding(.top, 8)
    }

    private static func name(_ day: Date?) -> String {
        guard let day else { return String(localized: "Unknown date") }
        if Calendar.current.isDateInToday(day) { return String(localized: "Today") }
        if Calendar.current.isDateInYesterday(day) { return String(localized: "Yesterday") }
        return day.formatted(.dateTime.weekday(.wide)).localizedCapitalized
    }
}

/// One quiet line of explanation under a screen's content.
struct QuietLine: View {
    let text: LocalizedStringKey
    let systemImage: String

    init(_ text: LocalizedStringKey, systemImage: String) {
        self.text = text
        self.systemImage = systemImage
    }

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: systemImage)
        }
        .font(.footnote)
        .foregroundStyle(Theme.secondary)
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// Nothing here yet, not possible, failed: a picture, one line and at most one button.
struct StateView<Action: View>: View {
    let systemImage: String
    let text: Text
    @ViewBuilder let action: Action

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 40))
                .foregroundStyle(Theme.secondary)
                .frame(width: 96, height: 96)
                .background(Theme.surface, in: Circle())
                .accessibilityHidden(true)
            text.font(.headline).multilineTextAlignment(.center)
            action
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }
}

struct WaitingView: View {
    let text: LocalizedStringKey

    var body: some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text(text).font(.headline).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }
}

/// Writes into the log when a screen comes on and when it goes.
private struct ScreenNote: ViewModifier {
    @Environment(AppModel.self) private var model
    let name: String

    func body(content: Content) -> some View {
        content
            .onAppear { model.log.add(.user, "screen \(name) shows") }
            .onDisappear { model.log.add(.user, "screen \(name) is gone") }
    }
}

extension View {
    func logged(as screen: String) -> some View {
        modifier(ScreenNote(name: screen))
    }
}

/// A symbol on a small tile, leading a row.
struct IconTile: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .frame(width: 30, height: 30)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
    }
}

enum ClipText {
    static func length(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded()).formatted(.units(allowed: [seconds < 60 ? .seconds : .minutes], width: .abbreviated))
    }

    static func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }

    static func time(_ date: Date?) -> String? {
        date?.formatted(date: .omitted, time: .shortened)
    }

    /// `4K`, `1080p`: the usual name of a picture that many lines high.
    static func picture(height: Int) -> String {
        height >= 2160 ? "4K" : "\(height)p"
    }
}
