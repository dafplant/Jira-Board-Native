import SwiftUI
import AppKit

/// The jira-board web app's palette (`../jira-board/public/styles.css`).
/// Every colour has a light and a dark value and follows the system appearance.
enum Theme {
    static let background = Color(light: 0xF1F5FA, dark: 0x0F1722)
    static let panel = Color(light: 0xE3EBF6, dark: 0x192537)
    static let card = Color(light: 0xFFFFFF, dark: 0x233246)
    static let text = Color(light: 0x182A41, dark: 0xEDF3FB)
    static let muted = Color(light: 0x506782, dark: 0xBAC8DA)
    static let border = Color(light: 0xCBD7E5, dark: 0x3D5068)
    static let controlBorder = Color(light: 0x7B91AD, dark: 0x647D9C)
    static let accent = Color(light: 0x145BB8, dark: 0x8EC4FF)
    static let onAccent = Color(light: 0xFFFFFF, dark: 0x102238)
    static let avatar = Color(light: 0x506782, dark: 0x8CA0BA)
    static let onAvatar = Color(light: 0xFFFFFF, dark: 0x0F1722)
    static let star = Color(light: 0xE2B203, dark: 0xE2B203)
    static let danger = Color(light: 0xC9372C, dark: 0xC9372C)

    /// Column accents, by position (the web app's `--stage-1` … `--stage-5`). Past five they repeat.
    private static let stages = [
        Color(light: 0x395F91, dark: 0x9CBDF0),
        Color(light: 0x644BAA, dark: 0xB8A5FF),
        Color(light: 0x006C87, dark: 0x65CDE2),
        Color(light: 0x28724D, dark: 0x75D0A0),
        Color(light: 0x94570C, dark: 0xF2BE72),
    ]

    static func stage(_ index: Int) -> Color { stages[index % stages.count] }
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
