import SwiftUI
import AppKit

/// "Workflow spectrum" palette. Every colour has a light and a dark value and follows the system appearance.
enum Theme {
    static let boardBackground = Color(light: 0xECEEF6, dark: 0x14151F)
    static let cardBackground = Color(light: 0xFFFFFF, dark: 0x1F2130)
    static let cardStroke = Color(light: 0x1B1D2E, lightAlpha: 0.08, dark: 0xFFFFFF, darkAlpha: 0.07)
    static let pill = Color(light: 0xEEF0F6, dark: 0x2A2C3D)
    static let pillText = Color(light: 0x3A3D55, dark: 0xC5C8DA)

    /// A board column's colour, by its place in the workflow.
    struct Stage {
        /// Dots, count pills, the sprint bar.
        let hue: Color
        /// The column's background.
        let wash: Color
        /// Header text.
        let ink: Color
        /// Text on top of `hue`.
        let onHue: Color
    }

    private static func stage(_ hue: (UInt32, UInt32), _ wash: (UInt32, UInt32), _ ink: (UInt32, UInt32)) -> Stage {
        Stage(hue: Color(light: hue.0, dark: hue.1), wash: Color(light: wash.0, dark: wash.1),
              ink: Color(light: ink.0, dark: ink.1), onHue: Color(light: 0xFFFFFF, dark: 0x14151F))
    }

    private static let start = stage((0x5B6CF0, 0x7C89FF), (0xE1E4FB, 0x1E2140), (0x3B46B8, 0x9AA4FF))
    private static let end = stage((0x1C9C7A, 0x33B892), (0xDAF1EA, 0x142A26), (0x0F6B52, 0x33B892))
    private static let middle = [
        stage((0xF29D35, 0xF5AE52), (0xFBEBD6, 0x2A2218), (0x8A4E00, 0xF5AE52)), // amber
        stage((0xD6457E, 0xE9659A), (0xF8E0EA, 0x2B1A26), (0x992354, 0xE9659A)), // raspberry
        stage((0x2F8FD0, 0x5DB8EA), (0xDDEEF9, 0x15242F), (0x17608F, 0x5DB8EA)), // sky
        stage((0x8B55D9, 0xA98AF0), (0xECE3FA, 0x221B30), (0x5E2FA3, 0xB79CF5)), // violet
    ]

    /// First column indigo, last column jade, the ones between cycle warm hues.
    static func stage(at index: Int, of count: Int) -> Stage {
        if index == 0 { return start }
        if index == count - 1 { return end }
        return middle[(index - 1) % middle.count]
    }

    /// Issue key chip: tinted by issue type.
    static func typeChip(_ type: String) -> (background: Color, text: Color) {
        switch type.lowercased() {
        case "bug": (Color(light: 0xFDE7E5, dark: 0x3A1E22), Color(light: 0xB42A1F, dark: 0xFF8A80))
        case "story": (Color(light: 0xE6F5DF, dark: 0x1E3320), Color(light: 0x2F7A16, dark: 0x8FD46F))
        case "task": (Color(light: 0xE2F1FC, dark: 0x172C3D), Color(light: 0x1D6AA0, dark: 0x7CC4F5))
        case "spike": (Color(light: 0xFEF0D9, dark: 0x3A2C14), Color(light: 0x9A5B00, dark: 0xF5B95C))
        case "epic": (Color(light: 0xF0E6FC, dark: 0x2C1E3D), Color(light: 0x6B2FB5, dark: 0xC39BF5))
        default: (pill, pillText)
        }
    }

    static let priorities: [String: (symbol: String, color: Color)] = [
        "highest": ("⇈", Color(light: 0xB8281D, dark: 0xFF6A5E)),
        "high": ("↑", Color(light: 0xD1372C, dark: 0xFF7A6E)),
        "medium": ("=", Color(light: 0xC46A1E, dark: 0xF0A050)),
        "low": ("↓", Color(light: 0x2A8735, dark: 0x6CCB78)),
        "lowest": ("⇊", Color(light: 0x3E8F45, dark: 0x82D58C)),
    ]
}

extension Font {
    /// Column headers: small, wide, heavy caps.
    static let columnHeader = Font.system(size: 11, weight: .heavy).width(.expanded)
}

extension Color {
    init(light: UInt32, lightAlpha: Double = 1, dark: UInt32, darkAlpha: Double = 1) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light, alpha: isDark ? darkAlpha : lightAlpha)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}
