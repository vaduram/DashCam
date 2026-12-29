import SwiftUI
import UIKit

/// The app's colours in both appearances; the iPhone follows the system one. Each colour has one meaning:
/// mint is what can be tapped or is selected, red asks for attention, blue marks parking clips.
enum Theme {
    static let background = adaptive(dark: 0x0A0F0F, light: 0xF2F7F5)
    static let surface = adaptive(dark: 0x121A1A, light: 0xFFFFFF)
    static let raised = adaptive(dark: 0x1B2626, light: 0xE4ECE9)
    static let divider = adaptive(dark: 0x263434, light: 0xD3DDD9)
    static let text = adaptive(dark: 0xEFF5F3, light: 0x0D1513)
    static let secondary = adaptive(dark: 0x98AAA6, light: 0x52635F)
    /// Text, icons and tint. Mint is too light for text on a light background, so light mode uses a deep one.
    static let accent = adaptive(dark: 0x45E3B0, light: 0x0A6B4F)
    /// Filled buttons and selected chips, which carry `onAccent` text: the same mint in both appearances.
    static let accentFill = Color(hex: 0x45E3B0)
    /// Text on every filled colour of this palette.
    static let onAccent = Color(hex: 0x05130E)
    /// The track of a switched-on toggle: the light mint would swallow the white knob.
    static let switchOn = adaptive(dark: 0x1C9B74, light: 0x12805E)
    /// The camera is not recording, something failed, or the action deletes.
    static let alert = adaptive(dark: 0xFF6B5B, light: 0xC02A18)
    static let alertFill = Color(hex: 0xFF6B5B)
    static let parkingFill = Color(hex: 0x4C9BFF)
    /// The badge of a clip the camera protects. It lies on a picture, so it does not follow the appearance.
    static let lockedFill = Color(hex: 0xEFF5F3)

    private static func adaptive(dark: UInt32, light: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}

/// Every switch of the app, set once at the root.
struct SwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration).toggleStyle(.switch).tint(Theme.switchOn)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
