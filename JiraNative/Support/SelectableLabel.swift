import AppKit
import SwiftUI

/// A one-line label the user can select and copy. SwiftUI's `.textSelection` doesn't
/// take inside the issue header, so this uses a non-editable `NSTextField`.
struct SelectableLabel: NSViewRepresentable {
    let text: String
    var font: NSFont = .systemFont(ofSize: NSFont.systemFontSize)

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.isSelectable = true
        field.allowsEditingTextAttributes = false
        field.lineBreakMode = .byClipping
        field.setContentCompressionResistancePriority(.required, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if field.stringValue != text { field.stringValue = text }
        field.font = font
    }
}
