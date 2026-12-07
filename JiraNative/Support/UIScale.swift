import SwiftUI
import AppKit
import Observation

/// App-wide text and UI size, set in Settings or with ⌘+ / ⌘− / ⌘0. Persisted in UserDefaults.
/// Views read `factor` (directly or through `Font.ui`) while building their body, so
/// Observation redraws them when it changes.
@Observable
final class UIScale {
    static let shared = UIScale()
    static let steps: [Double] = [0.9, 1.0, 1.1, 1.2, 1.35, 1.5, 1.75]

    var factor: Double {
        didSet { UserDefaults.standard.set(factor, forKey: "uiScale") }
    }

    private init() {
        let saved = UserDefaults.standard.double(forKey: "uiScale")
        factor = saved > 0 ? saved : 1.1
    }

    var canGrow: Bool { factor < Self.steps.last! }
    var canShrink: Bool { factor > Self.steps.first! }

    func grow() { if let next = Self.steps.first(where: { $0 > factor + 0.001 }) { factor = next } }
    func shrink() { if let prev = Self.steps.last(where: { $0 < factor - 0.001 }) { factor = prev } }
    func reset() { factor = 1.0 }

    /// Scales a point size.
    static func pt(_ size: CGFloat) -> CGFloat { (size * shared.factor).rounded() }
}

extension Font {
    /// A text style at macOS's standard size, multiplied by the app's text size.
    static func ui(_ style: Font.TextStyle, weight: Font.Weight? = nil, design: Font.Design? = nil) -> Font {
        let (size, styleWeight) = Self.macSize(style)
        return .system(size: UIScale.pt(size), weight: weight ?? styleWeight, design: design ?? .default)
    }

    /// macOS's default point sizes for each text style.
    private static func macSize(_ style: Font.TextStyle) -> (CGFloat, Font.Weight) {
        switch style {
        case .largeTitle: (26, .regular)
        case .title: (22, .regular)
        case .title2: (17, .regular)
        case .title3: (15, .regular)
        case .headline: (13, .bold)
        case .subheadline: (11, .regular)
        case .callout: (12, .regular)
        case .footnote: (10, .regular)
        case .caption: (10, .regular)
        case .caption2: (10, .regular)
        default: (13, .regular) // body
        }
    }
}

extension NSFont {
    /// The body font at the app's text size.
    static var uiBody: NSFont { .systemFont(ofSize: UIScale.pt(NSFont.systemFontSize)) }
}

/// Applies the app's text size to a window's content: the default font and, from 120%, larger controls.
struct UIScaled: ViewModifier {
    func body(content: Content) -> some View {
        let factor = UIScale.shared.factor
        content
            .font(.ui(.body))
            .controlSize(factor >= 1.2 ? .large : .regular)
    }
}

extension View {
    func uiScaled() -> some View { modifier(UIScaled()) }
}

/// View menu items: Bigger, Smaller, Actual Size.
struct TextSizeCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Divider()
            Button("Bigger Text") { UIScale.shared.grow() }
                .keyboardShortcut("=")
            Button("Smaller Text") { UIScale.shared.shrink() }
                .keyboardShortcut("-")
            Button("Actual Size Text") { UIScale.shared.reset() }
                .keyboardShortcut("0")
        }
    }
}
