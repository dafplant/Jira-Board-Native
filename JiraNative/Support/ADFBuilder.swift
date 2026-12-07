import Foundation

/// Converts between comment text and Atlassian Document Format.
nonisolated enum ADFBuilder {
    /// Blank lines separate paragraphs; single newlines become hard breaks. ``` fences on their
    /// own lines become code blocks (an unclosed fence stays literal text). Each "@Display Name"
    /// in `mentions` (name → account id) becomes a real mention, which notifies that person.
    /// `appending`: block nodes added at the end (uploaded images).
    static func text(_ text: String, mentions: [String: String] = [:], appending extra: [JSONValue] = []) -> JSONValue {
        var content: [JSONValue] = []
        var prose: [String] = []
        let lines = text.components(separatedBy: "\n")
        var i = 0
        func flushProse() {
            content += paragraphs(prose.joined(separator: "\n"), mentions: mentions)
            prose = []
        }
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("```") else { prose.append(line); i += 1; continue }
            let opener = String(trimmed.dropFirst(3))
            // ```code``` on one line.
            if opener.count > 3, opener.hasSuffix("```") {
                flushProse()
                content.append(codeBlock(String(opener.dropLast(3)), language: nil))
                i += 1
                continue
            }
            // The closing fence: "```" alone, or at the end of the last code line.
            guard let end = lines[(i + 1)...].firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasSuffix("```") }) else {
                prose.append(line) // unclosed: literal text
                i += 1
                continue
            }
            flushProse()
            // "```swift" names the language; "```let x = 1" is the first line of code.
            let isLanguage = opener.isEmpty || opener.trimmingCharacters(in: .whitespaces).wholeMatch(of: /[\w+#.\-]+/) != nil
            var code = isLanguage ? [] : [opener]
            code += lines[(i + 1)..<end]
            let last = lines[end].trimmingCharacters(in: .whitespaces).dropLast(3)
            if !last.isEmpty { code.append(String(last)) }
            content.append(codeBlock(code.joined(separator: "\n"), language: isLanguage ? opener.trimmingCharacters(in: .whitespaces) : nil))
            i = end + 1
        }
        flushProse()
        return ["type": "doc", "version": 1, "content": .array(content + extra)]
    }

    private static func codeBlock(_ code: String, language: String?) -> JSONValue {
        var block: [String: JSONValue] = ["type": "codeBlock", "content": code.isEmpty ? [] : [["type": "text", "text": .string(code)]]]
        if let language, !language.isEmpty { block["attrs"] = ["language": .string(language)] }
        return .object(block)
    }

    /// Plain text with no mentions (e.g. a worklog description).
    static func plain(_ text: String) -> JSONValue { self.text(text) }

    private static func paragraphs(_ text: String, mentions: [String: String]) -> [JSONValue] {
        text.split(separator: /\n\s*\n/)
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { para -> JSONValue in
                var nodes: [JSONValue] = []
                for (i, line) in para.trimmingCharacters(in: .newlines).components(separatedBy: "\n").enumerated() {
                    if i > 0 { nodes.append(["type": "hardBreak"]) }
                    nodes += inline(line, mentions: mentions)
                }
                return ["type": "paragraph", "content": .array(nodes)]
            }
    }

    private static func inline(_ line: String, mentions: [String: String]) -> [JSONValue] {
        let names = mentions.keys.sorted { $0.count > $1.count } // longest first: "Sam Lee" before "Sam"
        var out: [JSONValue] = []
        var plain = ""
        var rest = Substring(line)
        func flush() { if !plain.isEmpty { out.append(["type": "text", "text": .string(plain)]); plain = "" } }
        while let c = rest.first {
            // `code` or ```code``` inside a line: inline code (no mentions inside).
            if c == "`", let m = rest.prefixMatch(of: /```(.+?)```|`([^`]+)`/) {
                flush()
                out.append(["type": "text", "text": .string(String(m.1 ?? m.2 ?? "")), "marks": [["type": "code"]]])
                rest = rest[m.range.upperBound...]
                continue
            }
            if c == "@", let name = names.first(where: { rest.dropFirst().hasPrefix($0) }), let id = mentions[name] {
                flush()
                out.append(["type": "mention", "attrs": ["id": .string(id), "text": .string("@\(name)")]])
                rest = rest.dropFirst(name.count + 1)
            } else {
                plain.append(c)
                rest = rest.dropFirst()
            }
        }
        flush()
        return out
    }

    /// Comment ADF → editable text plus its mentions, so they survive an edit. Code blocks come
    /// back as ``` fences. nil if plain text would lose something (formatting, links, images, lists…).
    static func editableText(_ doc: JSONValue?) -> (text: String, mentions: [String: String])? {
        guard let doc else { return nil }
        var mentions: [String: String] = [:]
        var parts: [String] = []
        for block in doc.content {
            switch block.nodeType {
            case "codeBlock":
                var code = ""
                for n in block.content {
                    guard n.nodeType == "text", let t = n["text"]?.string else { return nil }
                    code += t
                }
                if code.hasSuffix("\n") { code.removeLast() }
                if code.contains("```") { return nil } // a fence inside would end the block early
                parts.append("```\(block.attrs?["language"]?.string ?? "")\n\(code)\n```")
            case "paragraph":
                var line = ""
                for n in block.content {
                    switch n.nodeType {
                    case "text" where n["marks"]?.array.isEmpty ?? true:
                        line += n["text"]?.string ?? ""
                    case "text" where n["marks"]?.array.map(\.nodeType) == ["code"]:
                        let t = n["text"]?.string ?? ""
                        if t.contains("`") { return nil }
                        line += "`\(t)`"
                    case "hardBreak":
                        line += "\n"
                    case "mention":
                        let name = String((n.attrs?["text"]?.string ?? "").trimmingPrefix("@"))
                        guard !name.isEmpty, let id = n.attrs?["id"]?.string else { return nil }
                        mentions[name] = id
                        line += "@\(name)"
                    default:
                        return nil
                    }
                }
                parts.append(line)
            default:
                return nil
            }
        }
        return (parts.joined(separator: "\n\n"), mentions)
    }

    /// An uploaded image, embedded in a comment. `alt` is the filename, which the renderer uses
    /// to find the attachment.
    static func image(mediaId: String, filename: String) -> JSONValue {
        ["type": "mediaSingle", "attrs": ["layout": "center"], "content": [
            ["type": "media", "attrs": ["type": "file", "id": .string(mediaId), "collection": "", "alt": .string(filename)]],
        ]]
    }
}
