import SwiftUI

// Renders Atlassian Document Format (Jira rich text) as native SwiftUI.
// Block nodes become views; runs of inline nodes become one AttributedString Text.

extension EnvironmentValues {
    /// The issue's attachments by filename. ADF media nodes carry a Media Services id, not the
    /// attachment id, but their `alt` is the filename, so match on that.
    @Entry var adfAttachments: [String: Attachment] = [:]
}

struct ADFView: View {
    let doc: JSONValue
    var attachments: [Attachment] = []

    var body: some View {
        ADFBlocks(nodes: doc.nodeType == "doc" ? doc.content : [doc])
            .environment(\.adfAttachments, Dictionary(attachments.map { ($0.filename, $0) }, uniquingKeysWith: { a, _ in a }))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A sequence of block nodes. Consecutive inline nodes are merged into one paragraph.
struct ADFBlocks: View {
    let nodes: [JSONValue]
    var spacing: CGFloat = 8

    private enum Item {
        case inline([JSONValue])
        case block(JSONValue)
    }

    private var items: [Item] {
        var out: [Item] = []
        for node in nodes {
            if ADFInline.isInline(node) {
                if case .inline(let run) = out.last { out[out.count - 1] = .inline(run + [node]) }
                else { out.append(.inline([node])) }
            } else {
                out.append(.block(node))
            }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                switch item {
                case .inline(let run): Text(ADFInline.text(run))
                case .block(let node): ADFBlock(node: node)
                }
            }
        }
    }
}

struct ADFBlock: View {
    let node: JSONValue

    var body: some View {
        let a = node.attrs
        switch node.nodeType {
        case "paragraph":
            if node.content.isEmpty { Color.clear.frame(height: 4) }
            else { Text(ADFInline.text(node.content)).fixedSize(horizontal: false, vertical: true) }
        case "heading":
            Text(ADFInline.text(node.content))
                .font(Self.headingFont(Int(a?["level"]?.number ?? 1)))
                .padding(.top, 4)
        case "bulletList":
            ADFList(node: node, ordered: false)
        case "orderedList":
            ADFList(node: node, ordered: true)
        case "taskList", "decisionList":
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(node.content.enumerated()), id: \.offset) { _, item in
                    let state = item.attrs?["state"]?.string
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: item.nodeType == "decisionItem" ? "arrow.triangle.branch"
                              : state == "DONE" ? "checkmark.square.fill" : "square")
                            .foregroundStyle(.secondary)
                        ADFBlocks(nodes: item.content, spacing: 4)
                    }
                }
            }
        case "codeBlock":
            ScrollView(.horizontal) {
                Text(node.content.compactMap { $0["text"]?.string }.joined())
                    .font(.ui(.callout, design: .monospaced))
                    .padding(10)
            }
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 4))
        case "blockquote":
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(Theme.border).frame(width: 3)
                ADFBlocks(nodes: node.content).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
        case "panel":
            let color = Self.panelColor(a?["panelType"]?.string)
            ADFBlocks(nodes: node.content)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                .overlay(alignment: .leading) {
                    UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 6).fill(color).frame(width: 3)
                }
        case "rule":
            Divider()
        case "table":
            ADFTable(node: node)
        case "mediaSingle", "mediaGroup":
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(node.content.enumerated()), id: \.offset) { _, media in
                    ADFMedia(attrs: media.attrs)
                }
            }
        case "media":
            ADFMedia(attrs: a)
        case "expand", "nestedExpand":
            DisclosureGroup(a?["title"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? "Details") {
                ADFBlocks(nodes: node.content).padding(.top, 4)
            }
        case "blockCard", "embedCard":
            if let url = ADFInline.safeURL(a?["url"]?.string) { Link(url.absoluteString, destination: url).pointerStyle(.link) }
        default:
            // Unknown block: show whatever it contains rather than dropping it.
            if !node.content.isEmpty { ADFBlocks(nodes: node.content) }
        }
    }

    static func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: .ui(.title2).weight(.semibold)
        case 2: .ui(.title3).weight(.semibold)
        default: .ui(.headline)
        }
    }

    static func panelColor(_ type: String?) -> Color {
        switch type {
        case "note": .purple
        case "success": .green
        case "warning": .orange
        case "error": .red
        default: .blue
        }
    }
}

struct ADFList: View {
    let node: JSONValue
    let ordered: Bool

    var body: some View {
        let start = Int(node.attrs?["order"]?.number ?? 1)
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(node.content.enumerated()), id: \.offset) { i, item in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(ordered ? "\(start + i)." : "•")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    ADFBlocks(nodes: item.content, spacing: 4)
                }
            }
        }
    }
}

struct ADFTable: View {
    let node: JSONValue

    var body: some View {
        let widths = columnWidths
        // A horizontal ScrollView proposes no width, so cells must get explicit widths:
        // otherwise text is measured on one line, then wrapped, and overflows its row.
        ScrollView(.horizontal) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(Array(node.content.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(Self.placed(row).enumerated()), id: \.offset) { _, p in
                            ADFBlocks(nodes: p.cell.content, spacing: 4)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(6)
                                .frame(width: widths[p.column..<min(p.column + p.span, widths.count)].reduce(0, +),
                                       alignment: .topLeading)
                                .frame(maxHeight: .infinity, alignment: .topLeading)
                                .background(p.cell.nodeType == "tableHeader" ? Theme.panel : .clear)
                                .border(Theme.border, width: 1)
                                .gridCellColumns(p.span)
                        }
                    }
                }
            }
            // Size rows to their content; otherwise the ScrollView's height is spread across
            // rows (padding some, cutting off the last) because cells stretch to fill.
            .fixedSize()
        }
    }

    private static func span(_ cell: JSONValue) -> Int { max(1, Int(cell.attrs?["colspan"]?.number ?? 1)) }

    /// Each cell with its starting column and colspan.
    private static func placed(_ row: JSONValue) -> [(cell: JSONValue, column: Int, span: Int)] {
        var column = 0
        return row.content.map { cell in
            defer { column += span(cell) }
            return (cell, column, span(cell))
        }
    }

    /// Per-column width: Jira's stored `colwidth` when present, else estimated from the text.
    private var columnWidths: [CGFloat] {
        var widths: [CGFloat] = []
        for row in node.content {
            for p in Self.placed(row) {
                while widths.count < p.column + p.span { widths.append(60) }
                let stored = p.cell.attrs?["colwidth"]?.array.compactMap(\.number) ?? []
                for i in 0..<p.span {
                    let w: CGFloat
                    if i < stored.count { w = CGFloat(stored[i]) }
                    else if p.span == 1 { w = Self.estimatedWidth(Self.plainText(p.cell)) }
                    else { continue }
                    widths[p.column + i] = max(widths[p.column + i], min(max(w, 60), 480))
                }
            }
        }
        return widths
    }

    private static func estimatedWidth(_ text: String) -> CGFloat {
        let longestWord = text.split(whereSeparator: \.isWhitespace).map(\.count).max() ?? 0
        let ideal = CGFloat(text.count) * 7 + 16
        return min(max(ideal, CGFloat(longestWord) * 8 + 16), 360)
    }

    private static func plainText(_ node: JSONValue) -> String {
        node["text"]?.string ?? node.content.map(plainText).joined(separator: " ")
    }
}

struct ADFMedia: View {
    let attrs: JSONValue?
    @Environment(\.adfAttachments) private var attachments

    var body: some View {
        let alt = attrs?["alt"]?.string ?? ""
        let width = attrs?["width"]?.number
        if attrs?["type"]?.string == "external", let url = ADFInline.safeURL(attrs?["url"]?.string) {
            AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { ProgressView() }
                .frame(maxWidth: min(width ?? 600, 600), alignment: .leading)
        } else if let attachment = attachments[alt] {
            AttachmentView(attachment: attachment, width: width)
        } else {
            Label("\(alt.isEmpty ? "Attachment" : alt) (open in Jira to view)", systemImage: "paperclip")
                .foregroundStyle(.secondary)
        }
    }
}

/// An attachment: images inline (click to open full size), other files as a button.
struct AttachmentView: View {
    @Environment(DetailStore.self) private var details
    let attachment: Attachment
    var width: Double?

    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        if attachment.isImage && !failed {
            Group {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: min(width ?? image.size.width, 600), alignment: .leading)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .onTapGesture { open() }
                        .pointerStyle(.link)
                        .help("\(attachment.filename) — click to open full size")
                        .accessibilityLabel(attachment.filename)
                } else {
                    ProgressView().frame(width: 60, height: 40)
                }
            }
            .task(id: attachment.id) {
                do { image = try await details.image(for: attachment) } catch { failed = true }
            }
        } else {
            AttachmentRow(attachment: attachment)
        }
    }

    private func open() { Task { try? await details.open(attachment) } }
}

struct AttachmentRow: View {
    @Environment(DetailStore.self) private var details
    let attachment: Attachment

    var body: some View {
        Button { Task { try? await details.open(attachment) } } label: {
            HStack(spacing: 6) {
                Image(systemName: attachment.isImage ? "photo" : "paperclip")
                Text(attachment.filename)
                if let size = attachment.size {
                    Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.link)
        .pointerStyle(.link)
    }
}

/// Inline ADF nodes → AttributedString.
enum ADFInline {
    private static let inlineTypes: Set<String> = [
        "text", "hardBreak", "mention", "emoji", "status", "date", "inlineCard", "mediaInline", "placeholder",
    ]

    static func isInline(_ node: JSONValue) -> Bool { inlineTypes.contains(node.nodeType) }

    static func text(_ nodes: [JSONValue]) -> AttributedString {
        nodes.reduce(into: AttributedString()) { $0 += piece($1) }
    }

    static func safeURL(_ s: String?) -> URL? {
        guard let s, let url = URL(string: s), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    private static func piece(_ node: JSONValue) -> AttributedString {
        let a = node.attrs
        switch node.nodeType {
        case "text":
            var s = AttributedString(node["text"]?.string ?? "")
            var intent: InlinePresentationIntent = []
            for mark in node["marks"]?.array ?? [] {
                switch mark.nodeType {
                case "strong": intent.insert(.stronglyEmphasized)
                case "em": intent.insert(.emphasized)
                case "code": intent.insert(.code)
                case "strike": intent.insert(.strikethrough)
                case "underline": s.underlineStyle = .single
                case "link": if let url = safeURL(mark.attrs?["href"]?.string) { s.link = url }
                default: break
                }
            }
            if !intent.isEmpty { s.inlinePresentationIntent = intent }
            return s
        case "hardBreak":
            return AttributedString("\n")
        case "mention":
            var s = AttributedString(a?["text"]?.string ?? "@user")
            s.inlinePresentationIntent = .stronglyEmphasized
            s.foregroundColor = Theme.accent
            return s
        case "emoji":
            return AttributedString(a?["text"]?.string ?? a?["shortName"]?.string ?? "")
        case "status":
            var s = AttributedString(" \((a?["text"]?.string ?? "").uppercased()) ")
            s.font = .ui(.caption).weight(.semibold)
            s.backgroundColor = statusColor(a?["color"]?.string).opacity(0.2)
            return s
        case "date":
            guard let ms = a?["timestamp"]?.number else { return AttributedString() }
            return AttributedString(Date(timeIntervalSince1970: ms / 1000).formatted(date: .abbreviated, time: .omitted))
        case "inlineCard":
            guard let url = safeURL(a?["url"]?.string) else { return AttributedString() }
            var s = AttributedString(url.absoluteString)
            s.link = url
            return s
        case "mediaInline":
            return AttributedString("📎 \(a?["alt"]?.string ?? "attachment")")
        default:
            return text(node.content)
        }
    }

    private static func statusColor(_ name: String?) -> Color {
        switch name {
        case "green": .green
        case "blue": .blue
        case "red": .red
        case "yellow": .yellow
        case "purple": .purple
        default: .gray
        }
    }
}
