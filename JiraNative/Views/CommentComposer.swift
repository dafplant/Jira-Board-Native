import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// An image waiting to be uploaded with a comment.
nonisolated struct PendingImage: Identifiable, Sendable {
    let id = UUID()
    var filename: String
    var data: Data
    var mimeType: String

    /// Image files, or raw image data (a screenshot), on a pasteboard. Text wins over an image
    /// rendering of it, so pasting from a rich-text app still pastes text.
    @MainActor static func from(_ pb: NSPasteboard) -> [PendingImage] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: options) as? [URL], !urls.isEmpty {
            return urls.compactMap(fromFile)
        }
        if pb.string(forType: .string) == nil, let image = NSImage(pasteboard: pb), let png = image.pngData {
            return [PendingImage(filename: "pasted-image-\(stamp()).png", data: png, mimeType: "image/png")]
        }
        return []
    }

    static func fromFile(_ url: URL) -> PendingImage? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let type = UTType(filenameExtension: url.pathExtension)
        return PendingImage(filename: url.lastPathComponent, data: data, mimeType: type?.preferredMIMEType ?? "application/octet-stream")
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: .now)
    }
}

private extension NSImage {
    var pngData: Data? {
        guard let tiff = tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}

/// State of one comment box: text, picked mentions, images and the "@" autocomplete.
@Observable
final class ComposerModel {
    var text = ""
    /// Display name → account id, for each person picked from the autocomplete.
    var mentions: [String: String] = [:]
    var images: [PendingImage] = []

    /// The "@query" being typed: its range in the text (NSString units) and the query.
    struct MentionQuery: Equatable { var range: NSRange; var text: String }
    var query: MentionQuery?
    var suggestions: [JiraUser] = []
    var active = 0

    @ObservationIgnored weak var textView: NSTextView?

    var isMentioning: Bool { query != nil && !suggestions.isEmpty }

    func prefill(_ text: String, mentions: [String: String]) {
        self.text = text
        self.mentions = mentions
        textView?.string = text
    }

    func reset() {
        prefill("", mentions: [:])
        images = []
        closeMentions()
    }

    /// "@" at the start or after a space, then up to two words: "@sam", "@sam le".
    func updateQuery() {
        guard let tv = textView else { return }
        let caret = tv.selectedRange().location
        let before = (tv.string as NSString).substring(to: min(caret, (tv.string as NSString).length))
        guard tv.selectedRange().length == 0,
              let m = before.firstMatch(of: /(?:^|\s)@([^\s@]*(?: [^\s@]*)?)$/) else {
            closeMentions()
            return
        }
        let q = String(m.1)
        let len = (q as NSString).length + 1
        let next = MentionQuery(range: NSRange(location: caret - len, length: len), text: q)
        if next != query { query = next; active = 0 }
    }

    func closeMentions() {
        query = nil
        suggestions = []
        active = 0
    }

    func pick(_ user: JiraUser) {
        guard let tv = textView, let query else { return }
        mentions[user.displayName] = user.accountId
        tv.insertText("@\(user.displayName) ", replacementRange: query.range)
        closeMentions()
        tv.window?.makeFirstResponder(tv)
    }
}

/// Plain-text editor for comments. Paste or drop images to attach them; ⌘↩ sends; Esc closes
/// the mention list, then cancels an inline (reply/edit) box.
struct CommentTextView: NSViewRepresentable {
    let model: ComposerModel
    var allowImages = true
    var onSubmit: () -> Void
    var onCancel: (() -> Void)?
    /// Captured in the parent's body so a text size change reaches `updateNSView`.
    var fontSize: CGFloat = NSFont.uiBody.pointSize

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = ComposerTextView.scrollableTextView()
        let tv = scroll.documentView as! ComposerTextView
        _ = tv.layoutManager // TextKit 1, for drawing code block panels
        tv.isRichText = false
        tv.allowsUndo = true
        tv.font = .uiBody
        tv.textContainerInset = NSSize(width: 4, height: 6)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.drawsBackground = false
        tv.delegate = context.coordinator
        tv.string = model.text
        tv.registerForDraggedTypes([.fileURL, .png, .tiff])
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        model.textView = tv
        context.coordinator.install(tv)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        let tv = scroll.documentView as! ComposerTextView
        tv.imageHandler = allowImages ? { [model] in model.images += $0 } : nil
        tv.mentionNames = Array(model.mentions.keys)
        if tv.string != model.text { tv.string = model.text }
        if tv.font?.pointSize != fontSize { tv.font = .uiBody; tv.restyle() }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CommentTextView
        private var monitor: Any?
        private weak var textView: NSTextView?

        init(_ parent: CommentTextView) { self.parent = parent }

        /// A local key monitor: SwiftUI shortcuts (Esc closes the issue modal) would otherwise
        /// see these keys before the text view does.
        func install(_ tv: NSTextView) {
            textView = tv
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let tv = self.textView, tv.window?.firstResponder === tv, tv.window === event.window else { return event }
                return self.handle(event) ? nil : event
            }
        }

        func uninstall() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ e: NSEvent) -> Bool {
            let model = parent.model
            let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let isReturn = e.keyCode == 36 || e.keyCode == 76
            if isReturn && mods == .command { // ⌘↩
                parent.onSubmit()
                return true
            }
            if e.keyCode == 53 { // Esc
                if model.query != nil { model.closeMentions(); return true }
                if let cancel = parent.onCancel { cancel(); return true }
                return false
            }
            guard model.isMentioning, mods.subtracting([.numericPad, .function]).isEmpty else { return false }
            if e.keyCode == 125 || e.keyCode == 126 { // ↓ ↑
                let n = model.suggestions.count
                model.active = (model.active + (e.keyCode == 125 ? 1 : -1) + n) % n
                return true
            }
            if isReturn || e.keyCode == 48 { // ↩ ⇥
                model.pick(model.suggestions[min(model.active, model.suggestions.count - 1)])
                return true
            }
            return false
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.model.text = tv.string
            parent.model.updateQuery()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            parent.model.updateQuery()
        }
    }
}

final class ComposerTextView: NSTextView {
    /// Receives pasted or dropped images. nil: images aren't accepted (editing a comment).
    var imageHandler: (([PendingImage]) -> Void)?
    /// Tagged people, highlighted in the text.
    var mentionNames: [String] = [] {
        didSet { if mentionNames != oldValue { restyle() } }
    }
    private var codeBlocks: [NSRange] = []

    override var string: String {
        didSet { restyle() }
    }

    override func didChangeText() {
        super.didChangeText()
        restyle()
    }

    /// Shows what the comment will look like: code blocks and inline code in monospace,
    /// ``` and ` markers dimmed, mentions tinted. The text itself is unchanged.
    func restyle() {
        guard let storage = textStorage, !hasMarkedText() else { return } // not mid-IME composition
        let base = NSFont.uiBody
        let mono = NSFont.monospacedSystemFont(ofSize: base.pointSize - 1, weight: .regular)
        let spans = CodeSpans.scan(storage.string, mentions: mentionNames)
        storage.beginEditing()
        storage.setAttributes([.font: base, .foregroundColor: NSColor.textColor], range: NSRange(location: 0, length: storage.length))
        for r in spans.blocks { storage.addAttribute(.font, value: mono, range: r) }
        for r in spans.inline {
            storage.addAttributes([.font: mono, .backgroundColor: NSColor.quaternaryLabelColor], range: r)
        }
        for r in spans.markers { storage.addAttribute(.foregroundColor, value: NSColor.tertiaryLabelColor, range: r) }
        for r in spans.mentions { storage.addAttribute(.foregroundColor, value: NSColor(Theme.accent), range: r) }
        storage.endEditing()
        typingAttributes = [.font: base, .foregroundColor: NSColor.textColor]
        codeBlocks = spans.blocks
        needsDisplay = true
    }

    /// A full-width panel behind each code block, like the rendered comment.
    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let lm = layoutManager, let tc = textContainer else { return }
        NSColor.quaternaryLabelColor.setFill()
        for r in codeBlocks {
            let glyphs = lm.glyphRange(forCharacterRange: r, actualCharacterRange: nil)
            var box = lm.boundingRect(forGlyphRange: glyphs, in: tc)
            box.origin.x = 0
            box.size.width = tc.size.width
            box = box.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y).insetBy(dx: 1, dy: -2)
            NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        }
    }

    override func paste(_ sender: Any?) {
        if let imageHandler {
            let images = PendingImage.from(.general)
            if !images.isEmpty { imageHandler(images); return }
        }
        super.paste(sender)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        hasImages(sender) ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        hasImages(sender) ? .copy : super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let imageHandler {
            let images = PendingImage.from(sender.draggingPasteboard)
            if !images.isEmpty { imageHandler(images); return true }
        }
        return super.performDragOperation(sender)
    }

    private func hasImages(_ info: NSDraggingInfo) -> Bool {
        imageHandler != nil && info.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ])
    }
}

/// A comment box: new comment, reply (prefilled "@Author ") or edit of a plain-text comment.
struct CommentComposer: View {
    enum Mode {
        case new
        case reply(JiraUser)
        case edit(Comment, text: String, mentions: [String: String])
    }

    let key: String
    let mode: Mode
    /// Saved: the parent reloads the issue.
    let onSaved: () async -> Void
    var onCancel: (() -> Void)?

    @Environment(BoardStore.self) private var board
    @State private var model = ComposerModel()
    @State private var saving = false
    @State private var error: String?
    @State private var picking = false
    /// Images already uploaded by an attempt whose comment then failed to save.
    @State private var uploaded: [JSONValue] = []

    private var isEdit: Bool { if case .edit = mode { true } else { false } }
    private var buttonLabel: String {
        switch mode { case .new: "Comment"; case .reply: "Reply"; case .edit: "Save" }
    }
    private var placeholder: String {
        switch mode {
        case .new: "Add a comment… (⌘↩ to send)"
        case .reply(let user): "Reply to \(user.displayName)… (⌘↩ to send)"
        case .edit: "Edit comment… (⌘↩ to save)"
        }
    }
    private var canSend: Bool {
        !saving && (!model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !model.images.isEmpty || !uploaded.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CommentTextView(model: model, allowImages: !isEdit, onSubmit: { Task { await submit() } }, onCancel: onCancel)
                .frame(height: 88)
                .overlay(alignment: .topLeading) {
                    if model.text.isEmpty {
                        Text(placeholder).foregroundStyle(.tertiary).padding(.horizontal, 9).padding(.vertical, 6)
                            .allowsHitTesting(false)
                    }
                }
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.controlBorder))
            if model.isMentioning { suggestionList }
            if !model.images.isEmpty { imageStrip }
            HStack(spacing: 8) {
                if !isEdit {
                    Button { picking = true } label: { Label("Image…", systemImage: "paperclip") }
                        .help("Attach images (or paste / drop them in the box)").pointerStyle(.link)
                }
                Text("@ to tag someone · ``` for code").font(.ui(.caption)).foregroundStyle(.secondary)
                Spacer()
                if saving { ProgressView().controlSize(.small) }
                if let onCancel { Button("Cancel", action: onCancel).pointerStyle(.link) }
                Button(buttonLabel) { Task { await submit() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSend).pointerStyle(.link)
            }
            .controlSize(.small)
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.ui(.callout)).foregroundStyle(.red)
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.images += urls.compactMap(PendingImage.fromFile) }
        }
        .task(id: model.query?.text) { await suggest() }
        .onAppear(perform: prefill)
    }

    private var suggestionList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(model.suggestions.enumerated()), id: \.element.accountId) { i, user in
                Button { model.pick(user) } label: {
                    HStack(spacing: 8) {
                        AvatarView(user: user, size: 20)
                        Text(user.displayName)
                        Spacer()
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(i == model.active ? Theme.accent.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 4))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).pointerStyle(.link)
            }
        }
        .padding(4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
    }

    private var imageStrip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(model.images) { image in
                    VStack(spacing: 2) {
                        Group {
                            if let ns = NSImage(data: image.data) {
                                Image(nsImage: ns).resizable().scaledToFill()
                            } else {
                                Image(systemName: "photo")
                            }
                        }
                        .frame(width: 64, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        Text(image.filename).font(.ui(.caption2)).lineLimit(1).frame(width: 64)
                    }
                    .overlay(alignment: .topTrailing) {
                        Button { model.images.removeAll { $0.id == image.id } } label: {
                            Image(systemName: "xmark.circle.fill").symbolRenderingMode(.hierarchical)
                        }
                        .buttonStyle(.plain)
                        .help("Remove").pointerStyle(.link)
                        .offset(x: 4, y: -4)
                    }
                }
            }
            .padding(.top, 4)
        }
    }

    private func prefill() {
        switch mode {
        case .new: break
        case .reply(let user): model.prefill("@\(user.displayName) ", mentions: [user.displayName: user.accountId])
        case .edit(_, let text, let mentions): model.prefill(text, mentions: mentions)
        }
        DispatchQueue.main.async { // focus inline boxes once they're in the window
            if case .new = mode { return }
            if let tv = model.textView {
                tv.window?.makeFirstResponder(tv)
                tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
            }
        }
    }

    /// Board people match instantly; Jira's search adds more once typing pauses.
    private func suggest() async {
        guard let q = model.query?.text.lowercased() else { return }
        var seen = Set<String>()
        let local = ([board.me].compactMap { $0 } + board.boardPeople.compactMap(\.user))
            .filter { (q.isEmpty || $0.displayName.lowercased().contains(q)) && seen.insert($0.accountId).inserted }
            .prefix(8)
        model.suggestions = Array(local)
        guard !q.isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled, let found = try? await board.mentionableUsers(key, query: q), !Task.isCancelled else { return }
        model.suggestions = Array((Array(local) + found.filter { seen.insert($0.accountId).inserted }).prefix(8))
        model.active = min(model.active, max(0, model.suggestions.count - 1))
    }

    private func submit() async {
        guard canSend else { return }
        saving = true
        error = nil
        defer { saving = false }
        do {
            let text = model.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !model.images.isEmpty {
                uploaded += try await board.uploadImages(key, model.images)
                model.images = [] // a retry mustn't upload them again
            }
            let doc = ADFBuilder.text(text, mentions: model.mentions, appending: uploaded)
            if case .edit(let comment, _, _) = mode {
                try await board.saveComment(key, body: doc, editing: comment.id)
            } else {
                try await board.saveComment(key, body: doc)
            }
            model.reset()
            uploaded = []
            await onSaved()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Where the code and mentions are in comment text (NSString ranges), by the same rules
/// `ADFBuilder.text` uses to build the comment.
enum CodeSpans {
    struct Result {
        var blocks: [NSRange] = []
        var inline: [NSRange] = []
        var markers: [NSRange] = []
        var mentions: [NSRange] = []
    }

    static func scan(_ text: String, mentions: [String]) -> Result {
        let ns = text as NSString
        var lines: [NSRange] = [] // without the newline
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length), options: [.byLines, .substringNotRequired]) { _, r, _, _ in
            lines.append(r)
        }
        if text.hasSuffix("\n") || text.isEmpty { lines.append(NSRange(location: ns.length, length: 0)) }
        let trimmed = lines.map { ns.substring(with: $0).trimmingCharacters(in: .whitespaces) }
        /// The 3 characters of the first / last ``` on a line.
        func fence(_ i: Int, last: Bool) -> NSRange {
            let r = ns.range(of: "```", options: last ? .backwards : [], range: lines[i])
            return r.location == NSNotFound ? NSRange(location: lines[i].location, length: 0) : r
        }

        var out = Result()
        var proseLines: [Int] = []
        var i = 0
        while i < lines.count {
            let t = trimmed[i]
            guard t.hasPrefix("```") else { proseLines.append(i); i += 1; continue }
            let opener = t.dropFirst(3)
            if opener.count > 3, opener.hasSuffix("```") {
                out.blocks.append(lines[i])
                out.markers += [fence(i, last: false), fence(i, last: true)]
                i += 1
                continue
            }
            guard let end = trimmed[(i + 1)...].firstIndex(where: { $0.hasSuffix("```") }) else {
                proseLines.append(i)
                i += 1
                continue
            }
            out.blocks.append(NSRange(location: lines[i].location, length: NSMaxRange(lines[end]) - lines[i].location))
            let isLanguage = opener.isEmpty || opener.trimmingCharacters(in: .whitespaces).wholeMatch(of: /[\w+#.\-]+/) != nil
            out.markers.append(isLanguage ? lines[i] : fence(i, last: false))
            out.markers.append(fence(end, last: true))
            i = end + 1
        }

        let names = mentions.sorted { $0.count > $1.count }
        for li in proseLines {
            let line = ns.substring(with: lines[li])
            let base = lines[li].location
            var codeRanges: [Range<String.Index>] = []
            for m in line.matches(of: /```(.+?)```|`([^`]+)`/) {
                codeRanges.append(m.range)
                let r = NSRange(m.range, in: line)
                out.inline.append(NSRange(location: base + r.location, length: r.length))
                let tick = m.1 != nil ? 3 : 1
                out.markers.append(NSRange(location: base + r.location, length: tick))
                out.markers.append(NSRange(location: base + NSMaxRange(r) - tick, length: tick))
            }
            for name in names {
                for m in line.ranges(of: "@" + name) where !codeRanges.contains(where: { $0.overlaps(m) }) {
                    let r = NSRange(m, in: line)
                    out.mentions.append(NSRange(location: base + r.location, length: r.length))
                }
            }
        }
        return out
    }
}
